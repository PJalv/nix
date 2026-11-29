#!/bin/sh
# Mocked tests for wifi-watchdog.sh.
# All network, module, rfkill, and power-management commands are stubbed in a
# temp dir; nothing touches the real WiFi, NetworkManager, or kernel modules.
# Run: sh users/primary/desktop/wifi-watchdog.test.sh
set -u

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
WATCHDOG="$HERE/wifi-watchdog.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM

PASS=0
FAIL=0

say_pass() { PASS=$((PASS + 1)); echo "PASS: $1"; }
say_fail() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; }

assert_not_in_log() {
  if grep -qF -- "$2" "$CALLS"; then
    say_fail "$1 (unexpected in call log: $2)"
  else
    say_pass "$1"
  fi
}

assert_in_log() {
  if grep -qF -- "$2" "$CALLS"; then
    say_pass "$1"
  else
    say_fail "$1 (missing in call log: $2)"
  fi
}

assert_in_out() {
  if grep -qF -- "$2" "$OUT"; then
    say_pass "$1"
  else
    say_fail "$1 (missing in output: $2)"
    sed 's/^/    | /' "$OUT"
  fi
}

assert_not_in_out() {
  if grep -qF -- "$2" "$OUT"; then
    say_fail "$1 (unexpected in output: $2)"
    sed 's/^/    | /' "$OUT"
  else
    say_pass "$1"
  fi
}

first_line() { grep -nF "$1" "$CALLS" | head -1 | cut -d: -f1; }
last_line() { grep -nF "$1" "$CALLS" | tail -1 | cut -d: -f1; }

write_mocks() {
  D="$1"
  mkdir -p "$D"

  cat > "$D/ip" <<EOF
#!/bin/sh
echo "ip \$*" >> "$D/calls"
if [ "\$1" = "link" ]; then
  if [ -f "$D/link-count" ]; then
    n=\$(cat "$D/link-count"); n=\$((n + 1)); echo "\$n" > "$D/link-count"
    fails=\$(cat "$D/link-fails" 2>/dev/null || echo 0)
    [ "\$n" -le "\$fails" ] && exit 1
  fi
  [ "\$(cat "$D/present" 2>/dev/null || echo yes)" = "no" ] && exit 1
  echo "2: wlp10s0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500"
  exit 0
fi
if [ "\$2" = "addr" ]; then
  if [ "\$(cat "$D/ipv4" 2>/dev/null || echo yes)" = "yes" ]; then
    echo "    inet 192.168.1.50/24 brd 192.168.1.255 scope global wlp10s0"
  fi
  exit 0
fi
if [ "\$2" = "route" ]; then
  cat "$D/route" 2>/dev/null || echo "default via 192.168.1.1 dev wlp10s0 proto dhcp metric 600"
  exit 0
fi
exit 0
EOF

  cat > "$D/nmcli" <<EOF
#!/bin/sh
echo "nmcli \$*" >> "$D/calls"
while [ \$# -gt 0 ]; do
  case "\$1" in
    radio)
      if [ -f "$D/radio-fail" ]; then exit 1; fi
      cat "$D/radio" 2>/dev/null || echo enabled
      exit 0 ;;
    connection)
      if [ "\$2" = "show" ]; then
        cat "$D/connections" 2>/dev/null
        exit 0
      fi
      if [ "\$2" = "up" ]; then
        if [ -f "$D/up-fail" ]; then exit 1; fi
        [ -f "$D/post-connect-state" ] && cp "$D/post-connect-state" "$D/state"
        [ -f "$D/post-connect-ping-rc" ] && cp "$D/post-connect-ping-rc" "$D/ping-rc"
        [ -f "$D/post-connect-arping-rc" ] && cp "$D/post-connect-arping-rc" "$D/arping-rc"
        exit 0
      fi
      exit 0 ;;
    show)
      printf 'GENERAL.STATE:%s\n' "\$(cat "$D/state" 2>/dev/null || echo '100 (connected)')"
      exit 0 ;;
    connect)
      [ -f "$D/post-connect-ping-rc" ] && cp "$D/post-connect-ping-rc" "$D/ping-rc"
      [ -f "$D/post-connect-arping-rc" ] && cp "$D/post-connect-arping-rc" "$D/arping-rc"
      if [ -f "$D/link-count" ] && [ -f "$D/post-load-state" ]; then
        cp "$D/post-load-state" "$D/state"
      elif [ -f "$D/post-connect-state" ]; then
        cp "$D/post-connect-state" "$D/state"
      fi
      exit 0 ;;
    set) exit 0 ;;
    status) cat "$D/device-status" 2>/dev/null || echo "wlp10s0:wifi:connected"; exit 0 ;;
  esac
  shift
