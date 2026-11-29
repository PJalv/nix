# WiFi watchdog for MT7922 (mt7921e) lockups on the ASRock desktop.
# Root systemd oneshot; output goes to the journal (no logger needed).
# LC_ALL=C is pinned so NM/rfkill text parsing is locale-independent.
#
# Order of operations (guards always run BEFORE any disruptive action):
#   1. Guards: NM radio query must succeed; rfkill block or NM radio
#      disabled means "intentionally off" -> exit. A failed NM radio query
#      means "unknown" -> exit without touching anything.
#   2. Missing interface: reset only if no other physical uplink is online.
#   3. Health: NM state; NM state 20 (unavailable) is NOT assumed intentional
#      once rfkill is excluded -- a driver lockup can surface that way.
#   4. Data plane on a "connected" link: gateway ICMP probe, corroborated by
#      an L2 ARP probe bound to the interface. ARP success suppresses action
#      (ICMP-filtered gateway or VPN-only outage); ARP failure is a local
#      connectivity failure -- a possible driver stall, though a gateway/AP
#      outage looks identical. The WireGuard peer is never probed.
#   5. Recovery: targeted reconnect of the profile bound to the interface
#      (by UUID; fallback: bounded device connect), then last resort --
#      cooldown gated: modprobe -r -> sleep 2 -> modprobe -> interface wait
#      -> iwconfig power off -> reconnect -> recheck.
#   6. Recheck matches the fault kind (FAULT_KIND): a link fault is healed
#      when NM reports connected with IPv4; a traffic fault is only healed
#      when gateway traffic is verified again (ICMP or ARP), because a
#      stalled driver keeps NM state 100 while the data plane stays dead --
#      NM state alone would report a false success and skip the reload.
#
# Bounds: every nmcli call runs under timeout(1) -- queries at ${NM_WAIT}s,
# disruptive actions at --wait ${NM_WAIT}s plus a 5s grace -- ping is
# -c1 -W2 and arping is -c2 -w3; all sleeps/polls are capped below.
# Realistic worst-case wall time with full escalation is ~180s (NM
# responsive, modprobe <=5s each); the unit uses TimeoutSec=240 so systemd
# never kills the service inside the unload->load window (which would leave
# the driver unloaded). A cooldown stamp (Lifecycle verified:
# RuntimeDirectoryPreserve=yes in the unit keeps it across oneshot stops)
# limits module reloads to one per ${COOLDOWN_SEC}s.

set -u
export LC_ALL=C

IFACE="${WIFI_WATCHDOG_IFACE:-wlp10s0}"
MODULE="${WIFI_WATCHDOG_MODULE:-mt7921e}"
COOLDOWN_SEC="${WIFI_WATCHDOG_COOLDOWN_SEC:-600}"
STAMP_DIR="${WIFI_WATCHDOG_STAMP_DIR:-/run/wifi-watchdog}"
STAMP_FILE="$STAMP_DIR/last-reload-attempt"
SLEEP_AFTER_UNLOAD="${WIFI_WATCHDOG_SLEEP_AFTER_UNLOAD:-2}"
WAIT_LINK_MAX="${WIFI_WATCHDOG_WAIT_LINK_MAX:-15}"
WAIT_CONNECT_MAX="${WIFI_WATCHDOG_WAIT_CONNECT_MAX:-20}"
WAIT_RECOVER_MAX="${WIFI_WATCHDOG_WAIT_RECOVER_MAX:-25}"
WAIT_TRAFFIC_MAX="${WIFI_WATCHDOG_WAIT_TRAFFIC_MAX:-4}"
IWCONFIG_RETRIES="${WIFI_WATCHDOG_IWCONFIG_RETRIES:-3}"
NM_WAIT="${WIFI_WATCHDOG_NM_WAIT:-10}"
ARP_COUNT="${WIFI_WATCHDOG_ARP_COUNT:-2}"
ARP_DEADLINE="${WIFI_WATCHDOG_ARP_DEADLINE:-3}"

# Fault kind detected by main: "link" (NM down / interface missing) or
# "traffic" (NM looks connected but the data plane is dead). The recovery
# recheck is matched to this so a traffic fault must recover traffic.
FAULT_KIND=link

