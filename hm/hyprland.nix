{
  config,
  pkgs,
  lib,
  machine ? "desktop",
  username ? "user",
  dotfilesDir,
  ...
}: let
  chromeWithKWallet = pkgs.writeShellScript "chrome-with-kwallet" ''
    # Chrome must not start before Secret Service is ready, otherwise it uses a
    # non-persistent encryption key and existing login cookies become unreadable.
    ${pkgs.systemd}/bin/busctl --user call \
      org.kde.kwalletd6 /modules/kwalletd6 org.freedesktop.DBus.Peer Ping \
      >/dev/null 2>&1 || true

    for _ in $(${pkgs.coreutils}/bin/seq 1 100); do
      if [ "$(${pkgs.systemd}/bin/busctl --user get-property \
        org.freedesktop.secrets \
        /org/freedesktop/secrets/collection/kdewallet \
        org.freedesktop.Secret.Collection Locked 2>/dev/null)" = "b false" ]; then
        exec ${config.programs.chromium.package}/bin/google-chrome-stable \
          --password-store=kwallet6 \
          --autoplay-policy=no-user-gesture-required
      fi
      ${pkgs.coreutils}/bin/sleep 0.1
    done

    echo "KWallet Secret Service did not become ready; refusing to start Chrome with an ephemeral encryption key" >&2
    exit 1
  '';

  # Ctrl+Space toggles Voxtype dictation (desktop only). Also used by the game
  # focus listener below to remove and restore the bind.
  voxtypeBind = "CTRL, SPACE, exec, voxtype record toggle";

  # Game mode while a game window has focus: normal Caps Lock / Escape and no
  # Voxtype bind (Hyprland would swallow Ctrl+Space). Everywhere else:
  # caps:swapescape and the Voxtype bind. Follows Hyprland's event socket
  # (activewindow>>CLASS,TITLE) and changes things only when the mode changes.
  gameFocusMode = pkgs.writeShellApplication {
    name = "hypr-game-focus-mode";
    runtimeInputs = [pkgs.socat pkgs.hyprland pkgs.gnused];
    text = ''
      sock="$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket2.sock"
      mode=""
      set_mode() {
        [ "$1" = "$mode" ] && return
        mode="$1"
        # Unbind first in both modes so the bind can never be added twice.
        hyprctl keyword unbind CTRL,SPACE >/dev/null
        if [ "$mode" = game ]; then
          hyprctl keyword input:kb_options "" >/dev/null
        else
          hyprctl keyword input:kb_options caps:swapescape >/dev/null
          hyprctl keyword bind "${voxtypeBind}" >/dev/null
        fi
      }
      apply_for() {
        case "''${1,,}" in
          fortniteclient-win64-shipping.exe | steam_app_*) set_mode game ;;
          *) set_mode normal ;;
        esac
      }
      active_class() {
        hyprctl activewindow | sed -n 's/^[[:space:]]*class: //p'
      }
      # Apply once for whatever already has focus, then follow focus changes.
      apply_for "$(active_class)"
      socat -U - UNIX-CONNECT:"$sock" | while IFS= read -r line; do
        case "$line" in
          activewindow\>\>*)
            class="''${line#activewindow>>}"
            apply_for "''${class%%,*}"
            ;;
          configreloaded\>\>*)
            # A reload restores the config's options and binds; re-apply.
            mode=""
            apply_for "$(active_class)"
            ;;
        esac
      done
    '';
  };
