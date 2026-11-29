{
  config,
  lib,
  ...
}: let
  cfg = config.optimization;
in {
  # Garbage collection and store optimization
  # Automatically cleans up old packages and optimizes store

  options.optimization = {
    enable = lib.mkOption {
      default = true;
      description = "Enable optimization settings";
    };
    cleanDates = lib.mkOption {
      type = lib.types.str;
      default = "daily";
      description = "Systemd calendar schedule for nh clean.";
    };
    cleanExtraArgs = lib.mkOption {
      type = lib.types.str;
      default = "--keep 5 --keep-since 5d";
      description = "Retention arguments passed to nh clean.";
    };
    minFree = lib.mkOption {
      type = lib.types.str;
      default = "15G";
      description = "Nix min-free threshold before triggering automatic GC.";
    };
    maxFree = lib.mkOption {
      type = lib.types.str;
      default = "50G";
      description = "Nix max-free target when automatic GC triggers.";
    };
  };

  config = lib.mkIf cfg.enable {
    # Clean both system and user/Home Manager profiles on schedule
    programs.nh = {
      enable = true;
      flake = "/etc/nixos";
      clean = {
        enable = true;
        dates = cfg.cleanDates;
        extraArgs = cfg.cleanExtraArgs;
      };
    };

    nix = {
      # Automatically optimize the Nix store
      settings = {
        auto-optimise-store = true;
        # Binary cache configuration for faster builds
        substituters = [
          "https://cache.nixos.org"
          "https://nix-community.cachix.org"
          "https://cache.numtide.com"
        ];
        trusted-public-keys = [
          "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
          "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
          "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
        ];

        # Maximum number of simultaneous builds/downloads
        max-jobs = "auto";
        cores = 0; # Use all cores

        # Allow GC to reclaim build-only inputs and .drv outputs
        keep-outputs = false;
        keep-derivations = false;
      };

      # Extra options for optimization
      extraOptions = ''
        min-free = ${cfg.minFree}
        max-free = ${cfg.maxFree}
      '';
    };
  };
}
