{
  lib,
  username,
  ...
}: {
  # Keep both profiles available and remember the last selected GRUB entry.
  # This is the last selection, not a last-successful-boot mechanism.
  boot.loader.timeout = 5;
  boot.loader.grub.default = "saved";
  # The pinned NixOS generator omits a space before ']' in this function.
  # Override it so saved-entry updates work, while preserving one-shot boots.
  boot.loader.grub.extraConfig = ''
    function savedefault {
      if [ -z "''${boot_once}" ]; then
        saved_entry="''${chosen}"
        save_env saved_entry
      fi
    }
  '';
  system.nixos.tags = ["server"];

  specialisation.desktop.configuration = {
    profiles.graphical.enable = true;
    system.nixos.tags = lib.mkForce ["desktop"];
    boot.loader.grub.configurationName = lib.mkForce "Hyprland Desktop";

    home-manager.users.${username}.imports = [
      ../users/primary/hm-desktop.nix
    ];
  };
}
