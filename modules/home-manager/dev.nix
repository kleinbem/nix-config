{ pkgs, ... }:

{
  home = {
    packages = with pkgs; [
      # -- Stable Dev Tools --
      gh # GitHub CLI
      nil # Nix LSP
      nixfmt # Nix Formatter
      pre-commit

      # -- LazyVim Prerequisites --
      ripgrep
      fd
      gcc # For Treesitter
      gnumake
      nodejs_22 # For LSPs/Copilot
      unzip
      tree-sitter
      xclip # System clipboard support
      wl-clipboard

      # -- Daily-driver AI CLI (needed in every repo, devshell or not) --
      claude-code
    ];
  };
}
