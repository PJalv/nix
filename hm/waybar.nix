{ pkgs, lib, machine ? "desktop", inputs, dotfilesDir, ... }:

let
  voxtype = import ../pkgs/voxtype.nix {inherit pkgs inputs;};
in
{

  programs.waybar = {
    enable = true;
    systemd.enable = false;
    style = ''
      ${builtins.readFile "${dotfilesDir}/.config/waybar/styles/style.css"}

      #custom-voice_typer {
        padding: 0 8px;
      }

      #custom-voice_typer.recording {
        color: #f38ba8;
      }

      #custom-voice_typer.transcribing {
        color: #f9e2af;
      }
    '';
    settings = [{
      height = 20;
      layer = "top";
      position = "top";
      tray = { spacing = 10; };
      modules-center = [ "custom/time" ];
      modules-left =
        [ "hyprland/workspaces" "custom/media" "custom/process_volume" ]
        ++ lib.optionals (machine == "desktop") [ "custom/voice_typer" ];
      modules-right = [ "pulseaudio" "custom/network" "cpu" "memory" "backlight" ]
        ++ (if machine == "laptop" then [
        "power-profiles-daemon"
        "temperature"
        "battery"
      ] else
        [ ]) ++ [ "clock" "tray" "custom/power_menu" ];
      battery = {
        format = "{capacity}% {icon} ";
        format-alt = "{time} {icon}";
        format-charging = "{capacity}%  ";
        format-icons = [ " " " " " " " " " " ];
        format-plugged = "{capacity}%  ";
        states = {
          critical = 15;
          warning = 30;
        };
      };
      power-profiles-daemon = {
        format = "{icon}";
        # format = "Power profile: {profile}\nDriver: {driver}";
        tooltip = true;
        format-icons = {
          default = " ";
          performance = " ";
          balanced = " ";
          power-saver = " ";
        };
      };
      backlight = {
        format = "{percent}% {icon}";
        furmat-icons = [ " " " " " " " " " " " " " " " " " " ];
      };
      clock = {
        tooltip-format = ''
          <big>{:%A, %d.%B %Y }</big>
          <tt><small>{calendar}</small></tt>'';
        format = "{:%I:%M:%S}";
        format-alt = " {:%d/%m/%Y  %H:%M:%S}";
        interval = 1;
      };
      cpu = {
        format = "{usage}%  ";
        tooltip = false;
        interval = 2;
      };
      memory = {
        interval = 5;
        format = "{}%  ";
      };
      "custom/network" = {
        exec = "${dotfilesDir}/.config/waybar/network-cycler.sh";
        return-type = "json";
        interval = 1;
        on-scroll-up = "${dotfilesDir}/.config/waybar/network-cycler.sh --prev && ${dotfilesDir}/.config/waybar/network-cycler.sh";
        on-scroll-down = "${dotfilesDir}/.config/waybar/network-cycler.sh --next && ${dotfilesDir}/.config/waybar/network-cycler.sh";
        tooltip = true;
      };
      "custom/time" = {
        exec = "date '+%a %d %B %I:%M:%S %p'";
        format = "{}";
        interval = 1;
      };
      "custom/media" = {
        exec = ''
          playerctl --follow metadata --format '{"text": "{{ artist }} - {{ title }}", "class": "custom-spotify", "alt": "spotify"}' --player=spotify'';
        format = "{}  ";
        return-type = "json";
        on-click = "playerctl --player=spotify,vlc play-pause";
        on-scroll-up = "playerctl --player=spotify,vlc next";
        on-scroll-down = "playerctl --player=spotify,vlc previous";
      };
      "custom/process_volume" = {
        exec = "${dotfilesDir}/.config/waybar/apps_volume chromium spotify";
        format = "{}";
        return-type = "json";
      };
      "custom/voice_typer" = {
        exec = "${voxtype}/bin/voxtype status --follow --format json --extended";
        format = "{}";
        return-type = "json";
        tooltip = true;
        on-click = "${voxtype}/bin/voxtype record toggle";
      };
      "custom/power_menu" = {
        format = "⏻ ";
        on-click = ''
        hyprctl -j monitors | jq -r '.[] | select(.focused==true).id' | xargs syspower -m
        '';
      };
      pulseaudio = {
        scroll-step = 2;
        format = "{volume}% {icon} {format_source}";
        format-bluetooth = "{volume}% {icon} {format_source}";
        format-bluetooth-muted = " {icon} {format_source}";
        format-icons = {
          car = "";
          default = [ " " " " "  " ];
          handsfree = " ";
          headphones = " ";
          headset = " ";
          phone = " ";
          portable = " ";
        };
        format-muted = "  {format_source}";
        format-source = "{volume}% ";
        format-source-muted = " ";
        on-click = "pavucontrol";
        on-click-middle = "pactl set-sink-mute 0 toggle";
        on-click-left = "easyeffects";
      };
      "hyprland/mode" = { format = ''<span style="italic">{}</span>''; };
      "hyprland/workspaces" = {
        format = "{name}";
        format-active = "<span foreground='#cdd6f4' font-weight='bold'>{name}</span>";
      };
      temperature = {
        critical-threshold = 80;
        format = "{temperatureC}°C {icon}";
        format-icons = [ "" "" "" ];
      };
    }];
  };

  xdg.configFile."waybar/mocha.css".text = ''
    @define-color rosewater #f5e0dc;
    @define-color flamingo #f2cdcd;
    @define-color pink #f5c2e7;
    @define-color mauve #cba6f7;
    @define-color red #f38ba8;
    @define-color maroon #eba0ac;
    @define-color peach #fab387;
    @define-color yellow #f9e2af;
    @define-color green #a6e3a1;
    @define-color teal #94e2d5;
    @define-color sky #89dceb;
    @define-color sapphire #74c7ec;
    @define-color blue #89b4fa;
    @define-color lavender #b4befe;
    @define-color text #cdd6f4;
    @define-color subtext1 #bac2de;
    @define-color subtext0 #a6adc8;
    @define-color overlay2 #9399b2;
    @define-color overlay1 #7f849c;
    @define-color overlay0 #6c7086;
    @define-color surface2 #585b70;
    @define-color surface1 #45475a;
    @define-color surface0 #313244;
    @define-color base #1e1e2e;
    @define-color mantle #181825;
    @define-color crust #11111b;
  '';
}

