# Home Manager settings specific to the work Mac, appended in hosts.nix.
{inputs, ...}: {
  home.packages = [inputs.rex.packages.aarch64-darwin.rex];

  programs.helix.settings.theme = "qt_creator_dark";

  # nixd completes pkgs; the host flake supplies the nix-darwin options source
  programs.helix.languages.language-server.nixd = {
    command = "nixd";
    config.nixd = {
      nixpkgs.expr = "import <nixpkgs> { }";
    };
  };

  # zsh is the login shell here. Home Manager writes ~/.zshenv and ~/.zshrc,
  # so the shared aliases, zoxide, fzf and starship hooks reach zsh too.
  programs.zsh.enable = true;
  programs.zsh.initContent = ''
    eval "$(devenv hook zsh)"
  '';
  # Rex puts its CLI on PATH, but nix-darwin's /etc/zshenv resets PATH;
  # REX_BIN_DIR survives, so restore it here (~/.zshenv runs after).
  programs.zsh.envExtra = ''
    [[ -n $REX_BIN_DIR ]] && path=("$REX_BIN_DIR" $path)
  '';
  # OrbStack (Profound Self Service) maintains this script: it adds
  # ~/.orbstack/bin (docker, kubectl, orb) and completions
  programs.zsh.profileExtra = ''
    source ~/.orbstack/shell/init.zsh 2>/dev/null || :
  '';

  home.shellAliases = {
    ".." = "cd ..";
    g = "git";
    j = "just";
    vim = "nvim";
  };

  # Earlier entries win. Devin (installed through Profound Self Service)
  # and ~/.local/bin came from ~/.zshrc; rustup's ~/.cargo/env added
  # ~/.cargo/bin from ~/.profile and ~/.zshenv.
  home.sessionPath = [
    "$HOME/.codeium/windsurf/bin"
    "$HOME/.local/bin"
    "$HOME/.cargo/bin"
  ];
}