done
exit 0
EOF

  cat > "$D/rfkill" <<EOF
#!/bin/sh
echo "rfkill \$*" >> "$D/calls"
if [ -f "$D/rfkill-fail" ]; then exit 1; fi
if [ -f "$D/rfkill-out" ]; then
  cat "$D/rfkill-out"
else
  printf '0: phy0: Wireless LAN\n\tSoft blocked: no\n\tHard blocked: no\n'
fi
exit 0
EOF

  cat > "$D/ping" <<EOF
#!/bin/sh
echo "ping \$*" >> "$D/calls"
exit "\$(cat "$D/ping-rc" 2>/dev/null || echo 0)"
EOF

  cat > "$D/arping" <<EOF
#!/bin/sh
echo "arping \$*" >> "$D/calls"
exit "\$(cat "$D/arping-rc" 2>/dev/null || echo 0)"
EOF

  cat > "$D/iwconfig" <<EOF
#!/bin/sh
echo "iwconfig \$*" >> "$D/calls"
exit "\$(cat "$D/iwconfig-rc" 2>/dev/null || echo 0)"
EOF

  cat > "$D/modprobe" <<EOF
#!/bin/sh
echo "modprobe \$*" >> "$D/calls"
if [ "\$1" = "-r" ]; then
  exit "\$(cat "$D/unload-rc" 2>/dev/null || echo 0)"
fi
rc="\$(cat "$D/load-rc" 2>/dev/null || echo 0)"
if [ "\$rc" -eq 0 ]; then
  echo 0 > "$D/link-count"
  [ -f "$D/post-load-state" ] && cp "$D/post-load-state" "$D/state"
  [ -f "$D/post-load-ping-rc" ] && cp "$D/post-load-ping-rc" "$D/ping-rc"
  [ -f "$D/post-load-arping-rc" ] && cp "$D/post-load-arping-rc" "$D/arping-rc"
fi
exit "\$rc"
EOF

  cat > "$D/sleep" <<EOF
#!/bin/sh
echo "sleep \$*" >> "$D/calls"
exit 0
EOF

  chmod +x "$D/ip" "$D/nmcli" "$D/rfkill" "$D/ping" "$D/arping" \
    "$D/iwconfig" "$D/modprobe" "$D/sleep"
}

# run_watchdog NAME -> runs with case dir $CASE, fills RC/OUT/CALLS
run_watchdog() {
  CASE="$TMP/$1"
  mkdir -p "$CASE/stamp"
  write_mocks "$CASE/mock"
  OUT="$CASE/out"
  CALLS="$CASE/mock/calls"
  : > "$CALLS"
  env -i \
    PATH="$CASE/mock:/usr/bin:/bin:/run/current-system/sw/bin" \
    WIFI_WATCHDOG_COOLDOWN_SEC=600 \
    WIFI_WATCHDOG_STAMP_DIR="$CASE/stamp" \
    WIFI_WATCHDOG_SLEEP_AFTER_UNLOAD=2 \
    WIFI_WATCHDOG_WAIT_LINK_MAX=5 \
    WIFI_WATCHDOG_WAIT_CONNECT_MAX=3 \
    WIFI_WATCHDOG_WAIT_RECOVER_MAX=3 \
    WIFI_WATCHDOG_WAIT_TRAFFIC_MAX=3 \
    WIFI_WATCHDOG_IWCONFIG_RETRIES=2 \
    WIFI_WATCHDOG_NM_WAIT=10 \
    sh "$WATCHDOG" > "$OUT" 2>&1
  RC=$?
}

echo "== wifi-watchdog mocked tests =="

