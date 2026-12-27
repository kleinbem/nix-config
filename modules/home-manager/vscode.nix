{
  pkgs,
  config,
  lib,
  ...
}:

let
  commonData = import ./code-common/settings.nix;

  # Use the nix-vscode-extensions overlay for consistent extension management.
  # The overlay is configured in modules/nixos/workstation.nix.
  vsx = pkgs.open-vsx;
  mkt = pkgs.vscode-marketplace;

  antigravitySettingsJson = pkgs.writeText "antigravity-settings.json" (
    builtins.toJSON (
      commonData.settings
      // {
        "extensions.autoUpdate" = false;
        "extensions.autoCheckUpdates" = false;
      }
    )
  );
  antigravityKeybindingsJson = pkgs.writeText "antigravity-keybindings.json" (
    builtins.toJSON commonData.keybindings
  );

in
{
  programs.vscode = {
    enable = true;
    package = pkgs.vscode-fhs;
    mutableExtensionsDir = true;
    profiles.default = {
      userSettings = commonData.settings // {
        "extensions.autoUpdate" = false;
        "extensions.autoCheckUpdates" = false;
      };
      inherit (commonData) keybindings;
      extensions =
        with pkgs.vscode-extensions;
        [
          # ⚠️ VS Code Exclusive (not supported by Cursor/Windsurf/Antigravity)
          ms-vscode-remote.remote-ssh
        ]
        # --- Common (shared with all editors via nix-vscode-extensions overlay) ---
        ++ [
          vsx.mkhl.direnv
          vsx.jnoortheen.nix-ide
          vsx.tamasfe.even-better-toml
          vsx.waderyan.gitblame
          vsx.visualjj.visualjj
          # vsx.ms-python.python # disabled: jedi-language-server-0.46.0 requires jedi<0.20, nixpkgs has 0.20.0
          vsx.usernamehw.errorlens
          vsx.gruntfuggly.todo-tree
          vsx.hashicorp.terraform
        ]
        # --- AI ---
        ++ [
          mkt.github.copilot
          mkt.rooveterinaryinc.roo-cline
          mkt.github.copilot-chat
          mkt.anthropic.claude-code # Re-enabled to test if upstream wireshark dependency issue is resolved
        ];
    };
  };

  # Antigravity keeps mutable files so GUI edits work. On every switch the Nix settings are
  # merged over settings.json (Nix keys win, GUI-only keys stay); keybindings are only seeded.
  home.activation.setupAntigravityConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    for user_dir in "${config.home.homeDirectory}/.antigravity-ide/User" "${config.home.homeDirectory}/.config/Antigravity IDE/User"; do
      run mkdir -p "$user_dir"
      settings="$user_dir/settings.json"
      keybindings="$user_dir/keybindings.json"

      # Older generations linked these into the store.
      [ -L "$settings" ] && run rm -f "$settings"
      [ -L "$keybindings" ] && run rm -f "$keybindings"

      if [ -s "$settings" ]; then
        merged=$(mktemp)
        if ${lib.getExe pkgs.jq} -se 'select(length == 2) | (.[0] | objects) * .[1]' "$settings" ${antigravitySettingsJson} > "$merged"; then
          run install -m 0644 "$merged" "$settings"
        else
          warnEcho "Antigravity: $settings is not plain JSON, left unchanged"
        fi
        rm -f "$merged"
      else
        run install -m 0644 ${antigravitySettingsJson} "$settings"
      fi

      [ -f "$keybindings" ] || run install -m 0644 ${antigravityKeybindingsJson} "$keybindings"
    done
  '';
}
