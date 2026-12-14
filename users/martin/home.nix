{
  inputs,
  osConfig,
  pkgs,
  lib,
  my,
  myInventory,
  ...
}:
let
  keys = import ../../modules/nixos/keys.nix;
  personasLib = import ../../lib/personas.nix { inherit lib; };
  claudeStatusLine = pkgs.writeShellApplication {
    name = "claude-statusline";
    runtimeInputs = [
      pkgs.jq
      pkgs.jujutsu
    ];
    text = builtins.readFile ./files/scripts/claude-statusline.sh;
  };
in
{
  imports = [
    ../../modules/home-manager/default.nix
    ../../modules/home-manager/gnome.nix
    inputs.nix-devshells.homeManagerModules.desktopLaunchers
  ];

  modules = {
    devshell-launchers = {
      enable = true;
      flakePath = "/home/martin/Develop/github.com/kleinbem/nix-devshells";
    };
    # Off: PWAs installed through Chrome replace these browser shortcuts.
    service-launchers.enable = false;
    mcp = {
      enable = true;
      # GIMP 3 + gimp3-mcp; start the plugin in GIMP via Tools > MCP > Start MCP Server
      gimp.enable = true;
      # Buzz developer MCP server for workspace AI coding agents
      buzz.enable = true;
      # Several Claude tabs build at once on this workstation; agents that use
      # run_task queue their builds and tests instead.
      agentTaskQueue.enable = true;
      # Home Assistant (hass-pi) via its in-process HA-MCP server; the
      # connect URL comes from the ha_mcp_url sops secret on this host.
      homeAssistant.enable = true;
      # Shared agent memory on mac-mini; only on hosts that give martin its key
      # (mac-mini's own copy is root's, for the server).
      hindsight = {
        enable = (osConfig.sops.secrets.hindsight_api_key.owner or null) == "martin";
        url = "http://${myInventory.network.nodes.hindsight.ip}:${toString myInventory.network.nodes.hindsight.port}";
      };
    };

    opencode.enable = true;
    herdr.enable = true;
    ai-agents = {
      enable = true;
      claude.settings = lib.importJSON ./files/claude-settings.json // {
        statusLine = {
          type = "command";
          command = lib.getExe claudeStatusLine;
          padding = 0;
        };
      };
      # goose (Block's agent) next to Claude Code, driving Claude Code through
      # its ACP adapter: same subscription, no API key, goose's extensions
      # reach Claude as MCP servers. "current" is goose's sentinel for the
      # agent's own model; without a model goose refuses to start a session.
      installAgents = [
        "goose"
        "gemini"
      ];
      goose = {
        extraPackages = [ pkgs.claude-agent-acp ];
        settings = {
          active_provider = "claude-acp";
          providers = {
            claude-acp = {
              enabled = true;
              configured = true;
              model = "current";
            };
            # The fleet mesh (my.services.cadre, hosts/nixos-nvme/ai.nix):
            # custom provider `cadre` comes from services.cadre below; `openai`
            # stays configured against the same local node at :9337.
            cadre = {
              enabled = true;
              configured = true;
              model = "Qwen3-Coder-30B-A3B-Instruct-Q4_K_M";
            };
            openai = {
              enabled = true;
              configured = true;
              model = "Qwen3-Coder-30B-A3B-Instruct-Q4_K_M";
            };
          };
          OPENAI_HOST = "http://127.0.0.1:9337";
        };
      };
    };
    gnome.enable = true;
    syncthing.enable = false; # Migrated to system container fleet
    android.enable = true; # User tools (apkeep, matepad CLI) for MatePad Pro
  };

  # User Details
  home = {
    inherit (my) username;
    homeDirectory = my.home;
    stateVersion = "25.11";
    sessionPath = [
      "${my.home}/.local/bin"
    ];
    sessionVariables = {
      DEFAULT_BROWSER = "${pkgs.google-chrome}/bin/google-chrome-stable";
      BROWSER = "${pkgs.google-chrome}/bin/google-chrome-stable";
      CHROME_BIN = "${pkgs.google-chrome}/bin/google-chrome-stable";
      CHROME_PATH = "${pkgs.google-chrome}/bin/google-chrome-stable";
      # mkForce: the neovim wrapper module also sets EDITOR (nvim); nano wins
      # so sops/git/etc. open a friendlier editor.
      EDITOR = lib.mkForce "nano";
      # Relay for the buzz CLI, buzz-acp and buzz-agent. Set here, not in
      # NixOS environment.variables, which new terminals only see after relogin.
      BUZZ_RELAY_URL = "wss://${myInventory.network.nodes.buzz.domain}";
    };

    packages = [
      (pkgs.writeShellScriptBin "chrome" ''
        exec ${pkgs.google-chrome}/bin/google-chrome-stable "$@"
      '')
      pkgs.dissent # Native GTK4 Discord client (text chat)
      pkgs.discordo # Lightweight terminal (TUI) Discord client
      pkgs.libpst # Outlook PST file utilities (readpst)
    ];

    # Personal System Control Center — `os <ns>::<recipe>`. The `os`
    # shell alias lives in nix-presets/terminal.nix (generic); these
    # source files are martin-specific (Obsidian paths, etc.) and so
    # belong in martin's user dir rather than a shared preset.
    file = {
      ".justfile" = {
        source = ./files/justfile;
        force = true;
      };
      ".just" = {
        source = ./files/.just;
        recursive = true;
      };

      # ~/.ssh/allowed_signers for git (nix-presets/vcs.nix). Principal `*`
      # so Martin's keys verify under any commit email; persona keys come
      # from keys.ssh.personas.
      ".ssh/allowed_signers" = {
        force = true;
        text = ''
          # Auto-generated by home-manager.
          # Source: nix-config/modules/nixos/keys.nix (ssh.fido2*)
          #         nix-config/personas.nix + nix-config/modules/nixos/keys.nix:ssh.personas
          # DO NOT EDIT — rebuild home-manager to regenerate.

          * ${keys.ssh.fido2}
          * ${keys.ssh.fido2-backup}
          * ${keys.ssh.fido2-notouch}

          ${personasLib.allowedSigners keys.ssh.personas}'';
      };

      # Obsidian Excalidraw Plugin
      "Documents/Notes/.obsidian/plugins/obsidian-excalidraw-plugin/main.js".source = pkgs.fetchurl {
        url = "https://github.com/zsviczian/obsidian-excalidraw-plugin/releases/download/2.30.1/main.js";
        sha256 = "0khlyrfxvi62vm49l5amvw2760j1z44wify5xp00g6pky6na83dz";
      };
      "Documents/Notes/.obsidian/plugins/obsidian-excalidraw-plugin/manifest.json".source =
        pkgs.fetchurl
          {
            url = "https://github.com/zsviczian/obsidian-excalidraw-plugin/releases/download/2.30.1/manifest.json";
            sha256 = "1knhfh89cyihvnrnwh0lxr8rgd75yx97nz7jhwd6565nil7fwig6";
          };
      "Documents/Notes/.obsidian/plugins/obsidian-excalidraw-plugin/styles.css".source = pkgs.fetchurl {
        url = "https://github.com/zsviczian/obsidian-excalidraw-plugin/releases/download/2.30.1/styles.css";
        sha256 = "15lnadwa1si23yyk5azy9q3ix4jjkggrzxs568f3pb5nwk67bim4";
      };
    };
  };

  xdg = {
    mimeApps.enable = true;

    # HM defaults match the standard dirs plus ~/Projects.
    userDirs = {
      enable = true;
      # New HM default; set explicitly to silence the eval warning.
      setSessionVariables = false;
    };

    # Linked from the package, so it can't go stale like the entry
    # netbird-ui wrote itself (pinned to a store path that got collected).
    autostart = lib.mkIf osConfig.services.netbird.ui.enable {
      enable = true;
      entries = [ "${osConfig.services.netbird.ui.package}/share/applications/netbird.desktop" ];
    };

    # Native messaging host for the Open in App extension
    # (kleinbem/chrome-open-in-app). force: replaces the copies its
    # install.sh wrote, which pointed at a hand-built ~/.local/bin binary.
    configFile =
      lib.genAttrs
        (map (browser: "${browser}/NativeMessagingHosts/com.kleinbem.open_in_app.json") [
          "google-chrome"
          "chromium"
        ])
        (_: {
          source = "${pkgs.chrome-open-in-app-host}/etc/chromium/native-messaging-hosts/com.kleinbem.open_in_app.json";
          force = true;
        });
  };

  programs = {
    home-manager.enable = true;

    gh-dash = {
      enable = true;
      settings = {
        prSections = [
          {
            title = "My PRs";
            filters = "is:open author:@me org:kleinbem";
          }
          {
            title = "Dependabot";
            filters = "is:open org:kleinbem author:app/dependabot";
          }
          {
            title = "Fleet PRs";
            filters = "is:open org:kleinbem -author:@me -author:app/dependabot";
          }
        ];
        issuesSections = [
          {
            title = "My Issues";
            filters = "is:open assignee:@me org:kleinbem";
          }
          {
            title = "Fleet Issues";
            filters = "is:open org:kleinbem -assignee:@me";
          }
        ];
        repoPaths."kleinbem/*" = "~/Develop/github.com/kleinbem/*";
        defaults = {
          view = "prs";
          refetchIntervalMinutes = 30;
          prsLimit = 30;
          issuesLimit = 30;
        };
      };
    };

    # Inject hardware-protected signing keys from centralized proxy
    git.settings.user.signingKey = "${my.home}/.ssh/id_ed25519_sk_rk_GitHubNoTouchV2.pub";
    # jj's ssh backend wants a public-key file path; the `key::<blob>` form
    # is git-specific and silently breaks signing in jj.
    jujutsu.settings.signing.key = "${my.home}/.ssh/id_ed25519_sk_rk_GitHubNoTouchV2.pub";

    # Global gitignore, applied across every repo on this machine.
    # .ignore/ is a scratch folder convention for untracked local files.
    git.ignores = [
      "**/.claude/settings.local.json"
      ".ignore/"
    ];

    # Multiplexing: one YubiKey touch opens a master connection that later
    # ops reuse. If stale sockets cause "Session open refused by peer", run:
    #   ssh -O exit git@github.com 2>/dev/null; rm -f ~/.ssh/cm-*
    ssh = {
      enable = true;
      settings = {
        "github.com" = {
          Hostname = "github.com";
          User = "git";
          ControlMaster = "auto";
          ControlPath = "~/.ssh/cm-%r@%h:%p";
          ControlPersist = "10m";
        };

        # Fleet hosts: log in as martin with the FIDO2 key. IdentityAgent none
        # because ssh-agent can't prompt for its PIN ("agent refused
        # operation"); ControlMaster keeps it to one PIN+touch per hour.
        "hass-pi" = {
          Hostname = "10.0.0.21";
          User = "martin";
          IdentityFile = "~/.ssh/id_ed25519_sk";
          IdentityAgent = "none";
          ControlMaster = "auto";
          ControlPath = "~/.ssh/cm-%r@%h:%p";
          ControlPersist = "1h";
        };
        # initrd LUKS-unlock stage: root on port 2222 (clevis/tang usually unlocks
        # automatically; this is the manual fallback).
        "hass-pi-initrd" = {
          Hostname = "10.0.0.21";
          Port = 2222;
          User = "root";
          IdentityFile = "~/.ssh/id_ed25519_sk";
          IdentityAgent = "none";
        };
        "core-pi" = {
          Hostname = "10.0.0.22";
          User = "martin";
          IdentityFile = "~/.ssh/id_ed25519_sk";
          IdentityAgent = "none";
          ControlMaster = "auto";
          ControlPath = "~/.ssh/cm-%r@%h:%p";
          ControlPersist = "1h";
        };
        # initrd LUKS-unlock stage for core-pi
        "core-pi-initrd" = {
          Hostname = "10.0.0.22";
          Port = 2222;
          User = "root";
          IdentityFile = "~/.ssh/id_ed25519_sk";
          IdentityAgent = "none";
        };
        "mac-mini 10.0.0.16" = {
          Hostname = "10.0.0.16";
          User = "martin";
          IdentityFile = "~/.ssh/id_ed25519_sk";
          IdentityAgent = "none";
          ControlMaster = "auto";
          ControlPath = "~/.ssh/cm-%r@%h:%p";
          ControlPersist = "1h";
        };
        # Match the IP too, so `ssh 10.0.0.15` gets the same settings.
        "orin-nano 10.0.0.15" = {
          Hostname = "10.0.0.15";
          User = "martin";
          IdentityFile = "~/.ssh/id_ed25519_sk";
          IdentityAgent = "none";
          ControlMaster = "auto";
          ControlPath = "~/.ssh/cm-%r@%h:%p";
          ControlPersist = "1h";
        };
        # initrd LUKS-unlock stage for orin-nano (manual fallback; Tang auto-unlocks)
        "orin-nano-initrd" = {
          Hostname = "10.0.0.15";
          Port = 2222;
          User = "root";
          IdentityFile = "~/.ssh/id_ed25519_sk";
          IdentityAgent = "none";
        };
        # IP too: colmena's targetHost is the raw IP, not the alias.
        "nasbook 10.0.0.30" = {
          Hostname = "10.0.0.30";
          User = "martin";
          IdentityFile = "~/.ssh/id_ed25519_sk";
          IdentityAgent = "none";
          ControlMaster = "auto";
          ControlPath = "~/.ssh/cm-%r@%h:%p";
          ControlPersist = "1h";
        };
        # No-touch alias for automated tooling, so plain "nasbook" still needs
        # a touch. The key is still hardware-backed (keys.ssh.fido2-notouch).
        "nasbook-auto" = {
          Hostname = "10.0.0.30";
          User = "martin";
          IdentityFile = "~/.ssh/id_ed25519_sk_rk_GitHubNoTouchV2";
          IdentityAgent = "none";
          ControlMaster = "auto";
          ControlPath = "~/.ssh/cm-%r@%h:%p";
          ControlPersist = "1h";
        };
        # nasbook has no FIDO2 unlock (see hosts/nasbook/disko.nix) — its
        # initrd SSH fallback is unlock over the recovery passphrase only.
        "nasbook-initrd" = {
          Hostname = "10.0.0.30";
          Port = 2222;
          User = "root";
          IdentityFile = "~/.ssh/id_ed25519_sk";
          IdentityAgent = "none";
        };
      };
    };
  };

  # Desktop Launchers
  xdg.desktopEntries = {
    "launch-nested-dhirujaan" = {
      name = "Nested Session (Dhirujaan)";
      genericName = "Lightweight Wayland Session";
      exec = "sudo /home/martin/Develop/github.com/kleinbem/nix-config/scripts/launch-nested.sh";
      icon = "system-users";
      terminal = true;
      categories = [ "System" ];
    };
  };

  # Private AI teammates on local inference (Goose, Berd, Buzz)
  services.cadre = {
    enable = true;
    desktop.enable = true;
    backend = "mesh";
    # The host's GPU build where the system runs cadre too, so the host builds
    # mesh-llm once (the default is a second, CPU-only build).
    package = lib.mkIf (osConfig.my.services.cadre.enable or false) osConfig.my.services.cadre.package;
    models = [ "Qwen3-Coder-30B-A3B-Instruct-Q4_K_M" ];
    autoStart = false;
  };

  # Silencing evaluation warnings from newer Home Manager
  # (Using null adopts the new default behavior)
  gtk.gtk4.theme = null;
}
