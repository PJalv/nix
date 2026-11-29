{
  pkgs,
  lib,
  machine ? "desktop",
  ...
}: {
  aiAgents = {
    enable = true;
    tools.grokBot.enable = machine != "server";
  };

  home.packages = with pkgs; [
    lazygit
    bat
    hyperfine
    alejandra
    tmux
    zoxide
    tree-sitter
    jq
    git-repo
    ncdu
    syspower
    glab
    mosh
    pay-respects
    lua
    deno
    xdg-utils
  ];

  imports = [
    ../../hm/zsh.nix
    ../../hm/starship.nix
    ../../hm/work-ip-client.nix
  ];

  programs.workIpClient.enable = lib.mkIf (machine == "laptop") true;

  programs.direnv = {
    enable = true;
    enableZshIntegration = true;
    nix-direnv.enable = true;
  };

  programs.git = {
    enable = true;
    settings = {
      user.name = lib.mkDefault "NixOS User";
      user.email = lib.mkDefault "user@example.invalid";
      init.defaultBranch = "main";
      pull.rebase = true;
      rebase.autoStash = true;
    };
  };

  programs.gh.enable = true;
  home.stateVersion = lib.mkDefault (
    if machine == "server"
    then "24.11"
    else "24.05"
  );
}
