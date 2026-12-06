{
  config,
  lib,
  pkgs,
  machine ? "desktop",
  username ? "user",
  inputs,
  ...
}: let
  # Keep the desktop's kernel and firmware on a hardware-support pin.
  # Mesa must use the application package set for glibc compatibility.
  gpuPkgs = import inputs.gpu-nixpkgs {
    system = pkgs.stdenv.hostPlatform.system;
    config.allowUnfree = true;
  };

  tuigreet = "${pkgs.tuigreet}/bin/tuigreet";
  session = "${pkgs.hyprland}/bin/start-hyprland";

  kdeConnectPortRange = [
    {
      from = 1714;
      to = 1764;
    }
  ];

  stremio-linux-shell = pkgs.callPackage ../../pkgs/stremio-linux-shell/package.nix {};
  hokum = inputs.hokum.packages.${pkgs.stdenv.hostPlatform.system}.default;

  serverPackages = with pkgs; [
    vim
    neovim
    wget
    gnumake
    distrobox
    wireguard-tools
    vopono
    tailscale
    basedpyright
    clang
    clang-tools
    git
    gopls
    atftp
    termshark
    gcc
    gdb
    killall
    lua-language-server
    tio
    nixd
    compiledb
    btop
    home-manager
    minicom
    dnsmasq
    nftables
    eza
    bc
    unzip
    direnv
    deno
    net-tools
    fzf
    zoxide
    ripgrep
    gnupg
  ];

  graphicalPackages = with pkgs; [
    networkmanagerapplet
    lxqt.lxqt-policykit
    liberation_ttf
    hokum
    libnotify
    wl-clipboard
    swappy
    grim
    copyq
    slurp
    emote
    playerctl
    stremio-linux-shell
    kitty
    waybar
    vesktop
    rofi
    vial
    pavucontrol
    pulseaudio
    hyprlock
    obs-studio
    xdg-desktop-portal
    xdg-desktop-portal-gtk
    pinta
    thunar
    kdePackages.kate
    tumbler
    libreoffice
    hunspell
    hunspellDicts.en-us-large
    hyphenDicts.en_US
    kdePackages.krdc
    vlc
    pinentry-all
    wireshark
    (import ../../hm/macropad.nix pkgs)
  ];

  laptopPackages = with pkgs; [
    acpi
    brightnessctl
    fusuma
    catppuccin-sddm-corners
  ];

  desktopPackages = with pkgs; [
    bottles
    steam-rom-manager
    soundwireserver
    lutris
    kdePackages.kwallet
    kdePackages.kwalletmanager
  ];
