# L2TP and PPTP access servers, coexisting with the existing DHCP (dnsmasq)
# and PPPoE (rp-pppoe) servers on enp11s0.
#
# Architecture:
# - L2TP: xl2tpd (NixOS services.xl2tpd), LNS mode, spawns pppd per session.
#   Plain L2TP provides NO encryption - PPP frames are carried in cleartext
#   UDP 1701. L2TP/IPsec (strongswan on UDP 500/4500) can be layered on later
#   without changing this config; it is intentionally not enabled yet.
# - PPTP: pptpd (NixOS services.pptpd), TCP 1723 + GRE (IP proto 47).
#   PPTP is OBSOLETE and cryptographically broken (MS-CHAPv2/MPPE). Enabled
#   ONLY for lab/compatibility testing. Do not expose beyond enp11s0.
#
# Address pools (all non-overlapping):
# - DHCP  (dnsmasq, pre-existing): 192.168.169.0/24
# - PPPoE (rp-pppoe, pre-existing): 10.10.10.1 server, 10.10.10.50+ clients
# - L2TP:  10.10.20.1 server, 10.10.20.50-100 clients
# - PPTP:  10.10.30.1 server, 10.10.30.50-100 clients
#
# Auth: test credentials pjalv/pjalv (MS-CHAPv2 required by both daemons,
# against chap-secrets). NOTE: the credential values appear in the systemd
# unit text inside the world-readable Nix store. Acceptable for throwaway
# lab test credentials only; switch to sops-nix/agenix for anything real.
{
  config,
  pkgs,
  lib,
  ...
}: let
  pppoe-lan-interface = "enp11s0";
  vpn-test-user = "pjalv";
  vpn-test-pass = "pjalv"; # lab-only credential; see note above

  # The upstream pptpd module puts its forced-MPPE options first and ignores a
  # later `option` directive. Use a complete config so our lab compatibility
  # options are the only pppd options file.
  pptpd-conf = pkgs.writeText "pptpd-lab.conf" ''
    ppp ${pkgs.ppp}/sbin/pppd
    option /etc/ppp/options.pptpd
    pidfile /run/pptpd.pid
    localip 10.10.30.1
    remoteip 10.10.30.50-100
    connections 20
  '';
in {
  ############################ L2TP ############################
  services.xl2tpd = {
    enable = true;
    serverIp = "10.10.20.1";
    clientIpRange = "10.10.20.50-100";
    # The upstream module's built-in pppd options file contains `crtscts`,
    # which pppd 2.5.2 rejects -> every session dies at startup with
    # "unrecognized option 'crtscts'" before authentication. Point xl2tpd at
    # our own options file instead (later assignment wins in the INI file).
    extraXl2tpOptions = ''
      pppoptfile = /etc/xl2tpd/ppp/options.l2tpd
    '';
    extraPppdOptions = "";
  };

  # pppd options for L2TP sessions - same as the upstream module but without
  # the broken `crtscts`, plus DNS for clients.
  environment.etc."xl2tpd/ppp/options.l2tpd".text = ''
    refuse-pap
    refuse-chap
    refuse-mschap
    require-mschap-v2
    auth
    idle 1800
    mtu 1200
    mru 1200
    hide-password
    name xl2tpd
    lcp-echo-interval 30
    lcp-echo-failure 4
    # DNS pushed to L2TP clients
    ms-dns 1.1.1.1
    ms-dns 8.8.8.8
  '';

  ############################ PPTP ############################
  services.pptpd = {
    enable = true;
    serverIp = "10.10.30.1";
    clientIpRange = "10.10.30.50-100";
    maxClients = 20;
    # The upstream NixOS pptpd module forces require-mppe-128. This TP-Link
    # compatibility client authenticates successfully but does not negotiate
    # MPPE, so pppd terminates the call. Use a lab-only options file that keeps
    # MS-CHAPv2 authentication but does not require MPPE encryption.
    extraPppdOptions = "";
  };

  # Replace the upstream ExecStart so `require-mppe-128` is never loaded.
  systemd.services.pptpd.serviceConfig.ExecStart = lib.mkForce
    "${pkgs.pptpd}/bin/pptpd --conf ${pptpd-conf}";

  environment.etc."ppp/options.pptpd".text = ''
    name pptpd
    refuse-pap
    refuse-chap
    refuse-mschap
    require-mschap-v2
    auth
    proxyarp
    nobsdcomp
    novj
    novjccomp
    nologfd
    # DNS pushed to PPTP clients
    ms-dns 1.1.1.1
    ms-dns 8.8.8.8
  '';

  # Seed both daemons' chap-secrets with the test credentials. The upstream
  # modules only create placeholder files if absent; we want fixed content.
  # pppd is wrapper-redirected to /etc/xl2tpd/ppp (L2TP) and /etc/ppp-pptpd
  # (PPTP) by the upstream modules, hence those paths.
  systemd.services.xl2tpd.preStart = lib.mkAfter (
    "printf '%s\\n' '# client  server  secret  IP addresses (L2TP)' '${vpn-test-user} xl2tpd ${vpn-test-pass} *' > /etc/xl2tpd/ppp/chap-secrets\n"
    + "chmod 600 /etc/xl2tpd/ppp/chap-secrets\n"
  );

  systemd.services.pptpd.preStart = lib.mkAfter (
    "printf '%s\\n' '# client  server  secret  IP addresses (PPTP)' '${vpn-test-user} pptpd ${vpn-test-pass} *' > /etc/ppp-pptpd/chap-secrets\n"
    + "chmod 600 /etc/ppp-pptpd/chap-secrets\n"
  );

  ####################### routing / NAT #######################
  # pppoe-server.nix already sets networking.nat with internalInterfaces
  # ["ppp+"] and externalInterface wlp10s0; all VPN clients come up as pppX,
  # so they are covered by the same masquerade. This list merge is additive.
  networking.nat.internalInterfaces = ["ppp+"];

  # xl2tpd/pptpd also listen on other interfaces; restrict input to the LAN
  # port. Firewall already trusts ppp+ for forwarding (pppoe-server.nix).
  networking.firewall.interfaces.${pppoe-lan-interface} = {
    allowedTCPPorts = [1723]; # PPTP control
    allowedUDPPorts = [1701]; # L2TP data/control
  };
  # GRE (IP protocol 47) is not expressible via allowed*Ports.
  networking.firewall.extraCommands =
    "iptables -A nixos-fw -i ${pppoe-lan-interface} -p gre -j nixos-fw-accept\n";
}
