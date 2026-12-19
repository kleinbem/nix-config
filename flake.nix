{
  description = "AI-Augmented NixOS with GNOME, Omarchy, and Nixpak";

  inputs = {
    # --- Core ---
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    nixpkgs-stable.url = "github:NixOS/nixpkgs/nixos-26.05";
    # Packages the fleet holds back from nixos-unstable while they're broken
    # there (modules/nixos/base.nix applies the overlay).
    nix-detour-fleet = {
      url = "github:kleinbem/nix-detour-fleet";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        nixpkgs-stable.follows = "nixpkgs-stable";
        nix-packages.follows = "nix-packages";
      };
    };
    nixpkgs-master.url = "github:NixOS/nixpkgs/master";

    flake-parts.url = "github:hercules-ci/flake-parts";

    # Tracks main, not nixpkgs' packaged v0.4.0 (tagged 2023-05-15, ~3 years
    # stale — see nix-community/colmena#162). Not follows-ing nixpkgs: colmena
    # pins its own compatible version for its build.
    colmena.url = "github:nix-community/colmena";

    # Pull-based host deploy agent (modules/nixos/comin.nix). Go program,
    # builds fine against our nixpkgs, so follow it to avoid a second tree.
    comin = {
      url = "github:nlewo/comin";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.treefmt-nix.follows = "treefmt-nix";
    };

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    devenv = {
      url = "github:cachix/devenv";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.ghostty.follows = "ghostty";
    };

    ghostty = {
      url = "github:mitchellh/ghostty";
    };

    impermanence.url = "github:nix-community/impermanence";

    # Secret Management
    sops-nix.url = "github:Mic92/sops-nix";
    sops-nix.inputs.nixpkgs.follows = "nixpkgs";

    # Private Secrets (GitHub Repo)
    kleinbem-secrets = {
      url = "github:kleinbem/kleinbem-secrets";
      flake = false;
    };

    # Agent skills (Claude Code plugin marketplace), linked into every agent's
    # skills dir by modules/home-manager/ai-agents.nix.
    kleinbem-skills = {
      url = "github:kleinbem/skills";
      flake = false;
    };
    # Upstream Home Assistant agent skills (automations, helpers, templates,
    # dashboards, backups best practices) from the ha-mcp authors; fanned out
    # next to the kleinbem ones. Kept current by the lock bot.
    home-assistant-skills = {
      url = "github:homeassistant-ai/skills";
      flake = false;
    };
    # Matt Pocock's engineering skills (aihero.dev), fanned out unmodified
    # next to the others. Follows main; kept current by the lock bot.
    mattpocock-skills = {
      url = "github:mattpocock/skills";
      flake = false;
    };

    # Modules & Configurations (Pulled from local submodules for speed)
    nix-hardware = {
      url = "github:kleinbem/nix-hardware";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        jetpack-nixos.follows = "jetpack-nixos";
        nix-devshells.follows = "nix-devshells";
      };
    };
    nix-devshells = {
      url = "github:kleinbem/nix-devshells";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-presets = {
      url = "github:kleinbem/nix-presets";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        nix-devshells.follows = "nix-devshells";
        nix-packages.follows = "nix-packages";
        nix-gantry.follows = "nix-gantry";
        nix-detour-fleet.follows = "nix-detour-fleet";
      };
    };
    nix-gantry = {
      url = "github:kleinbem-dev/nix-gantry";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-surveyor = {
      url = "github:kleinbem-dev/nix-surveyor";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-packages = {
      url = "github:kleinbem/nix-packages";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        nix-devshells.follows = "nix-devshells";
      };
    };
    revue = {
      url = "github:kleinbem-dev/revue";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    attic-ui = {
      url = "github:kleinbem-dev/attic-ui";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    cadre = {
      url = "github:kleinbem-dev/cadre";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        nix-packages.follows = "nix-packages";
        home-manager.follows = "home-manager";
        treefmt-nix.follows = "treefmt-nix";
        flake-parts.follows = "flake-parts";
      };
    };

    # Hermes Agent (Nous Research) CLI — for interactive use inside Herdr
    # panes on nixos-nvme (see nix-presets/herdr.nix). Follows nix-presets'
    # pin so this workstation CLI and the mac-mini `services.hermes-agent`
    # gateway container (my.containers.hermes) stay on the same version.
    hermes.follows = "nix-presets/hermes";
    nix-templates = {
      url = "github:kleinbem/nix-templates";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        nix-devshells.follows = "nix-devshells";
      };
    };

    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    git-hooks = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Nix User Repository
    nur = {
      url = "github:nix-community/NUR";
    };

    lanzaboote = {
      url = "github:nix-community/lanzaboote";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixvim = {
      url = "github:nix-community/nixvim";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-vscode-extensions = {
      url = "github:nix-community/nix-vscode-extensions";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Prebuilt weekly nix-index database (command-not-found + nix-locate)
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    jetpack-nixos = {
      url = "github:anduril/jetpack-nixos";
      # intentionally NOT following nixpkgs — anduril's cache is built with jetpack's pinned nixpkgs
    };

    # cosmic flake removed — using nixpkgs COSMIC instead (more reliable, pre-built by Hydra)

    # Multi-host Deployment
    # colmena flake removed — using nixpkgs instead

    nix-topology = {
      url = "github:oddlama/nix-topology";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-mineral = {
      url = "github:cynicsketch/nix-mineral";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-flatpak.url = "github:gmodena/nix-flatpak";

    nix-on-droid = {
      url = "github:nix-community/nix-on-droid/release-24.05";
      # NOTE: Do NOT follow nixpkgs here. nix-on-droid needs its own pinned
      # nixpkgs with an older glibc to avoid the TCGETS2 proot-termux bug.
      # See: https://github.com/nix-community/nix-on-droid/issues/495
      inputs.home-manager.follows = "home-manager";
    };

    # Tracking upstream nixpkgs packaging in NixOS/nixpkgs#537215.
    claude-for-linux = {
      url = "github:heytcass/claude-desktop-linux-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-app-center = {
      url = "github:SPTApyo/Nix-App-Center";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Omarchy desktop vendored and rewired for NixOS
    nix-omarchy = {
      url = "github:kleinbem/nix-omarchy";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        home-manager.follows = "home-manager";
      };
    };

    # Strata: keyboard-first GPU-accelerated Linux file manager (not in nixpkgs)
    strata = {
      url = "github:lgse/strata";
      inputs.nixpkgs.follows = "nixpkgs";
    };

  };

  outputs =
    inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [
        ./modules/flake/images.nix
        inputs.nix-topology.flakeModule
        ./modules/flake/checks.nix
        ./modules/flake/policy-checks.nix
        ./modules/flake/hosts.nix
        ./modules/flake/colmena.nix
        ./modules/flake/nix-on-droid.nix
        ./modules/flake/iac-data.nix
        ./modules/flake/detour-watch.nix
        ./modules/flake/agent-tools.nix
      ];
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];

      # The apps kept in Nix App Center. It only counts itself attached when
      # flake.nix names its two files, so they are listed here.
      flake.nixosModules.nix-app-center-kept.imports = [
        ./nix-app-center-home.nix
        ./nix-app-center-system.nix
      ];
    };
}