# --- 1. healthy: interface up, connected, IPv4, gateway reachable ---
run_watchdog healthy
[ "$RC" -eq 0 ] && say_pass "healthy: exit 0" || { say_fail "healthy: exit $RC"; sed 's/^/    | /' "$OUT"; }
assert_not_in_log "healthy: no module reload" "modprobe"
assert_not_in_log "healthy: no reconnect" "device connect"
assert_not_in_log "healthy: no ARP probe when ICMP works" "arping"
assert_in_log "healthy: gateway probed via interface" "ping -I wlp10s0"

# --- 2. soft recovery: disconnected, targeted reconnect fixes it ---
run_watchdog soft
echo "30 (disconnected)" > "$CASE/mock/state"
echo "100 (connected)" > "$CASE/mock/post-connect-state"
run_watchdog soft
[ "$RC" -eq 0 ] && say_pass "soft: exit 0" || { say_fail "soft: exit $RC"; sed 's/^/    | /' "$OUT"; }
assert_in_log "soft: targeted reconnect attempted" "device connect wlp10s0"
assert_in_log "soft: nmcli wait is bounded" "--wait 10 device connect"
assert_not_in_log "soft: no module reload" "modprobe"
assert_in_out "soft: soft recovery logged" "soft recovery successful"
[ -f "$CASE/stamp/last-reload-attempt" ] && say_fail "soft: no reload stamp expected" || say_pass "soft: no reload stamp"

# --- 3. bound profile: existing profile reactivated by UUID ---
# UUID,DEVICE (not NAME,DEVICE) is parsed: UUIDs are colon-free, so a
# profile whose NAME contains ':' cannot break -t field splitting.
run_watchdog profile
echo "30 (disconnected)" > "$CASE/mock/state"
echo "9f4b8c2a-1111-4222-8333-444455556666:wlp10s0" > "$CASE/mock/connections"
echo "100 (connected)" > "$CASE/mock/post-connect-state"
run_watchdog profile
[ "$RC" -eq 0 ] && say_pass "profile: exit 0" || { say_fail "profile: exit $RC"; sed 's/^/    | /' "$OUT"; }
assert_in_log "profile: bound profile reactivated by UUID" "connection up uuid 9f4b8c2a-1111-4222-8333-444455556666 ifname wlp10s0"
assert_not_in_log "profile: no arbitrary device connect" "device connect wlp10s0"
assert_not_in_log "profile: no module reload" "modprobe"

# --- 3b. profile matching: only the profile bound to this interface ---
# Other devices and inactive profiles (empty DEVICE) must not match.
run_watchdog profilematch
echo "30 (disconnected)" > "$CASE/mock/state"
printf '%s\n' \
  "0e0e0e0e-0000-4000-8000-000000000001:enp11s0" \
  "0e0e0e0e-0000-4000-8000-000000000002:wlp10s0" \
  "0e0e0e0e-0000-4000-8000-000000000003:" \
  > "$CASE/mock/connections"
echo "100 (connected)" > "$CASE/mock/post-connect-state"
run_watchdog profilematch
[ "$RC" -eq 0 ] && say_pass "profilematch: exit 0" || { say_fail "profilematch: exit $RC"; sed 's/^/    | /' "$OUT"; }
assert_in_log "profilematch: profile bound to wlp10s0 chosen" "connection up uuid 0e0e0e0e-0000-4000-8000-000000000002"
assert_not_in_log "profilematch: ethernet profile not activated" "000000000001"
assert_not_in_log "profilematch: inactive profile not activated" "000000000003"
assert_not_in_log "profilematch: no device connect fallback" "device connect wlp10s0"

