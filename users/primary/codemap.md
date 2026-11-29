# users/primary/

## Responsibility

Primary user profile. This folder defines the shared system module, machine-specific hardware configs, and the Home Manager profile used by the desktop/laptop variants.

## Design Patterns/Structure

- Shared system module: `user.nix` parameterizes `machine` and `username` to reuse the same base across machines.
- Variant layering: `profiles.graphical.enable` controls local GUI services and packages; machine checks add physical desktop GPU/compute settings or laptop power settings.
- Generated hardware files are separate from policy/config and imported by the shared module.
- Home Manager is split into `hm-base.nix` for shell/development tools and `hm-desktop.nix` for graphical applications and session modules. `hm.nix` combines them for the laptop.

## Data & Control Flow

- `user.nix` selects the machine-specific hardware file and establishes the server-capable base. The base uses `multi-user.target`; enabling `profiles.graphical` switches to `graphical.target` and adds desktop services.
- The desktop host keeps SSH, Docker, AMD Vulkan/OpenCL support, ROCm diagnostics, and network services in both modes. Its `desktop` specialisation enables greetd, Hyprland, gaming, audio, portals, and graphical Home Manager state.
- The laptop enables the graphical profile by default and uses SDDM plus its power-management hooks.
- `hm-base.nix` provides shell, Git, direnv, and agent tools. `hm-desktop.nix` adds dotfiles, GUI packages, Hyprland modules, browser configuration, and theming.
- `wsl.nix` reuses a trimmed-down system configuration for WSL-like environments with the same user account shape.

## Integration Points

- NixOS modules for networking, Bluetooth, printing/media, ports/firewall, and user/group membership.
- Compute tooling: Docker, AMDGPU, Mesa/Vulkan, ROCm OpenCL, `/dev/kfd` access through `render`/`video` groups, and GPU diagnostic utilities.
- Desktop tooling: Hyprland, greetd, SDDM, Wayland portals, Steam/gaming, and graphical applications.
- Home Manager integration: shell, Git, Chromium, GTK theming, cursor theming, KDE Connect, and shared dotfiles.
- External packages/inputs: `stremio-linux-shell`, `spicetify-nix`, `llm-agents`, `mex`, and `opencode`-related packages.
