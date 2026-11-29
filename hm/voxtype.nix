{
  pkgs,
  lib,
  machine ? "desktop",
  inputs,
  config,
  ...
}: let
  voxtype = import ../pkgs/voxtype.nix {inherit pkgs inputs;};
  whistle = import ./whistle-package.nix {inherit pkgs;};
  backend = pkgs.writeShellApplication {
    name = "voxtype-backend";
    runtimeInputs = [pkgs.coreutils pkgs.systemd];
    text = ''
      case "''${1:-}" in
        whistle|whisper) ;;
        *) echo "Usage: voxtype-backend whistle|whisper" >&2; exit 2 ;;
      esac
      state="''${XDG_STATE_HOME:-$HOME/.local/state}/voxtype"
      mkdir -p "$state"
      printf '%s\n' "$1" > "$state/backend"
      if [ "$1" = whistle ]; then
        systemctl --user start whistle.service
      fi
      systemctl --user restart voxtype.service
      echo "Voxtype now uses $1"
    '';
  };
  daemon = pkgs.writeShellApplication {
    name = "voxtype-daemon";
    runtimeInputs = [pkgs.coreutils];
    text = ''
      mode=local
      state="''${XDG_STATE_HOME:-$HOME/.local/state}/voxtype/backend"
      if [ -f "$state" ] && [ "$(cat "$state")" = whistle ]; then
        mode=remote
      fi
      exec ${voxtype}/bin/voxtype \
        --config ${config.xdg.configHome}/voxtype/config.toml \
        --whisper-mode "$mode" daemon
    '';
  };
in {
  config = lib.mkIf (machine == "desktop") {
    home.packages = [backend whistle];

    xdg.configFile."voxtype/config.toml" = {
      force = true;
      text = ''
      state_file = "auto"

      [hotkey]
      enabled = false

      [audio]
      device = "default"
      sample_rate = 16000
      max_duration_secs = 60

      [whisper]
      mode = "local"
      remote_endpoint = "http://127.0.0.1:8178"
      remote_model = "whistle"
      remote_timeout_secs = 60
      model = "${voxtype.trialModel}"
      language = "en"
      translate = false
      on_demand_loading = false
      threads = 8
      gpu_device = 0
      gpu_isolation = false
      flash_attention = true
      context_window_optimization = false
      eager_processing = false

      [vad]
      enabled = true
      threshold = 0.5
      min_speech_duration_ms = 100

      [output]
      mode = "paste"
      paste_keys = "shift+insert"
      fallback_to_clipboard = true
      restore_clipboard = false
      # Zero selects Voxtype's hard-coded 100 ms pre-paste fallback.
      pre_type_delay_ms = 5
      type_delay_ms = 0

      [output.notification]
      on_recording_start = false
      on_recording_stop = false
      on_transcription = true

      [status]
      icon_theme = "nerd-font"
      '';
    };

    systemd.user.services.whistle = {
      Unit = {
        Description = "Local Whistle CPU speech-to-text service";
        PartOf = ["graphical-session.target"];
        Before = ["voxtype.service"];
      };
      Service = {
        Type = "simple";
        ExecStart = "${whistle}/bin/whistle-server";
        ExecStartPost = "${pkgs.writeShellScript "wait-for-whistle" ''
          for attempt in $(seq 1 100); do
            ${pkgs.curl}/bin/curl --silent --fail http://127.0.0.1:8178/health >/dev/null && exit 0
            sleep 0.1
          done
          exit 1
        ''}";
        Restart = "on-failure";
        RestartSec = 2;
        NoNewPrivileges = true;
        RestrictAddressFamilies = ["AF_INET" "AF_UNIX"];
        IPAddressDeny = "any";
        IPAddressAllow = "localhost";
        UMask = "0077";
      };
      Install.WantedBy = ["graphical-session.target"];
    };

    systemd.user.services.voxtype = {
      Unit = {
        Description = "Voxtype push-to-talk voice-to-text daemon";
        Documentation = "https://voxtype.io";
        PartOf = ["graphical-session.target"];
        Wants = ["whistle.service"];
        After = ["graphical-session.target" "pipewire.service" "pipewire-pulse.service" "whistle.service"];
      };

      Service = {
        Type = "simple";
        ExecStart = "${daemon}/bin/voxtype-daemon";
        ExecStartPost = "${pkgs.writeShellApplication {
          name = "verify-voxtype-vulkan";
          runtimeInputs = [pkgs.coreutils pkgs.systemd pkgs.jq pkgs.gnugrep];
          text = ''
            state="''${XDG_STATE_HOME:-$HOME/.local/state}/voxtype/backend"
            if [ -f "$state" ] && [ "$(cat "$state")" = whistle ]; then
              exit 0
            fi
            for _attempt in $(seq 1 120); do
              if ${voxtype}/bin/voxtype info accel --json | jq -e '.state == "gpu" and .backend == "vulkan"' >/dev/null; then
                pid=$(systemctl --user show voxtype.service --property MainPID --value)
                if journalctl --user "_PID=$pid" --no-pager | grep -F 'AMD Radeon RX 9060 XT' >/dev/null; then
                  exit 0
                fi
              fi
              sleep 1
            done
            echo "Voxtype trial requires observed Vulkan acceleration on RX 9060 XT; refusing CPU fallback" >&2
            exit 1
          '';
        }}/bin/verify-voxtype-vulkan";
        TimeoutStartSec = 180;
        Restart = "no";
      };

      Install.WantedBy = ["graphical-session.target"];
    };
  };
}