# --- 4. reload ordering: reconnect fails, escalate with correct sequence ---
run_watchdog reload
echo "30 (disconnected)" > "$CASE/mock/state"
echo "30 (disconnected)" > "$CASE/mock/post-connect-state"
echo "100 (connected)" > "$CASE/mock/post-load-state"
run_watchdog reload
[ "$RC" -eq 0 ] && say_pass "reload: exit 0" || { say_fail "reload: exit $RC"; sed 's/^/    | /' "$OUT"; }
assert_in_out "reload: success after reload" "recovery successful: wlp10s0 reconnected after module reload"
L_SOFT=$(first_line "device connect wlp10s0")
L_UNLOAD=$(first_line "modprobe -r mt7921e")
L_SLEEP2=$(first_line "sleep 2")
L_LOAD=$(first_line "modprobe mt7921e")
L_IW=$(first_line "iwconfig wlp10s0 power off")
L_RECONNECT=$(last_line "device connect wlp10s0")
if [ -n "$L_SOFT" ] && [ -n "$L_UNLOAD" ] && [ -n "$L_SLEEP2" ] && [ -n "$L_LOAD" ] && [ -n "$L_IW" ] \
   && [ "$L_SOFT" -lt "$L_UNLOAD" ] && [ "$L_UNLOAD" -lt "$L_SLEEP2" ] \
   && [ "$L_SLEEP2" -lt "$L_LOAD" ] && [ "$L_LOAD" -lt "$L_IW" ] \
   && [ "$L_IW" -lt "$L_RECONNECT" ] && [ "$L_SOFT" -ne "$L_RECONNECT" ]; then
  say_pass "reload: ordering soft->unload->sleep2->load->poweroff->reconnect"
else
  say_fail "reload: wrong ordering soft=$L_SOFT unload=$L_UNLOAD sleep2=$L_SLEEP2 load=$L_LOAD iw=$L_IW reconnect=$L_RECONNECT"
fi
[ "$(grep -cF "modprobe -r mt7921e" "$CALLS")" -eq 1 ] \
  && say_pass "reload: exactly one unload" || say_fail "reload: unload count wrong"
assert_in_log "reload: device set is bounded" "--wait 10 device set wlp10s0 managed yes"

# --- 5. interface wait: link takes retries to reappear after load ---
run_watchdog wait
echo "30 (disconnected)" > "$CASE/mock/state"
echo "30 (disconnected)" > "$CASE/mock/post-connect-state"
echo "100 (connected)" > "$CASE/mock/post-load-state"
echo 2 > "$CASE/mock/link-fails"
run_watchdog wait
[ "$RC" -eq 0 ] && say_pass "wait: exit 0" || { say_fail "wait: exit $RC"; sed 's/^/    | /' "$OUT"; }
assert_in_out "wait: reappear logged after retries" "wlp10s0 reappeared after module reload"
L_LOAD=$(first_line "modprobe mt7921e")
L_IW=$(first_line "iwconfig wlp10s0 power off")
N_IPSHOW=$(awk -v a="$L_LOAD" -v b="$L_IW" 'NR>a && NR<b' "$CALLS" | grep -cF "ip link show")
[ "$N_IPSHOW" -ge 3 ] && say_pass "wait: bounded link polling ran ($N_IPSHOW probes)" \
  || say_fail "wait: expected >=3 link probes, got $N_IPSHOW"

# --- 6. unload failure: abort with no false success ---
run_watchdog unloadfail
echo "30 (disconnected)" > "$CASE/mock/state"
echo "30 (disconnected)" > "$CASE/mock/post-connect-state"
echo 1 > "$CASE/mock/unload-rc"
run_watchdog unloadfail
[ "$RC" -eq 1 ] && say_pass "unloadfail: exit 1" || say_fail "unloadfail: exit $RC"
assert_in_log "unloadfail: unload attempted once" "modprobe -r mt7921e"
assert_not_in_log "unloadfail: no module load after failed unload" "modprobe mt7921e"
assert_not_in_log "unloadfail: no poweroff after failed unload" "iwconfig"
assert_in_out "unloadfail: abort logged" "aborting recovery"
assert_not_in_out "unloadfail: no false success" "recovery successful"

# --- 7. cooldown: recent reload attempt blocks further escalation ---
run_watchdog cooldown
echo "no" > "$CASE/mock/present"
date +%s > "$CASE/stamp/last-reload-attempt"
run_watchdog cooldown
[ "$RC" -eq 0 ] && say_pass "cooldown: exit 0" || say_fail "cooldown: exit $RC"
assert_not_in_log "cooldown: no modprobe during cooldown" "modprobe"
assert_in_out "cooldown: cooldown logged" "cooldown active"

