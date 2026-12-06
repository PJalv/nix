{
  inputs,
  lib,
  pkgs,
  username,
  ...
}: let
  # Newer Heroic (Fortnite EAC v2 needs >= 2.22.4) and GE-Proton, taken from a
  # separate nixos-unstable input so the rest of the desktop package set and the
  # 6.18 GPU kernel pin stay where they are.
  gamingPkgs = inputs.gaming-nixpkgs.legacyPackages.${pkgs.stdenv.hostPlatform.system};

  eacCaPem = "${pkgs.cachyosKernels.cachyos-eac-signing-key}/usr/share/cachyos-eac/cachyos-eac-ca.crt";

  # Upstream cachyos-eac-install has two NixOS bugs on this host:
  # 1. It defaults to /run/current-system/specialisation/eac, which does not
  #    exist when booted into specialisation.desktop or after `nixos-rebuild boot`
  #    (the new generation lives under /nix/var/nix/profiles/system/specialisation/eac).
  # 2. It writes `options $(cat $spec/kernel-params)` without prepending
  #    `init=<toplevel>/init`, which causes NixOS stage-1 to fail with
  #    "stage 2 init script (/mnt-root/init) not found".
  #
  # Patch only those two lines while keeping all upstream paths, runtimeInputs,
  # and sbverify checks intact.
  cachyos-eac-install-fixed = lib.hiPrio (
    pkgs.runCommand "cachyos-eac-install" {
      nativeBuildInputs = [pkgs.bash];
    } ''
      mkdir -p "$out/bin"
      cp "${pkgs.cachyosKernels.cachyos-eac-install}/bin/cachyos-eac-install" "$out/bin/cachyos-eac-install"
      chmod 0755 "$out/bin/cachyos-eac-install"

      substituteInPlace "$out/bin/cachyos-eac-install" \
        --replace-fail \
          'spec=/run/current-system/specialisation/eac' \
          'spec=/nix/var/nix/profiles/system/specialisation/eac; [ -d "$spec" ] || spec=/run/current-system/specialisation/eac' \
        --replace-fail \
          'opts=$(cat "$spec/kernel-params")' \
          'spec_real=$(readlink -f "$spec"); [ -x "$spec_real/init" ] || die "$spec_real/init is missing; cannot determine NixOS stage-2 init"; opts="init=$spec_real/init $(cat "$spec/kernel-params")"' \
        --replace-fail \
          'run install -m644 "$tmp_entry" "$entry"' \
          'if [ "$dry_run" -eq 1 ]; then printf "=== %s ===\n" "$entry" >&2; cat "$tmp_entry" >&2; fi; run install -m644 "$tmp_entry" "$entry"'

      bash -n "$out/bin/cachyos-eac-install"
    ''
  );

  # `cachyos-eac-sign-boot`: runs after every GRUB install (nixos-rebuild
  # boot/switch) and can be run by hand with sudo. Never fails the rebuild; it
  # only prints warnings.
  #  1. Once sbctl keys exist, sign grubx64.efi and every normal kernel in
  #     /boot/kernels with the owner's db key so GRUB keeps booting with Secure
  #     Boot ON (same approach as CachyOS eac-setup for GRUB). Files already
  #     signed by the CachyOS EAC CA or by the owner's key are left alone.
  #  2. With Windows removed, copy the signed GRUB to the firmware fallback
  #     path \EFI\Boot\bootx64.efi.
  #  3. Once the EAC entry is installed, refresh it so it always boots the
  #     newest generation's eac specialisation (it has a single slot).
  eacBootHook = pkgs.writeShellScriptBin "cachyos-eac-sign-boot" ''
    set -u
    export PATH=${lib.makeBinPath [pkgs.sbctl pkgs.sbsigntool pkgs.coreutils]}:''${PATH:-}
    [ "$(id -u)" -eq 0 ] || { echo "run as root: sudo cachyos-eac-sign-boot" >&2; exit 1; }
    esp=/boot
    owner_cert=/var/lib/sbctl/keys/db/db.pem

    if [ -f "$owner_cert" ]; then
      for f in "$esp/EFI/NixOS-boot/grubx64.efi" "$esp"/kernels/*-bzImage; do
        [ -f "$f" ] || continue
        if sbverify --cert ${eacCaPem} "$f" >/dev/null 2>&1; then
          continue # CachyOS-signed EAC kernel: never re-sign
        fi
        if sbverify --cert "$owner_cert" "$f" >/dev/null 2>&1; then
          continue # already signed with the owner's key
        fi
        echo "secure-boot: signing $f"
        sbctl sign "$f" >/dev/null || echo "secure-boot: WARNING: could not sign $f" >&2
      done
    else
      echo "secure-boot: no sbctl keys yet; GRUB and kernels left unsigned"
    fi

    # Windows is gone: keep the firmware's removable-media fallback path
    # (\EFI\Boot\bootx64.efi) pointing at the (signed) GRUB, so NixOS still
    # boots if the firmware ever loses its boot entries. The GRUB image finds
    # /boot/grub by filesystem UUID, so it works from this path too.
    grub="$esp/EFI/NixOS-boot/grubx64.efi"
    fallback="$esp/EFI/Boot/bootx64.efi"
    if [ ! -e "$esp/EFI/Microsoft" ] && [ -f "$grub" ]; then
      if [ "$(sha256sum <"$grub")" != "$(sha256sum <"$fallback" 2>/dev/null)" ]; then
        echo "secure-boot: updating firmware fallback $fallback from GRUB"
        install -D -m755 "$grub" "$fallback" || echo "secure-boot: WARNING: could not update $fallback" >&2
      fi
    fi

    if [ -d "$esp/EFI/cachyos-eac" ]; then
      echo "cachyos-eac: refreshing the EAC boot entry"
      ${cachyos-eac-install-fixed}/bin/cachyos-eac-install --esp "$esp" --no-firmware-entry >/dev/null ||
        echo "cachyos-eac: WARNING: cachyos-eac-install failed; run it by hand" >&2
    fi
  '';
in {
  imports = [
    inputs.nix-cachyos-kernel.nixosModules.cachyos-eac
    ./easyanticheat-eos.nix
  ];

  nixpkgs.overlays = [
    inputs.nix-cachyos-kernel.overlays.pinned
    (_final: _prev: {
      inherit (gamingPkgs) heroic proton-ge-bin;
    })
  ];

  # Build the separate prebuilt, CachyOS-signed `eac` specialisation without
  # modifying the normal 6.18.x kernel or headless/desktop GRUB entries.
  cachyos-eac.enable = true;

  # GRUB stays the default boot manager. GRUB 2.12 enters lockdown under Secure
  # Boot; the embedded tpm verifier claims each file (grub-core/commands/tpm.c)
  # and, with shim-lock disabled, `linux` loads kernels through firmware
  # LoadImage, which checks them against db. Harmless while Secure Boot is off.
  boot.loader.grub.extraGrubInstallArgs = [
    "--modules=tpm"
    "--disable-shim-lock"
  ];
  boot.loader.grub.extraInstallCommands = ''
    ${eacBootHook}/bin/cachyos-eac-sign-boot ||
      echo "cachyos-eac-sign-boot failed; GRUB itself is installed. Run: sudo cachyos-eac-sign-boot" >&2
  '';

  # Mirror the graphical desktop profile onto the `eac` specialisation so
  # booting the CachyOS EAC firmware entry starts Hyprland + gaming rather than
  # inheriting the headless server parent.
  specialisation.eac.configuration = {
    profiles.graphical.enable = true;
    system.nixos.tags = lib.mkForce ["eac"];
    boot.loader.grub.configurationName = lib.mkForce "Hyprland Desktop (EAC - DO NOT BOOT FROM GRUB)";

    home-manager.users.${username}.imports = [
      ../users/primary/hm-desktop.nix
    ];

    # First protected Fortnite launch runs `pkexec` to authorize UID 1000 and
    # record prod-fn; ensure a graphical polkit agent is active in Hyprland.
    systemd.user.services.lxqt-policykit-agent = {
      description = "LXQt PolicyKit Authentication Agent";
      wantedBy = ["graphical-session.target"];
      partOf = ["graphical-session.target"];
      after = ["graphical-session.target"];
      serviceConfig = {
        ExecStart = "${pkgs.lxqt.lxqt-policykit}/bin/lxqt-policykit-agent";
        Restart = "on-failure";
        RestartSec = 2;
      };
    };

    # Pre-installed EAC service so Epic's installer never has to escalate out of
    # Proton (fails on NixOS with error 13). Binary from the `eacSetup` input.
    services.easyanticheat-eos = {
      enable = true;
      src = inputs.eacSetup + "/EasyAntiCheat_EOS_Setup";
      authorizedUids = [1000];
    };
  };

  environment.etc."cachyos-eac/cachyos-eac-ca.der".source =
    "${pkgs.cachyosKernels.cachyos-eac-signing-key}/usr/share/cachyos-eac/cachyos-eac-ca.der";

  environment.systemPackages = [
    cachyos-eac-install-fixed
    eacBootHook
    pkgs.sbctl
    pkgs.sbsigntool
    pkgs.efibootmgr
    pkgs.mokutil
  ];
}
