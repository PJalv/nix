# Public-safe headless server configuration (paired with host-specific hardware,
# storage, WireGuard, Samba, and firewall rules from inputs.private).
{
  lib,
  pkgs,
  machine ? "server",
  username ? "user",
  ...
}: let
  basePackages = with pkgs; [
    vim
    neovim
    wget
    curl
    gnumake
    git
    gcc
    clang
    clang-tools
    basedpyright
    gopls
    lua-language-server
    nixd
    compiledb
    btop
    home-manager
    eza
    bc
    unzip
    killall
    direnv
    fzf
    zoxide
    ripgrep
    gnupg
    pinentry-all
    wireguard-tools
    tmux
    networkmanager
  ];
in {
  networking.hostName = lib.mkDefault "pjalv-${machine}";
  networking.networkmanager.enable = true;

  # Bare-metal EFI boot without os-prober.
  boot = {
    loader = {
      systemd-boot.enable = false;
      grub = {
        enable = true;
        device = "nodev";
        useOSProber = false;
        efiSupport = true;
      };
      efi = {
        canTouchEfiVariables = true;
        efiSysMountPoint = "/boot/efi";
      };
    };
    supportedFilesystems = ["ntfs"];
    kernelPackages = pkgs.linuxPackages_latest;
  };

  time.timeZone = "America/Los_Angeles";
  i18n.defaultLocale = "en_US.UTF-8";

  programs = {
    zsh.enable = true;
    gnupg.agent = {
      enable = true;
      pinentryPackage = pkgs.pinentry-curses;
    };
  };

  users.users.${username} = {
    isNormalUser = true;
    extraGroups = ["wheel" "network" "networkmanager" "dialout" "docker" "input"];
    shell = pkgs.zsh;
  };
  users.defaultUserShell = pkgs.zsh;

  virtualisation.docker.enable = true;

  nix.settings.experimental-features = ["nix-command" "flakes"];
  nixpkgs.config.allowUnfree = true;

  services.openssh.enable = true;

  networking.firewall = {
    enable = true;
    allowedTCPPorts = [22];
    allowedUDPPorts = [51820];
  };

  # Smaller root partition headroom + Monday GC (away from weekend AI reloads).
  optimization = {
    cleanDates = "Mon *-*-* 04:00:00";
    cleanExtraArgs = "--keep 5 --keep-since 14d";
    minFree = "5G";
    maxFree = "15G";
  };

  services.aiAgents = {
    systemTools.enable = true;
    gcRoots.enable = true;
    t3codeServer = {
      enable = true;
      user = username;
    };
  };

  environment.systemPackages = basePackages;

  system.stateVersion = "24.05";
}