in {
  wayland.windowManager.hyprland = {
    enable = true;
    settings = {
      # autostart
      "$fileManager" = "thunar";
      "$terminal" = "ghostty";
      # "$terminal" = "wezterm";
      "$menu" = "rofi";
      "$mainMod" = "ALT";

      general = {
        layout = "dwindle";
        gaps_in = 1;
        gaps_out = 0;
        border_size = 1;
        "col.active_border" = "rgba(33ccffee) rgba(00ff99ee) 45deg";
        "col.inactive_border" = "rgba(595959aa)";
      };
      exec-once = [
        "copyq --start-server"
        "wl-paste --type text --watch cliphist store # Stores only text data"
        "dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP"
        "wl-paste --type image --watch cliphist store # Stores only image data"
        "macro_go 'chromium' '.spotify-wrapped'"
        "sleep 1 && waybar"
      ];

      input = {
        kb_layout = "us";
        kb_options = "caps:swapescape";
        follow_mouse = 2;
        scroll_factor = 0.7;
        accel_profile = "flat";

        touchpad = {natural_scroll = true;};
        repeat_delay = 250;
        repeat_rate = 50;
      };
      # gestures = { workspace_swipe = true; };

      cursor = {inactive_timeout = 5;};
      misc = {
        disable_hyprland_logo = true;
        always_follow_on_dnd = true;
        middle_click_paste = false;
        # Allow application activation requests, including notification clicks.
        focus_on_activate = true;
      };

      dwindle = {preserve_split = true;};

      decoration = {
        rounding = 4;
        active_opacity = 1.0;
        inactive_opacity = 1.0;

        blur = {
          enabled = false;
          size = 3;
          passes = 1;
        };
      };

      animations = {
        enabled = true;

        bezier = ["myBezier, 0.05, 0.9, 0.1, 1.05"];

        animation = [
          "windows, 1, 7, myBezier"
          "windowsOut, 1, 7, default, popin 80%"
          "border, 1, 10, default"
          "borderangle, 1, 8, default"
          "fade, 1, 7, default"
          "workspaces, 1, 6, default"
        ];
      };

      bind = [
        # show keybinds list
        "$mainMod, F1, exec, show-keybinds"
        "SUPER, v, exec, copyq show"
        # Example binds, see https://wiki.hyprland.org/Configuring/Binds/ for more
        "SUPER, D, exec, vesktop"
        "SUPER, S, exec, spotify"
        "SUPER, period, exec, emote"
        "$mainMod, RETURN, exec, $terminal"
        "$mainMod, Q, killactive,"
        "$mainMod, M, exec, hyprlock"
        "$mainMod, C, exec, chromium-browser"
        "$mainMod, E, exec, $fileManager"
        "$mainMod, V, togglefloating,"
        "$mainMod, SPACE, exec, $menu -show drun -show-icons"
        "$mainMod, P, pseudo" # dwindle
        "$mainMod, B, togglesplit"

        # Move focus with mainMod + arrow keys
        "$mainMod, h, movefocus, l"
        "$mainMod, l, movefocus, r"
        "$mainMod, k, movefocus, u"
        "$mainMod, j, movefocus, d"

        # Move active window with mainMod + Shift + HJKL
        "$mainMod SHIFT, h, movewindow, l"
        "$mainMod SHIFT, l, movewindow, r"
        "$mainMod SHIFT, k, movewindow, u"
        "$mainMod SHIFT, j, movewindow, d"

        # Switch workspaces with mainMod + [0-9]
        "$mainMod, 1, workspace, 1"
        "$mainMod, 2, workspace, 2"
        "$mainMod, 3, workspace, 3"
        "$mainMod, 4, workspace, 4"
        "$mainMod, 5, workspace, 5"
        "$mainMod, 6, workspace, 6"
        "$mainMod, 7, workspace, 7"
        "$mainMod, 8, workspace, 8"
        "$mainMod, 9, workspace, 9"
        "$mainMod, 0, workspace, 10"

        # Move active window to a workspace with mainMod + SHIFT + [0-9]
        "$mainMod SHIFT, 1, movetoworkspace, 1"
        "$mainMod SHIFT, 2, movetoworkspace, 2"
        "$mainMod SHIFT, 3, movetoworkspace, 3"
        "$mainMod SHIFT, 4, movetoworkspace, 4"
        "$mainMod SHIFT, 5, movetoworkspace, 5"
        "$mainMod SHIFT, 6, movetoworkspace, 6"
        "$mainMod SHIFT, 7, movetoworkspace, 7"
        "$mainMod SHIFT, 8, movetoworkspace, 8"
        "$mainMod SHIFT, 9, movetoworkspace, 9"
        "$mainMod SHIFT, 0, movetoworkspace, 10"

        # media and volume controls
        ",XF86AudioPlay,exec, playerctl play-pause"
        ",XF86AudioNext,exec, playerctl next"
        ",XF86AudioPrev,exec, playerctl previous"
        ",XF86AudioStop,exec, playerctl stop"
        # Example special workspace (scratchpad)
        "$mainMod, S, togglespecialworkspace, magic"
        "$mainMod SHIFT, S, movetoworkspace, special:magic"

        # Scroll through existing workspaces with mainMod + scroll
        "$mainMod, mouse_down, workspace, e+1"
        "$mainMod, mouse_up, workspace, e-1"

        # SCREENSHOT
        "$mainMod,code:117, exec, pactl set-sink-mute @DEFAULT_SINK@ toggle"
      ] ++ lib.optionals (machine == "desktop") [
        # Press Ctrl+Space once to start dictation and again to stop.
        voxtypeBind
      ];

      # mouse binding
      bindm = [
        "$mainMod, mouse:272, movewindow"
        "$mainMod, mouse:273, resizewindow"
      ];

      # windowrule (v0.53+ syntax)
      windowrule = [
        "match:class ^(rofi)$, pin 1"
        "match:class ^(org.pulseaudio.pavucontrol)$, float 1"
        "match:class ^(org.pulseaudio.pavucontrol)$, size 900 450"
        "match:class ^(com.github.wwmm.easyeffects)$, float 1"
        "match:class ^(com.github.wwmm.easyeffects)$, size 900 450"
        "match:class ^(com.github.hluk.copyq)$, float 1"
        "match:class ^(com.github.hluk.copyq)$, size 422 652"

        # Fortnite: tell the game it is fullscreen, but keep the window
        # maximized (internal state 1) so it stays below Waybar. Ignore the
        # game's own fullscreen requests so it cannot cover the bar again.
        "match:class ^(fortniteclient-win64-shipping\\.exe)$, fullscreen_state 1 2"
        "match:class ^(fortniteclient-win64-shipping\\.exe)$, suppress_event fullscreen"

        # "suppressevent maximize" # Removed in v0.53 - need new syntax
      ];
    };

    extraConfig = let
      laptopConfig = ''
        monitor = eDP-1,2240x1400,0x0,1
        input {
          sensitivity = 0.9
        }

        exec-once= hypridle
      '';
      # monitor=DP-3,1920x1080@144,0x0,1
      # monitor=HDMI-A-1,1920x1080,-1080x-200,1,transform,3
      # monitor=desc:Sharp Corporation LC40LB601U,preferred,-1920x0,1
      # workspace=9, monitor:HDMI-A-1
      desktopConfig = ''
        exec-once=[workspace 1 silent] ${chromeWithKWallet}
        exec-once=[workspace 9 silent] vesktop & hyprctl dispatch workspace 9
        exec-once=${gameFocusMode}/bin/hypr-game-focus-mode
      '';
    in ''
      ${
        if machine == "laptop"
        then laptopConfig
        else desktopConfig
      }

      source = ~/.config/hypr/monitors.conf
      source = ~/.config/hypr/workspaces.conf
      exec-once = nm-applet --indicator
      exec-once = fusuma
      exec-once = ~/.config/hypr/load-wallpaper.sh
      exec-once = systemctl --user set-environment NIX_XDG_DESKTOP_PORTAL_DIR=/run/current-system/sw/share/xdg-desktop-portal/portals
      exec-once = systemctl --user import-environment PATH
      exec-once = systemctl --user restart xdg-desktop-portal xdg-desktop-portal-gtk

      xwayland {
        force_zero_scaling = true
      }

      env = XCURSOR_SIZE,24
      env = HYPRCURSOR_SIZE,24
      device {
        name = epic-mouse-v1
        sensitivity = -0.5
      }
      bind = SUPER_SHIFT, S, exec, grim -g "$(slurp -d)" - | wl-copy
      bind = ALT, R, submap, resize
      # will start a submap called "resize"
      submap = resize
      # sets repeatable binds for resizing the active window
      binde = , l, resizeactive, 50 0
      binde = , h, resizeactive, -50 0
      binde = , k, resizeactive, 0 -40
      binde = , j, resizeactive, 0 40 # use reset to go back to the global submap
      bind = , escape, submap, reset
      # will reset the submap, meaning end the current one and return to the global one
      submap = reset
      bind = $mainMod,code:117, exec, pactl set-sink-mute @DEFAULT_SINK@ toggle
      bindl=, XF86AudioMute, exec, pactl set-sink-mute @DEFAULT_SINK@ toggle
      bindel=, XF86AudioLowerVolume, exec, pactl -- set-sink-volume 0 -5%
      bindel=, XF86AudioRaiseVolume, exec, pactl -- set-sink-volume 0 +5%
      bindel=, XF86MonBrightnessDown, exec, brightnessctl s 5%-
      bindel=, XF86MonBrightnessUp, exec, brightnessctl s 5%+
    '';
  };
}