log() { echo "wifi-watchdog: $*"; }

# nmcli talks to NM over D-Bus and can block; every call gets an explicit
# wall-clock bound. Queries: timeout(${NM_WAIT}s). Disruptive actions:
# --wait ${NM_WAIT}s with a 5s outer grace so timeout(1) does not cut a
# legitimate long activation. A query timeout fails the caller in the safe
# direction (e.g. the radio guard treats it as "unknown" -> no action).
nm_q() { timeout "$NM_WAIT" nmcli "$@"; }
nm_act() { timeout $((NM_WAIT + 5)) nmcli --wait "$NM_WAIT" "$@"; }

have_iface() { ip link show "$IFACE" >/dev/null 2>&1; }

has_ipv4() { ip -4 addr show "$IFACE" 2>/dev/null | grep -q "inet "; }

wifi_state() {
  nm_q -t -f GENERAL.STATE device show "$IFACE" 2>/dev/null \
    | cut -d: -f2 | cut -d' ' -f1
}

connected() { [ "$(wifi_state)" = "100" ] && has_ipv4; }

default_gw() {
  ip -4 route show default dev "$IFACE" 2>/dev/null | awk 'NR==1 {print $3}'
}

# Prints enabled|disabled|missing; empty output + non-zero rc when NM cannot
# answer (NM down/restarting). Callers treat failure as "unknown" and act on
# nothing.
nm_radio() {
  out="$(nm_q radio wifi 2>/dev/null)" || return 1
  case "$out" in
    enabled | disabled | missing) printf '%s' "$out" ;;
    *) return 1 ;;
  esac
}

# Genuine rfkill block (hardware switch or soft block). A failed rfkill query
# is NOT treated as blocked; the NM radio check above provides redundancy.
rfkill_blocked() {
  rfkill list wifi 2>/dev/null | grep -qiE '(soft|hard) blocked: yes'
}

other_physical_connected() {
  nm_q -t -f DEVICE,TYPE,STATE device status 2>/dev/null \
    | grep -E ':(ethernet|wifi):connected$' \
    | grep -v "^$IFACE:" \
    | grep -q .
}

wait_connected() {
  max="$1"
  i=0
  while [ "$i" -lt "$max" ]; do
    if connected; then return 0; fi
    i=$((i + 1))
    sleep 1
  done
  return 1
}

# L2 reachability of the default gateway over the WiFi interface itself.
# ARP replies bypass VPN routing and any ICMP filtering upstream, so a
# successful probe proves the radio data plane works.
gw_data_plane_ok() {
  arping -I "$IFACE" -c "$ARP_COUNT" -w "$ARP_DEADLINE" "$1" >/dev/null 2>&1
}

cooldown_active() {
  [ -f "$STAMP_FILE" ] || return 1
  last=$(cat "$STAMP_FILE" 2>/dev/null) || return 1
  case "$last" in
    '' | *[!0-9]*) return 1 ;;
  esac
  now=$(date +%s)
  [ $((now - last)) -lt "$COOLDOWN_SEC" ]
}

mark_reload_attempt() {
  mkdir -p "$STAMP_DIR" && date +%s >"$STAMP_FILE"
}

# UUID of an existing NM profile bound to this interface, empty if none.
# UUID (not NAME) is matched: profile names may contain ':' which would
# corrupt -t NAME,DEVICE splitting; UUIDs are colon-free.
bound_profile() {
  nm_q -t -f UUID,DEVICE connection show 2>/dev/null \
    | awk -F: -v ifc="$IFACE" '$2 == ifc {print $1; exit}'
}

# Reconnect using an existing bound profile where possible, so no arbitrary
# new connection is activated. Falls back to a bounded device connect.
reconnect_issue() {
  profile="$(bound_profile)"
  if [ -n "$profile" ]; then
    log "reactivating bound profile uuid $profile on $IFACE (wait ${NM_WAIT}s)"
    nm_act connection up uuid "$profile" ifname "$IFACE" >/dev/null 2>&1 || true
  else
    log "no profile bound to $IFACE; bounded device connect (wait ${NM_WAIT}s)"
    nm_act device connect "$IFACE" >/dev/null 2>&1 || true
  fi
}

