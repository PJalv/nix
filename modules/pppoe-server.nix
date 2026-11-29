# PPPoE "dial-up" server on enp11s0.
#
# Clients that discover us over PPPoE (PADI/PADR) get a ppp0 session and an
# address from the pppd pool 10.10.10.50-250, with the server at 10.10.10.1.
# Traffic is forwarded and masqueraded out the WAN (wlp10s0).
#
# Auth: client must authenticate as user `pjalv` with password `pjalv`
# (CHAP preferred, PAP fallback).
#
# The existing dnsmasq DHCP service on enp11s0 is unaffected: PPPoE uses its
# own ethertypes (0x8863/0x8864) and never touches DHCP broadcast traffic.
{
  config,
  pkgs,
  lib,
  ...
}: let
  pppoe-wan-interface = "wlp10s0"; # upstream / internet
  pppoe-lan-interface = "enp11s0"; # where PPPoE clients discover us
  pppoe-local-ip = "10.10.10.1"; # server side of each ppp0 session
  pppoe-pool-start = "10.10.10.50"; # first client address

  # Client must authenticate as pjalv/pjalv (PAP or CHAP both accepted).
  # IP field is `*` — a `10.10.10.50-*` range is not valid secrets syntax and
  # silently makes the entry unmatchable.
  mkSecrets = ''
    # client      server          secret  IP addresses
    pjalv         *               pjalv   *
  '';
in {
  # networking.nat below enables forwarding/ip_forward on its own

  networking.nat = {
    enable = true;
    externalInterface = pppoe-wan-interface;
    internalInterfaces = ["ppp+"];
    forwardPorts = [];
  };

  # pppd on the server does its own per-session NAT-independent routing; the
  # firewall must allow ppp+ traffic through the forward path.
  networking.firewall.trustedInterfaces = ["ppp+"];
  networking.firewall.extraCommands = ''
    iptables -A FORWARD -i ppp+ -o ''${pppoe-wan-interface} -j ACCEPT
    iptables -A FORWARD -i ''${pppoe-wan-interface} -o ppp+ -m state --state RELATED,ESTABLISHED -j ACCEPT
  '';

  environment.systemPackages = with pkgs; [
    rpPPPoE
    ppp
  ];

  # pppd always reads /etc/ppp/options; pppoe-server-options may not be
  # consulted by the server. Keep auth requirements here so they always apply.
  environment.etc."ppp/options".text = ''
    # Demand peer authentication against the secrets files
    auth
  '';

  environment.etc."ppp/pppoe-server-options".text = ''
    # Options handed to pppd for every PPPoE session
    lcp-echo-interval 10
    lcp-echo-failure 3
    # DNS pushed to clients
    ms-dns 1.1.1.1
    ms-dns 8.8.8.8
    # Demand CHAP (fall back to PAP) against the secrets files
    auth
  '';

  environment.etc."ppp/chap-secrets".text = mkSecrets;
  environment.etc."ppp/pap-secrets".text = mkSecrets;
  environment.etc."ppp/chap-secrets".mode = "0600";
  environment.etc."ppp/pap-secrets".mode = "0600";
  environment.etc."ppp/options".mode = "0644";

  systemd.services.pppoe-server = {
    description = "PPPoE Access Concentator";
    after = ["network-online.target"];
    wants = ["network-online.target"];
    wantedBy = ["multi-user.target"];
    serviceConfig = {
      Type = "simple";
      # pppoe-server shells out to pppd; make sure it finds it
      Environment = "PATH=${pkgs.ppp}/bin:${pkgs.ppp}/sbin:${pkgs.rpPPPoE}/bin:${pkgs.rpPPPoE}/sbin:/usr/bin:/bin";
      ExecStart = "${pkgs.rpPPPoE}/sbin/pppoe-server" +
        " -I ${pppoe-lan-interface}" +
        " -L ${pppoe-local-ip}" +
        " -R ${pppoe-pool-start}" +
        " -N 64" +
        " -F" + # stay in foreground for systemd
        # The package's built-in default options file contains `require-pap login`,
        # which forces PAM auth against system passwords and ignores the secrets
        # files. Override it with ours.
        " -O /etc/ppp/pppoe-server-options";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };
}
