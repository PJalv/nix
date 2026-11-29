# users/

## Responsibility

User-scoped Nix modules for this repository. This subtree assembles per-user system and Home Manager configuration for the primary workstation profiles and the lightweight `remote` Home Manager profile.

## Design Patterns/Structure

- Profile-oriented layout: the primary profile contains a shared system module plus machine-specific hardware/module fragments.
- Home Manager is split from NixOS system config: `hm-base.nix` defines shell and development state, `hm-desktop.nix` defines graphical state, and `hm.nix` combines both for always-graphical hosts.
- Declarative composition via `lib.mkMerge` and `lib.mkIf` layers common, graphical, desktop-host, and laptop settings.
- Generated hardware config files are kept alongside the profile that consumes them.

## Data & Control Flow

- The primary profile module imports the selected hardware configuration based on `machine`.
- Common server packages and services are applied first. The `profiles.graphical.enable` option adds the display, audio, portal, gaming, and GUI layers.
- The physical desktop keeps GPU compute, Docker, SSH, and networking in its default headless boot. Its NixOS specialisation adds the graphical NixOS and Home Manager modules.
- Home Manager files consume repo-local dotfiles and shared HM modules, then add either base user tooling or desktop integration.
- The `remote` profile only wires minimal shell/dev tooling and user-session settings.

## Integration Points

- NixOS system services: boot loader, networking, hardware, PipeWire, X11/Wayland, OpenSSH, Docker, firewall, and user accounts.
- Desktop integration: Hyprland, greetd, SDDM, xdg-desktop-portal, Wayland utilities, and GUI apps.
- Dev tooling: Home Manager, direnv, Git/GH, compilers, language servers, and Nix flakes.
- External inputs: flake inputs for `spicetify-nix`, `llm-agents`, and `mex` packages.
