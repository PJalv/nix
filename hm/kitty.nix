{ ... }: {
  programs.kitty = {
    enable = true;
    themeFile = "Catppuccin-Mocha";

    font = {
      name = "FiraCode Nerd Font Mono";
      size = 12.5;
    };

    settings = {
      background_opacity = "0.94";
      hide_window_decorations = true;
      confirm_os_window_close = 0;
      paste_actions = "no-op";

      # Match Ghostty's bottom tabs and the GTK styling in ghostty.nix.
      tab_bar_edge = "bottom";
      tab_bar_style = "separator";
      tab_separator = " │ ";
      tab_title_template = "{title}";
      active_tab_font_style = "normal";
      inactive_tab_font_style = "normal";
      active_tab_foreground = "#ffffff";
      active_tab_background = "#2d2d2d";
      inactive_tab_foreground = "#9ca3af";
      inactive_tab_background = "#1a1a1a";
      tab_bar_background = "#0a0a0a";

      # Kitty has no direct equivalent of Ghostty's inactive-split opacity
      # or GTK tab font size, padding, and translucent tab-bar background.
    };

    keybindings = {
      "ctrl+shift+j" = "remote_control scroll-window 0.7p";
      "ctrl+shift+k" = "remote_control scroll-window 0.7p-";
      "alt+shift+h" = "previous_tab";
      "alt+shift+l" = "next_tab";
    };
  };
}