in {
  imports = lib.optional (builtins.pathExists ./${machine}/hardware-configuration.nix) ./${machine}/hardware-configuration.nix;

  options.profiles.graphical.enable = lib.mkEnableOption "the local graphical desktop";

  config = lib.mkMerge [
    {
      services.aiAgents.systemTools.enable = true;

      # The laptop remains graphical. The desktop host enables this only in its
      # desktop specialisation, leaving the normal boot headless.
      profiles.graphical.enable = lib.mkDefault (machine == "laptop");

      networking.networkmanager.enable = true;
      services.tailscale.enable = true;

      hardware.keyboard.qmk.enable = true;
      services.udev.packages = with pkgs; [
        qmk
        qmk-udev-rules
        qmk_hid
        via
        vial
      ];

      boot = {
        loader = {
          systemd-boot.enable = false;
          grub = {
            enable = true;
            device = "nodev";
            # Windows was removed on 2026-12-06; nothing left for os-prober to find.
            useOSProber = false;
            efiSupport = true;
          };
          efi = {
            canTouchEfiVariables = true;
            # Both physical hardware profiles mount their EFI partition here.
            efiSysMountPoint = "/boot";
          };
        };
        supportedFilesystems = ["ntfs"];
        kernelPackages =
          if machine == "desktop"
          then gpuPkgs.linuxPackages_6_18
          else pkgs.linuxPackages_latest;
        kernelModules = ["cdc_acm"];
        blacklistedKernelModules = ["cytherm"];
        # Disable PCIe ASPM to prevent MT7922 WiFi lockups
        kernelParams = ["pcie_aspm.policy=performance"];
        extraModprobeConfig = ''
          options mt7921e disable_aspm=1
        '';
        kernel.sysctl = {
          "net.ipv4.ip_forward" = 1;
          "vm.swappiness" = 10;
        };
      };

      zramSwap = {
        enable = true;
        memoryPercent = 50;
        algorithm = "zstd";
      };

      time.timeZone = "America/Los_Angeles";
      i18n.defaultLocale = "en_US.UTF-8";

      services.tftpd = {
        enable = true;
        path = "/var/lib/tftpboot";
      };
      services.dnsmasq.enable = lib.mkDefault false;
      services.openssh.enable = true;

      programs = {
        zsh.enable = true;
        gnupg.agent = {
          enable = true;
          pinentryPackage = pkgs.pinentry-curses;
        };
        wireshark.enable = true;
      };

      users.users.${username} = {
        isNormalUser = true;
        extraGroups =
          ["wheel" "docker" "wireshark" "input" "network" "dialout" "networkmanager" "video" "render"]
          ++ lib.optionals config.profiles.graphical.enable ["ydotool"];
        shell = pkgs.zsh;
      };
      users.defaultUserShell = pkgs.zsh;

      nix.settings.experimental-features = ["nix-command" "flakes"];
      nixpkgs.config.allowUnfree = true;

      networking.firewall = {
        allowedUDPPorts = [51820 69 67 53 29810 19810];
        allowedTCPPorts = [29811 29812 29813 29814 29815 29816 29817];
      };

      environment.systemPackages = serverPackages;
      systemd.defaultUnit =
        if config.profiles.graphical.enable
        then "graphical.target"
        else "multi-user.target";

      system.stateVersion = "24.05";
    }

    (lib.mkIf config.profiles.graphical.enable {
      hardware = {
        bluetooth = {
          enable = true;
          package = pkgs.bluez;
          powerOnBoot = true;
          input.General.ClassicBondedOnly = false;
        };
      };

      # Register Hokum's notification D-Bus activation and supplied user unit.
      # It starts on the first notification, not in the headless profile.
      services.dbus.packages = [hokum];
      systemd.packages = [hokum];

      services = {
        blueman.enable = true;
        gvfs.enable = true;
        tumbler.enable = true;
        xserver.enable = true;
        pipewire = {
          enable = true;
          alsa.enable = true;
          alsa.support32Bit = true;
          pulse.enable = true;
        };
      };

      boot = {
        extraModulePackages = lib.optionals (config.boot.kernelPackages ? v4l2loopback) [
          config.boot.kernelPackages.v4l2loopback
        ];
        extraModprobeConfig = lib.mkIf (config.boot.kernelPackages ? v4l2loopback) ''
          options v4l2loopback devices=1 video_nr=1 card_label="OBS Cam" exclusive_caps=1
        '';
        kernelModules = lib.optionals (config.boot.kernelPackages ? v4l2loopback) ["v4l2loopback"];
      };

      programs = {
        xfconf.enable = true;
        hyprland = {
          enable = true;
          xwayland.enable = true;
        };
        ydotool.enable = true;
      };

      xdg.portal = {
        enable = true;
        xdgOpenUsePortal = true;
        extraPortals = with pkgs; [
          xdg-desktop-portal-hyprland
          xdg-desktop-portal
          xdg-desktop-portal-gtk
        ];
        config = {
          common = {
            default = ["hyprland" "gtk"];
            "org.freedesktop.impl.portal.InputCapture" = ["gtk"];
            "org.freedesktop.impl.portal.OpenURI" = ["gtk"];
            "org.freedesktop.impl.portal.FileChooser" = ["gtk"];
            "org.freedesktop.portal.OpenURI" = ["gtk"];
            "org.freedesktop.portal.FileChooser" = ["gtk"];
          };
          hyprland = {
            default = ["hyprland" "gtk"];
            "org.freedesktop.impl.portal.OpenURI" = ["gtk"];
            "org.freedesktop.impl.portal.FileChooser" = ["gtk"];
            "org.freedesktop.portal.OpenURI" = ["gtk"];
            "org.freedesktop.portal.FileChooser" = ["gtk"];
          };
        };
      };

      security = {
        rtkit.enable = true;
        polkit.enable = true;
      };

      fonts.packages = with pkgs; [
        font-awesome
        noto-fonts-cjk-sans
        nerd-fonts.fira-code
      ];

      networking.firewall = {
        allowedTCPPortRanges = kdeConnectPortRange;
        allowedUDPPortRanges = kdeConnectPortRange;
      };

      environment.systemPackages = graphicalPackages;
    })

    (lib.mkIf (machine == "desktop") {
      # Enable transparent zstd compression on the root Btrfs filesystem.
      fileSystems."/".options = [
        "compress=zstd:1"
        "noatime"
      ];

      # Keep the GPU compute stack in the headless configuration. No compositor
      # will reserve VRAM, but Vulkan, ROCm OpenCL, and /dev/kfd remain usable.
      hardware.graphics = {
        enable = true;
        package = pkgs.mesa;
        package32 = pkgs.pkgsi686Linux.mesa;
      };
      hardware.amdgpu.opencl.enable = true;
      # Replace the default firmware package instead of adding a second copy
      # with overlapping firmware paths. Applies to initrd and runtime alike.
      nixpkgs.overlays = [
        (_final: _prev: { linux-firmware = gpuPkgs.linux-firmware; })
      ];
      # Diagnose GPU hangs at stock settings in both boot profiles.
      hardware.amdgpu.overdrive.enable = false;

      virtualisation.docker.enable = true;

      networking.interfaces.enp11s0.wakeOnLan.enable = true;

      # WireGuard tunnel to the personal VPS hub. configFile keeps the private
      # key in /etc/wireguard/wg0.conf (mode 600) instead of the Nix store.
      networking.wg-quick.interfaces.wg0 = {
        configFile = "/etc/wireguard/wg0.conf";
        autostart = true;
      };
      networking.firewall.trustedInterfaces = ["wg0"];

      # WiFi watchdog: recover MT7922 from lockups (ASRock MediaTek quirk).
      # Guards run before any disruptive action: rfkill / NM-disabled radio /
      # Ethernet-only use are honored, and a failed NM radio query means no
      # action. Data-plane check = gateway ICMP corroborated by ARP; ICMP+ARP
      # failure is a local connectivity failure (possible driver stall; a
      # gateway/AP outage looks identical, so it is never logged as a
      # confirmed lockup). Recovery rechecks match the fault kind: a
      # confirmed traffic fault must show verified gateway traffic again --
      # NM state 100 alone is not accepted, otherwise a stalled driver would
      # report false success and skip the reload. Bounded escalation:
      # targeted reconnect of the profile bound by UUID, then last-resort
      # unload -> sleep 2 -> load -> interface wait -> iwconfig power off ->
      # reconnect. Every nmcli call runs under timeout(1); disruptive calls
      # also use --wait. Worst-case run is ~180s.
      # Cooldown stamp lives in RuntimeDirectory; RuntimeDirectoryPreserve=yes
      # is required because systemd removes RuntimeDirectory when the oneshot
      # stops (verified in systemd.exec(5)); it still resets on reboot.
      # Logic lives in users/primary/desktop/wifi-watchdog.sh with mocked
      # tests in wifi-watchdog.test.sh.
      systemd.services.wifi-watchdog = {
        description = "WiFi connection watchdog with bounded driver recovery";
        after = ["NetworkManager.service"];
        startAt = "*:0/2"; # every 2 minutes
        path = with pkgs; [
          coreutils # date, sleep, cut, cat, mkdir
          gnugrep
          gawk
          iproute2 # ip
          iputils # ping, arping
          kmod # modprobe
          networkmanager # nmcli
          util-linux # rfkill
          wirelesstools # iwconfig
        ];
        script = builtins.readFile ./desktop/wifi-watchdog.sh;
        serviceConfig = {
          Type = "oneshot";
          # Intentionally exceeds the 2-minute timer period: a long recovery
          # makes the next tick a no-op (unit still active). The margin over
          # the ~180s worst case ensures systemd never SIGTERMs the service
          # inside the modprobe -r -> modprobe window, which would leave the
          # driver unloaded.
          TimeoutSec = 240;
          RuntimeDirectory = "wifi-watchdog";
          # Keep the cooldown stamp between oneshot runs (cleared at boot).
          RuntimeDirectoryPreserve = "yes";
        };
      };

      # Aggressive NetworkManager timeouts and powersave disable
      networking.networkmanager.settings = {
        connection = {
          "ipv4.dhcp-timeout" = 15;
          "ipv6.dhcp-timeout" = 15;
        };
        device = {
          "wifi.scan-rand-mac-address" = "no";
          "wifi.backend" = "wpa_supplicant";
        };
      };

      environment.etc."NetworkManager/conf.d/99-wifi-powersave-off.conf".text = ''
        [connection]
        wifi.powersave = 2
      '';

      # Filebrowser web interface on wg0 for remote file access
      systemd.user.services.filebrowser = {
        description = "File Browser";
        wantedBy = ["default.target"];
        after = ["wg-quick@wg0.service"];
        serviceConfig = {
          ExecStart = "${pkgs.filebrowser}/bin/filebrowser -a 10.9.0.2 -p 8081 -r /home/pjalv --disable-signup";
          Restart = "always";
          RestartSec = "5";
        };
      };

      environment.systemPackages = with pkgs; [
        amdgpu_top
        clinfo
        rocmPackages.rocminfo
        vulkan-tools
      ];
    })

    (lib.mkIf (machine == "desktop" && config.profiles.graphical.enable) {
      services.greetd = {
        enable = true;
        settings = {
          initial_session = {
            command = session;
            user = username;
          };
          default_session = {
            command = "${tuigreet} --greeting 'Welcome to Desktop' --asterisks --remember --remember-user-session --time -d -cmd start-hyprland";
            user = "greeter";
          };
        };
      };

      services.dbus.packages = [pkgs.kdePackages.kwallet];
      # Do not expose GPU tuning while validating the stock driver baseline.
      programs.tuxclocker.enable = false;

      hardware.graphics.enable32Bit = true;
      virtualisation.waydroid.enable = false;
      gaming.enable = true;
      programs.steam.localNetworkGameTransfers.openFirewall = true;

      environment.systemPackages = desktopPackages;
    })

    (lib.mkIf (machine == "laptop") {
      services = {
        displayManager.sddm = {
          package = pkgs.kdePackages.sddm;
          extraPackages = with pkgs; [kdePackages.qt5compat];
          enable = true;
          theme = "catppuccin-sddm-corners";
          wayland.enable = true;
        };
        power-profiles-daemon.enable = true;
        libinput.enable = true;
        logind.settings.Login = {
          HandleLidSwitch = "suspend";
          HandleLidSwitchDocked = "ignore";
        };
        hypridle.enable = true;
      };

      environment.systemPackages = laptopPackages;
    })
  ];
}