# Traffic toward the default gateway: an ICMP reply OR an L2 ARP reply is
# accepted. No default route means there is nothing to probe (same policy
# as main) and is treated as not-a-traffic-fault.
traffic_ok() {
  gw="$(default_gw)"
  [ -n "$gw" ] || return 0
  ping -I "$IFACE" -c 1 -W 2 "$gw" >/dev/null 2>&1 && return 0
  gw_data_plane_ok "$gw"
}

# Bounded traffic verification after a reconnect/reload. Each round costs
# at most ping(2s) + arping(${ARP_DEADLINE}s) + 1s sleep; WAIT_TRAFFIC_MAX
# caps the rounds so the loop cannot multiply past the unit timeout.
wait_traffic() {
  i=0
  while [ "$i" -lt "$WAIT_TRAFFIC_MAX" ]; do
    if traffic_ok; then return 0; fi
    i=$((i + 1))
    sleep 1
  done
  return 1
}

# Post-action recheck matched to FAULT_KIND. A link fault is healed when NM
# reports connected with IPv4. A traffic fault additionally requires
# verified gateway traffic: NM state 100 can persist across a driver stall,
# so NM state alone would report a false success and skip the module reload.
wait_recovered() {
  wait_connected "$1" || return 1
  [ "$FAULT_KIND" = "traffic" ] || return 0
  wait_traffic
}

soft_reconnect() {
  log "targeted NetworkManager reconnect of $IFACE"
  reconnect_issue
  wait_recovered "$WAIT_CONNECT_MAX"
}

wait_for_interface() {
  i=0
  while ! have_iface; do
    i=$((i + 1))
    if [ "$i" -gt "$WAIT_LINK_MAX" ]; then
      log "ERROR: $IFACE did not reappear within ${WAIT_LINK_MAX}s after module reload"
      return 1
    fi
    sleep 1
  done
  log "$IFACE reappeared after module reload"
  return 0
}

disable_power_save() {
  i=1
  while [ "$i" -le "$IWCONFIG_RETRIES" ]; do
    if iwconfig "$IFACE" power off >/dev/null 2>&1; then
      log "power management disabled on $IFACE"
      return 0
    fi
    i=$((i + 1))
    sleep 1
  done
  log "WARN: iwconfig power off failed after $IWCONFIG_RETRIES attempts; actual power-save state unknown (command failure)"
  return 1
}

# Last-resort driver recovery.
# rc 0: full success including power-save off.
# rc 1: hard failure, sequence aborted; never reported as success.
# rc 2: reload and link OK, but power-save disable failed (actual power-save
#       state unknown -- a failed command says nothing about the real state).
#       The reconnect is still attempted; the caller reports PARTIAL, never
#       full success.
wireless_reset() {
  if ! mark_reload_attempt; then
    log "ERROR: cannot write cooldown stamp $STAMP_FILE; refusing module reload to prevent a reset loop"
    return 1
  fi
  log "last resort: unloading $MODULE"
  if ! modprobe -r "$MODULE"; then
    log "ERROR: modprobe -r $MODULE failed; aborting recovery"
    return 1
  fi
  sleep "$SLEEP_AFTER_UNLOAD"
  if ! modprobe "$MODULE"; then
    log "ERROR: modprobe $MODULE failed; aborting recovery"
    return 1
  fi
  wait_for_interface || return 1
  psrc=0
  if ! disable_power_save; then
    log "WARN: power-save disable failed on $IFACE; reconnect is still attempted"
    psrc=2
  fi
  nm_act device set "$IFACE" managed yes >/dev/null 2>&1 || true
  reconnect_issue
  return "$psrc"
}