# --- 8. intentional radio disable: skip entirely (interface present) ---
run_watchdog disabled
echo "disabled" > "$CASE/mock/radio"
run_watchdog disabled
[ "$RC" -eq 0 ] && say_pass "disabled: exit 0" || say_fail "disabled: exit $RC"
assert_not_in_log "disabled: no module reset" "modprobe"
assert_not_in_log "disabled: no reconnect" "device connect"
assert_in_out "disabled: skip logged" "wifi radio disabled in NetworkManager (intentional); skipping"

# --- 9. VPN-only outage: WireGuard peer dead, WiFi healthy -> no action ---
run_watchdog vpn
echo "100 (connected)" > "$CASE/mock/state"
printf '%s\n' "wlp10s0:wifi:connected" "wg0:wireguard:connected" \
  > "$CASE/mock/device-status"
run_watchdog vpn
[ "$RC" -eq 0 ] && say_pass "vpn: exit 0 with WiFi healthy" || { say_fail "vpn: exit $RC"; sed 's/^/    | /' "$OUT"; }
assert_not_in_log "vpn: wg0 peer never probed" "10.9.0.1"
assert_not_in_log "vpn: no reset for tunnel-side failure" "modprobe"
assert_in_out "vpn: healthy logged" "healthy: wlp10s0 connected"

# --- 10. missing interface + radio disabled: guard runs before reset ---
run_watchdog missingdisabled
echo "no" > "$CASE/mock/present"
echo "disabled" > "$CASE/mock/radio"
run_watchdog missingdisabled
[ "$RC" -eq 0 ] && say_pass "missingdisabled: exit 0" || say_fail "missingdisabled: exit $RC"
assert_not_in_log "missingdisabled: no module reset for disabled radio" "modprobe"
assert_in_out "missingdisabled: skip logged" "wifi radio disabled in NetworkManager (intentional); skipping"
assert_not_in_out "missingdisabled: missing branch never reached" "wlp10s0 missing"

# --- 11. missing interface + Ethernet online: no WiFi reset ---
run_watchdog missingethernet
echo "no" > "$CASE/mock/present"
printf '%s\n' "wlp10s0:wifi:unavailable" "enp11s0:ethernet:connected" \
  > "$CASE/mock/device-status"
run_watchdog missingethernet
[ "$RC" -eq 0 ] && say_pass "missingethernet: exit 0" || say_fail "missingethernet: exit $RC"
assert_not_in_log "missingethernet: no module reset during Ethernet-only use" "modprobe"
assert_in_out "missingethernet: Ethernet-only skip logged" "Ethernet-only use"

# --- 12. NM radio query failure: unknown state, no uncontrolled action ---
run_watchdog radiofail
echo "30 (disconnected)" > "$CASE/mock/state"
: > "$CASE/mock/radio-fail"
run_watchdog radiofail
[ "$RC" -eq 0 ] && say_pass "radiofail: exit 0" || say_fail "radiofail: exit $RC"
assert_not_in_log "radiofail: no reconnect on unknown state" "device connect"
assert_not_in_log "radiofail: no module reset on unknown state" "modprobe"
assert_in_out "radiofail: unknown-state skip logged" "state unknown, taking no action"

# --- 13. rfkill hardware blocked: skip even though NM radio says enabled ---
run_watchdog rfkillblocked
printf '0: phy0: Wireless LAN\n\tSoft blocked: no\n\tHard blocked: yes\n' \
  > "$CASE/mock/rfkill-out"
run_watchdog rfkillblocked
[ "$RC" -eq 0 ] && say_pass "rfkillblocked: exit 0" || say_fail "rfkillblocked: exit $RC"
assert_not_in_log "rfkillblocked: no reconnect" "device connect"
assert_not_in_log "rfkillblocked: no module reset" "modprobe"
assert_in_out "rfkillblocked: skip logged" "rfkill-blocked"

# --- 14. NM state 20 without rfkill: NOT blank-skipped, recovery attempted ---
run_watchdog unavail
echo "20 (unavailable)" > "$CASE/mock/state"
echo "100 (connected)" > "$CASE/mock/post-connect-state"
run_watchdog unavail
[ "$RC" -eq 0 ] && say_pass "unavail: exit 0" || { say_fail "unavail: exit $RC"; sed 's/^/    | /' "$OUT"; }
assert_in_log "unavail: reconnect attempted despite state 20" "device connect wlp10s0"
assert_in_out "unavail: lockup warning logged" "unavailable' without rfkill; possible driver lockup"
assert_not_in_out "unavail: not treated as intentional skip" "(intentional); skipping"

