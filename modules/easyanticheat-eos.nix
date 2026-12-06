{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.services.easyanticheat-eos;

  # Adapted from nonetrix/nix-cachyos-kernel-eac patches/easyanticheat-eos.patch.
  # Epic ships EasyAntiCheat_EOS_Setup inside the game's EasyAntiCheat directory
  # and runs it as a self-installer; the same ELF binary also acts as the
  # socket-activated systemd service. On NixOS it fails to launch (exit 127 ->
  # error 13) because it dynamically links against libsystemd.so.0.
  easyanticheat_eos = pkgs.stdenv.mkDerivation {
    pname = "easyanticheat_eos";
    version = cfg.version;
    src = cfg.src;

    dontUnpack = true;
    nativeBuildInputs = [pkgs.autoPatchelfHook];
    buildInputs = [pkgs.systemd pkgs.stdenv.cc.cc.lib];

    installPhase = ''
      install -Dm755 "$src" "$out/bin/easyanticheat_eos"
    '';
  };
in {
  options.services.easyanticheat-eos = {
    enable = lib.mkEnableOption "pre-installed Easy Anti-Cheat (EOS) Linux v2 systemd service";

    src = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        Path to the captured EasyAntiCheat_EOS_Setup binary (typically via a
        non-flake path input pointing at ~/eac-setup).
      '';
    };

    version = lib.mkOption {
      type = lib.types.str;
      default = "0.1.7";
      description = "Version label for the packaged easyanticheat_eos derivation.";
    };

    authorizedUids = lib.mkOption {
      type = lib.types.listOf lib.types.int;
      default = [1000];
      description = "Numeric UIDs pre-authorized under /var/lib/easyanticheat_eos/authorizedusers/.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.src != null;
        message = "services.easyanticheat-eos.src must be set to the captured EasyAntiCheat_EOS_Setup binary.";
      }
    ];

    # Required by Epic's helper when re-run via systemd-run --user or pkexec so
    # it can resolve libsystemd.so.0 on NixOS.
    programs.nix-ld.enable = true;
    programs.nix-ld.libraries = [pkgs.systemd];

    systemd.sockets.easyanticheat_eos = {
      description = "Easy Anti-Cheat (Epic Online Services) - starts the anti-cheat service when a protected game launches";
      documentation = ["https://easy.ac"];
      wantedBy = ["sockets.target"];
      socketConfig.ListenSequentialPacket = "@easyanticheat_eos";
    };

    systemd.services.easyanticheat_eos = {
      description = "Easy Anti-Cheat (Epic Online Services)";
      documentation = ["https://easy.ac"];
      requires = ["easyanticheat_eos.socket"];
      startLimitIntervalSec = 10;
      startLimitBurst = 20;
      serviceConfig = {
        ExecStart = "${easyanticheat_eos}/bin/easyanticheat_eos";
        Type = "notify";
        NotifyAccess = "main";
        NonBlocking = "yes";
        TimeoutStartSec = 10;
        Environment = ["EAC_MODE_SERVICE=1"];
      };
    };

    systemd.tmpfiles.rules =
      [
        "d /usr/local/bin 0755 root root -"
        "L+ /usr/local/bin/easyanticheat_eos - - - - ${easyanticheat_eos}/bin/easyanticheat_eos"
        "d /var/lib/easyanticheat_eos 0755 root root -"
        "d /var/lib/easyanticheat_eos/authorizedusers 0755 root root -"
      ]
      ++ map (uid: "f /var/lib/easyanticheat_eos/authorizedusers/${toString uid} 0644 root root -") cfg.authorizedUids;
  };
}