# Cooldown-gated entry point for the module reload. Exits the process with a
# truthful status in every case.
last_resort() {
  if cooldown_active; then
    log "cooldown active (reload attempted within ${COOLDOWN_SEC}s); deferring module reload"
    exit 0
  fi
  rc=0
  wireless_reset || rc=$?
  if [ "$rc" -eq 0 ] && wait_recovered "$WAIT_RECOVER_MAX"; then
    if [ "$FAULT_KIND" = "traffic" ]; then
      log "recovery successful: gateway traffic verified on $IFACE after module reload (power save disabled)"
    else
      log "recovery successful: $IFACE reconnected after module reload (power save disabled)"
    fi
    exit 0
  fi
  if [ "$rc" -eq 2 ]; then
    if wait_recovered "$WAIT_RECOVER_MAX"; then
      log "PARTIAL: $IFACE reconnected after module reload, but 'iwconfig power off' failed; actual power-save state unknown"
    else
      log "ERROR: reloaded $MODULE but $IFACE did not recover; power-save disable also failed (state unknown)"
    fi
    exit 1
  fi
  if [ "$rc" -eq 0 ] && [ "$FAULT_KIND" = "traffic" ]; then
    log "ERROR: gateway traffic still failing on $IFACE after module reload"
  fi
  log "ERROR: recovery incomplete after module reload"
  exit 1
}

main() {
  # --- Guards: run before ANY disruptive action, in every branch. ---
  radio="$(nm_radio)" || radio=""
  if [ -z "$radio" ]; then
    log "NetworkManager radio query failed; state unknown, taking no action this run"
    exit 0
  fi
  if rfkill_blocked; then
    log "wifi is rfkill-blocked (hardware or soft switch, intentional); skipping"
    exit 0
  fi
  if [ "$radio" = "disabled" ]; then
    log "wifi radio disabled in NetworkManager (intentional); skipping"
    exit 0
  fi

  # --- Missing interface: classic hard lockup symptom. ---
  if ! have_iface; then
    log "ERROR: $IFACE missing (likely driver lockup)"
    if other_physical_connected; then
      log "another physical uplink is online (Ethernet-only use); not touching WiFi hardware"
      exit 0
    fi
    last_resort
  fi

  # --- Interface present: health assessment. ---
  state="$(wifi_state)"
  if [ "$state" = "10" ]; then
    log "$IFACE unmanaged (intentional); skipping"
    exit 0
  fi
  if [ "$state" = "20" ]; then
    # NM 'unavailable' usually means rfkill, which rfkill_blocked() already
    # excluded above. Without rfkill it can be a lockup surface and is NOT
    # assumed intentional; it is recovered like 'disconnected'.
    log "WARN: $IFACE reports 'unavailable' without rfkill; possible driver lockup"
  fi

  if connected; then
    gw="$(default_gw)"
    if [ -z "$gw" ]; then
      log "healthy: $IFACE connected (no default route to probe)"
      exit 0
    fi
    if ping -I "$IFACE" -c 1 -W 2 "$gw" >/dev/null 2>&1; then
      log "healthy: $IFACE connected"
      exit 0
    fi
    # ICMP failure alone is not proof (VPN policies and ICMP-suppressing
    # gateways exist). Corroborate with an L2 ARP probe to the gateway.
    if gw_data_plane_ok "$gw"; then
      log "gateway $gw answers ARP on $IFACE but not ICMP (ICMP suppressed or tunnel-side issue); no action"
      exit 0
    fi
    # Both probes failed: local connectivity failure. A driver stall is one
    # possible cause, but a gateway/AP outage looks identical from here.
    FAULT_KIND=traffic
    log "WARN: gateway $gw fails ICMP and ARP on $IFACE; local connectivity failure (possible driver stall)"
  fi

  # Guard: never reactivate or reset WiFi when another physical uplink (e.g.
  # Ethernet) is online; a disconnected WiFi is then intentional. This must
  # run BEFORE soft_reconnect so no profile is reactivated.
  if other_physical_connected; then
    log "another physical uplink is connected (Ethernet-only use); not touching WiFi hardware"
    exit 0
  fi

  if soft_reconnect; then
    if [ "$FAULT_KIND" = "traffic" ]; then
      log "soft recovery successful: gateway traffic verified on $IFACE"
    else
      log "soft recovery successful: $IFACE reconnected"
    fi
    exit 0
  fi

  log "targeted reconnect did not restore $IFACE"
  last_resort
}

main "$@"