# --- 15. disconnected + Ethernet online: guard BEFORE soft reconnect ---
run_watchdog ethguard
echo "30 (disconnected)" > "$CASE/mock/state"
printf '%s\n' "wlp10s0:wifi:disconnected" "enp11s0:ethernet:connected" \
  > "$CASE/mock/device-status"
run_watchdog ethguard
[ "$RC" -eq 0 ] && say_pass "ethguard: exit 0" || say_fail "ethguard: exit $RC"
assert_not_in_log "ethguard: WiFi profile NOT reactivated" "device connect"
assert_not_in_log "ethguard: no profile up" "connection up"
assert_not_in_log "ethguard: no module reset" "modprobe"
assert_in_out "ethguard: Ethernet-only skip logged" "Ethernet-only use"

# --- 16. connected, ICMP dead, ARP alive: suppressed ICMP, no action ---
run_watchdog arpok
echo 1 > "$CASE/mock/ping-rc"
echo 0 > "$CASE/mock/arping-rc"
run_watchdog arpok
[ "$RC" -eq 0 ] && say_pass "arpok: exit 0" || { say_fail "arpok: exit $RC"; sed 's/^/    | /' "$OUT"; }
assert_in_log "arpok: ARP probe bound to interface" "arping -I wlp10s0"
assert_not_in_log "arpok: no reconnect for suppressed ICMP" "device connect"
assert_not_in_log "arpok: no module reset" "modprobe"
assert_in_out "arpok: ARP-ok skip logged" "answers ARP on wlp10s0 but not ICMP"

# --- 17. realistic traffic stall healed by soft reconnect ---
# NM state and IPv4 stay 100/valid the whole time; only gateway traffic
# dies. Recovery must verify traffic (ICMP or ARP), not just NM state --
# and the failure must be logged as local connectivity failure, not as a
# confirmed driver lockup (a gateway/AP outage looks identical).
run_watchdog lockup
echo 1 > "$CASE/mock/ping-rc"
echo 1 > "$CASE/mock/arping-rc"
echo 0 > "$CASE/mock/post-connect-ping-rc"
echo 0 > "$CASE/mock/post-connect-arping-rc"
run_watchdog lockup
[ "$RC" -eq 0 ] && say_pass "lockup: exit 0 (soft recovery)" || { say_fail "lockup: exit $RC"; sed 's/^/    | /' "$OUT"; }
assert_in_out "lockup: ICMP+ARP failure logged" "fails ICMP and ARP"
assert_in_out "lockup: logged as local failure, not confirmed lockup" "local connectivity failure (possible driver stall)"
assert_in_log "lockup: recovery attempted" "device connect wlp10s0"
assert_in_out "lockup: traffic-verified soft success" "soft recovery successful: gateway traffic verified on wlp10s0"
assert_not_in_log "lockup: no module reload when soft recovery heals traffic" "modprobe"

# --- 18. traffic stall: NM stays 100+IPv4, soft reconnect does NOT heal ---
# This is the false-success case: NM state alone must never count as
# recovery for a traffic fault; the watchdog must escalate to the reload,
# and only verified traffic after the reload is success.
run_watchdog trafficstall
echo 1 > "$CASE/mock/ping-rc"
echo 1 > "$CASE/mock/arping-rc"
echo 0 > "$CASE/mock/post-load-ping-rc"
echo 0 > "$CASE/mock/post-load-arping-rc"
run_watchdog trafficstall
[ "$RC" -eq 0 ] && say_pass "trafficstall: exit 0" || { say_fail "trafficstall: exit $RC"; sed 's/^/    | /' "$OUT"; }
assert_in_log "trafficstall: escalated to module reload" "modprobe -r mt7921e"
assert_not_in_out "trafficstall: no false soft success on NM state alone" "soft recovery successful"
assert_in_out "trafficstall: traffic-verified success after reload" "recovery successful: gateway traffic verified on wlp10s0"
L_SOFT=$(first_line "device connect wlp10s0")
L_UNLOAD=$(first_line "modprobe -r mt7921e")
[ -n "$L_SOFT" ] && [ -n "$L_UNLOAD" ] && [ "$L_SOFT" -lt "$L_UNLOAD" ] \
  && say_pass "trafficstall: reconnect tried before reload" || say_fail "trafficstall: ordering wrong soft=$L_SOFT unload=$L_UNLOAD"

