{
  description = "NixOS and Home Manager configurations";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Update the desktop kernel and firmware without moving the older
    # application/Home Manager stack. Keep Mesa on the application package set.
    gpu-nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    hokum.url = "github:anomalyco/hokum";

    spicetify-nix.url = "github:Gerg-L/spicetify-nix";
    nixos-wsl.url = "github:nix-community/NixOS-WSL/main";
    nur = {
      url = "github:nix-community/NUR";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    firefox-addons = {
      url = "gitlab:rycee/nur-expressions?dir=pkgs/firefox-addons";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    browser-previews = {
      url = "github:nix-community/browser-previews";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    browser-nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable-small";
    nix-gaming = {
      url = "github:fufexan/nix-gaming";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    zen-browser = {
      url = "github:youwen5/zen-browser-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Shared AI coding agents, T3 Code, MCP, and server automation modules.
    nix-ai.url = "github:PJalv/nix-ai";

    # Prebuilt, CachyOS-signed kernel and systemd-boot entry for Easy Anti-Cheat Linux v2.
    nix-cachyos-kernel.url = "github:nonetrix/nix-cachyos-kernel-eac";
    # Newer Heroic (>= 2.22.4, needed for Fortnite EAC v2) and GE-Proton without
    # moving the rest of the desktop package set. Used only by modules/cachyos-eac.nix.
    gaming-nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    # Epic's Linux EAC helper (EasyAntiCheat_EOS_Setup 0.1.7), captured from a
    # Fortnite launch. Kept outside the repo; it must not be committed. After
    # replacing the binary, run `nix flake update eacSetup`.
    eacSetup = {
      url = "path:/home/pjalv/eac-setup/service";
      flake = false;
    };

    private = {
      # Public-safe defaults live in private.template. Override this input with a
      # private flake for real host names, hardware configs, network topology,
      # backup targets, private Forgejo inputs (pi-copilot), and git identity:
      #   nixos-rebuild switch --flake .#desktop \
      #     --override-input private git+ssh://git@git.pjalv.com:2221/PJalv/nix-private.git
      url = "path:./private.template";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = {
    nixpkgs,
    home-manager,
    nixos-wsl,
    nix-ai,
    private,
    ...
  } @ inputs: let
    dotfilesDir = nixpkgs.legacyPackages.x86_64-linux.fetchgit {
      url = "https://github.com/PJalv/dotfiles.git";
      rev = "26cf90d1e388e03578bc63f951d6a5e4a1c6d660";
      sha256 = "sha256-mKiG0RJNh72+ppyz7q/5TiC1APVPjvgnhv/yLqXH30I=";
    };

    mkSpecialArgs = {machine, username}: {
      inherit machine username dotfilesDir inputs;
    };

    mkHomeManager = {machine, username, homeModule}: {
      home-manager.useGlobalPkgs = true;
      home-manager.useUserPackages = true;
      home-manager.users.${username} = {
        imports = [
          nix-ai.homeManagerModules.default
          homeModule
          privateHomeModule
        ];
      };
      home-manager.extraSpecialArgs = mkSpecialArgs {inherit machine username;};
    };

    privateNixosModules = private.nixosModules or {};
    privateHomeModules = private.homeManagerModules or {};
    privateSystemModule = privateNixosModules.default or (_: {});
    privateHomeModule = privateHomeModules.default or (_: {});
    privateUsernames = private.usernames or {};

    usernameFor = machine: privateUsernames.${machine} or "user";

    mkNixosSystem = {
      machine,
      extraModules ? [],
      homeModule,
      username ? usernameFor machine,
    }:
      nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = mkSpecialArgs {inherit machine username;};
        modules =
          extraModules
          ++ [
            nix-ai.nixosModules.default
            ./users/primary/user.nix
            privateSystemModule
            home-manager.nixosModules.home-manager
            (mkHomeManager {inherit machine username homeModule;})
          ];
      };
  in {
    nixosConfigurations = {
      desktop = mkNixosSystem {
        machine = "desktop";
        homeModule = ./users/primary/hm-base.nix;
        extraModules = [
          ./modules/desktop-specialisation.nix
          ./modules/cachyos-eac.nix
          ./modules/dotfiles.nix
          ./modules/optimization.nix
          ./modules/gaming.nix
          ./modules/pi-backup.nix
          ./modules/work-ip-publisher.nix
          ./modules/binderfs.nix
          ./modules/pppoe-server.nix
          ./modules/l2tp-pptp-server.nix
          {networking.hostName = "desktop";}
        ];
      };

      laptop = mkNixosSystem {
        machine = "laptop";
        homeModule = ./users/primary/hm.nix;
        extraModules = [
          ./modules/dotfiles.nix
          ./modules/optimization.nix
          ./modules/gaming.nix
          {networking.hostName = "laptop";}
        ];
      };

      pjalv-server = let
        machine = "server";
        username = usernameFor machine;
      in
        nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          specialArgs = mkSpecialArgs {inherit machine username;};
          modules = [
            ./modules/optimization.nix
            ./modules/flake-input-gcroots.nix
            nix-ai.nixosModules.default
            ./users/primary/server.nix
            privateSystemModule
            home-manager.nixosModules.home-manager
            (mkHomeManager {
              inherit machine username;
              homeModule = ./users/primary/hm-base.nix;
            })
          ];
        };

      wsl = let
        machine = "wsl";
        username = usernameFor machine;
      in
        nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          specialArgs = mkSpecialArgs {inherit machine username;};
          modules = [
            nixos-wsl.nixosModules.default
            nix-ai.nixosModules.default
            {
              system.stateVersion = "24.05";
              wsl.enable = true;
              wsl.defaultUser = username;
            }
            ./users/primary/wsl.nix
            privateSystemModule
            home-manager.nixosModules.home-manager
            (mkHomeManager {
              inherit machine username;
              homeModule = ./users/remote/hm.nix;
            })
          ];
        };
    };

    homeConfigurations = let
      username = "ubuntu";
      pkgs = import nixpkgs {system = "x86_64-linux";};
    in {
      ${username} = home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        modules = [
          nix-ai.homeManagerModules.default
          ./users/remote/hm.nix
          privateHomeModule
        ];
        extraSpecialArgs = {
          inherit username dotfilesDir inputs;
        };
      };
    };
  };
}
