{
  pkgs,
  lib,
  machine ? "desktop",
  inputs,
  dotfilesDir,
  ...
}: let
  spicetify-nix = inputs.spicetify-nix.homeManagerModules.default;
in {
  aiAgents.desktop = {
    enable = true;
    kwallet = machine == "desktop";
  };

  xdg.configFile = {
    wallpaper.source = "${dotfilesDir}/.config/wallpaper";
    fusuma.source = "${dotfilesDir}/.config/fusuma";
    # Declarative notification-only setup. GUI settings and persistent DND
    # changes cannot write this Nix-managed file; edit the settings here instead.
    "hokum/themes/tokyonight.kdl".source = ../../hm/dots/hokum/tokyonight.kdl;
    "hokum/config.kdl".text = ''
      theme "tokyonight"

      behaviour {
          position "top-right"
          stay 6
          show-at-most 5
          pause-on-hover #true
          appearance "dark"
          check-for-updates #false
          sound #false
      }

      modules {
          sound #false
          bluetooth #false
          osd #false
          brightness #false
          bluetooth-notifications #false
      }
    '';
    styles.source = "${dotfilesDir}/.config/waybar";
  };

  home.file.".config/hypr/load-wallpaper.sh" = {
    source = ../../hm/scripts/load-wallpaper.sh;
    executable = true;
  };

  xdg.configFile."mimeapps.list".force = true;
  xdg.mimeApps = let
    # Use the Nix desktop entry, which points to the installed Chrome executable.
    chromeAssociations = {
      "x-scheme-handler/http" = ["google-chrome.desktop"];
      "x-scheme-handler/https" = ["google-chrome.desktop"];
      "text/html" = ["google-chrome.desktop"];
      "application/xhtml+xml" = ["google-chrome.desktop"];
      "application/pdf" = ["google-chrome.desktop"];
    };
    fileAssociations = {
      "inode/directory" = ["thunar.desktop"];
      "text/plain" = ["org.kde.kate.desktop"];
    };
  in {
    enable = true;
    associations.added = chromeAssociations // fileAssociations;
    defaultApplications = chromeAssociations // fileAssociations;
  };

  home.packages = with pkgs;
    [
      swww
      sassc
      gtk-engine-murrine
      gtk_engines
      gnome-themes-extra
      ghostty
      hyprlock
      wtype
      remmina
      nwg-displays
      wezterm
      obsidian
      deskflow
      easyeffects
      inputs.zen-browser.packages.${pkgs.stdenv.hostPlatform.system}.default
    ]
    ++ lib.optionals (machine == "desktop") [
      (import ../../pkgs/voxtype.nix {inherit pkgs inputs;})
    ];

  imports = [
    ../../hm/rofi.nix
    ../../hm/hypridle.nix
    ../../hm/hyprland.nix
    ../../hm/hyprlock.nix
    ../../hm/waybar.nix
    ../../hm/ghostty.nix
    ../../hm/kitty.nix
    ../../hm/entries.nix
    ../../hm/firefox.nix
    ../../hm/spicetify.nix
    ../../hm/voxtype.nix
    spicetify-nix
  ];

  # Reapply the thumbnail preference at each Home Manager activation.
  xfconf.settings.thunar."misc-thumbnail-mode" = "THUNAR_THUMBNAIL_MODE_ALWAYS";

  services.kdeconnect.enable = true;

  programs.chromium = {
    package = inputs.browser-previews.packages.${pkgs.stdenv.hostPlatform.system}.google-chrome;
    enable = true;
    extensions = [
      {id = "cjpalhdlnbpafiamejdnhcphjbkeiagm";}
      {id = "ghmbeldphafepmbegfdlkpapadhbakde";}
      {id = "bapeomcobggcdleohggighcjbeeglhbn";}
    ];
    commandLineArgs = ["--force-dark-mode" "--password-store=kwallet6"];
  };

  dconf.settings = {
    "org/gnome/desktop/interface" = {color-scheme = "prefer-dark";};
  };

  gtk = {
    enable = true;
    theme = {
      name = "Tokyonight-Dark";
      package = pkgs.tokyonight-gtk-theme;
    };
    font = {
      name = "Nunito";
      size = 10;
    };
    iconTheme = {
      name = "Papirus-Dark";
      package = pkgs.papirus-icon-theme;
    };
    gtk3.extraConfig = {
      gtk-xft-antialias = 1;
      gtk-xft-hinting = 1;
      gtk-xft-hintstyle = "hintslight";
      gtk-xft-rgba = "rgb";
      gtk-application-prefer-dark-theme = 1;
    };
    gtk2.extraConfig = ''
      gtk-xft-antialias=1
      gtk-xft-hinting=1
      gtk-xft-hintstyle="hintslight"
      gtk-xft-rgba="rgb"
      gtk-application-prefer-dark-theme=1
    '';
    cursorTheme = {
      name = "catppuccin-macchiato-dark-cursors";
      package = pkgs.catppuccin-cursors.macchiatoDark;
    };
  };

  home.pointerCursor = {
    name = "catppuccin-macchiato-dark-cursors";
    package = pkgs.catppuccin-cursors.macchiatoDark;
    size = 30;
    gtk.enable = true;
    x11.enable = true;
  };

  home.sessionVariables = lib.mkForce {
    NIX_XDG_DESKTOP_PORTAL_DIR = "/run/current-system/sw/share/xdg-desktop-portal/portals";
  };
}