# --- 19. traffic stall persists after reload: no false success ---
run_watchdog trafficstallfail
echo 1 > "$CASE/mock/ping-rc"
echo 1 > "$CASE/mock/arping-rc"
run_watchdog trafficstallfail
[ "$RC" -eq 1 ] && say_pass "trafficstallfail: exit 1" || { say_fail "trafficstallfail: exit $RC"; sed 's/^/    | /' "$OUT"; }
assert_in_log "trafficstallfail: reload attempted once" "modprobe -r mt7921e"
[ "$(grep -cF "modprobe -r mt7921e" "$CALLS")" -eq 1 ] \
  && say_pass "trafficstallfail: exactly one unload" || say_fail "trafficstallfail: unload count wrong"
assert_not_in_out "trafficstallfail: no false soft success" "soft recovery successful"
assert_not_in_out "trafficstallfail: no false full success" "recovery successful"
assert_in_out "trafficstallfail: persistent traffic failure reported" "gateway traffic still failing on wlp10s0 after module reload"
assert_in_out "trafficstallfail: incomplete reported" "recovery incomplete after module reload"

# --- 20. cooldown stamp unwritable: reload refused, no reset loop risk ---
run_watchdog stampfail
echo "30 (disconnected)" > "$CASE/mock/state"
echo "30 (disconnected)" > "$CASE/mock/post-connect-state"
mkdir "$CASE/stamp/last-reload-attempt"
run_watchdog stampfail
[ "$RC" -eq 1 ] && say_pass "stampfail: exit 1" || say_fail "stampfail: exit $RC"
assert_not_in_log "stampfail: no destructive reload without stamp" "modprobe"
assert_in_out "stampfail: refusal logged" "refusing module reload"

# --- 21. power-save disable failure: reconnect still runs, then PARTIAL ---
run_watchdog powerfail
echo "30 (disconnected)" > "$CASE/mock/state"
echo "30 (disconnected)" > "$CASE/mock/post-connect-state"
echo "100 (connected)" > "$CASE/mock/post-load-state"
echo 1 > "$CASE/mock/iwconfig-rc"
run_watchdog powerfail
[ "$RC" -eq 1 ] && say_pass "powerfail: exit 1" || say_fail "powerfail: exit $RC"
assert_in_log "powerfail: poweroff attempted" "iwconfig wlp10s0 power off"
L_IW=$(first_line "iwconfig wlp10s0 power off")
L_RECONNECT=$(last_line "device connect wlp10s0")
[ -n "$L_IW" ] && [ -n "$L_RECONNECT" ] && [ "$L_IW" -lt "$L_RECONNECT" ] \
  && say_pass "powerfail: reconnect still attempted after poweroff failure" \
  || say_fail "powerfail: reconnect skipped after poweroff failure iw=$L_IW reconnect=$L_RECONNECT"
assert_in_out "powerfail: PARTIAL reported truthfully" "PARTIAL"
assert_in_out "powerfail: power-save state reported as unknown, not ON" "actual power-save state unknown"
assert_not_in_out "powerfail: no false full success" "recovery successful"

# --- 22. module load failure: abort, truthful incomplete report ---
run_watchdog loadfail
echo "30 (disconnected)" > "$CASE/mock/state"
echo "30 (disconnected)" > "$CASE/mock/post-connect-state"
echo 1 > "$CASE/mock/load-rc"
run_watchdog loadfail
[ "$RC" -eq 1 ] && say_pass "loadfail: exit 1" || say_fail "loadfail: exit $RC"
assert_in_out "loadfail: abort logged" "modprobe mt7921e failed; aborting recovery"
assert_not_in_log "loadfail: no poweroff after failed load" "iwconfig"
assert_not_in_out "loadfail: no false success" "recovery successful"

echo
echo "== summary: $PASS passed, $FAIL failed =="
[ "$FAIL" -eq 0 ]
