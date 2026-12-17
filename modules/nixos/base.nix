{
  inputs,
  config,
  lib,
  myInventory,
  secretFile,
  ...
}:
# Foundational modules every deployed NixOS host pulls in, through every
# entry-point bundle (see docs/MODULE-ORGANIZATION.md). Add fleet-wide
# concerns here once. Not imported by phone (nix-on-droid), container-factory
# (never boots) or orin-nano-bootstrap (installer image).
{
  imports = [
    # my.* schema (declares every option the rest of the fleet sets).
    ./options.nix

    # Sops-encrypted secrets infrastructure (host needs it to read its own
    # secrets; the actual secret definitions live per-host or in services).
    inputs.sops-nix.nixosModules.sops

    # Home-manager NixOS module — hosts with user-environment configs (orin,
    # nixos-nvme, nasbook) opt in by setting `home-manager.users.<name>`.
    # Hosts without users (routers) leave it unconfigured; the module is
    # cheap when unused.
    inputs.home-manager.nixosModules.home-manager

    # System-wide foundation (Nix settings, locale, kernel-tuning baselines,
    # CLI tool floor, fleet trust chain — see core.nix). Self-guards the
    # optional sops token, so it's safe to import everywhere.
    ./core.nix

    # Pull-based fleet auto-upgrade option (my.deploy.autoUpgrade).
    # Option only — default disabled. Hosts opt in per-host.
    ./auto-upgrade.nix
    # Its successor: comin polls the production branch (my.deploy.comin).
    # Option only — hosts opt in, mutually exclusive with autoUpgrade.
    ./comin.nix

    # Core services / system-wide concerns
    ./networking.nix
    ./network-routing.nix # inter-host routes generated from inventory
    ./attic-pull.nix # authenticated + NetBird-routed reads of the private Attic cache (gated on attic_pull_token)
    ./nix-gantry.nix # my.* view of a nix-gantry container host
    ./pki.nix
    ./virtualisation.nix
    ./zero-trust.nix
    ./forward-auth-guard.nix # auth = true inventory nodes reachable only via Caddy (nftables hosts)
    ./services/timesync.nix
    ./services/cadre.nix # my.services.cadre — Cadre local-inference node in the fleet mesh; per-host opt-in
    inputs.nix-detour-fleet.inputs.nix-detour.nixosModules.web # services.nix-detour-web — nix-detour's own dashboard module; per-host opt-in
    ./services/github-notify.nix # my.services.githubNotify — GitHub notifications to ntfy; per-host opt-in
    ./machine-id.nix # my.machineId — stable machine-id on the tmpfs root (kernel cmdline pin)
    ./backup.nix # my.backup — fleet destinations/keys for nix-presets' backup-engine (off until a host enables it)
    ./heartbeat.nix # my.heartbeat — external dead-man's switch (healthchecks.io); per-host opt-in
    ./claude-code.nix # my.claudeCode — Claude Code managed settings (permission + auto-mode policy); per-host opt-in
    ./host-secrets.nix # my.hostSecrets — host-local plaintext keys (initrd SSH, LUKS key files), never in the store
  ];

  # Fleet-wide sops defaults; mkDefault so a host can override.
  sops = {
    defaultSopsFile = lib.mkDefault (secretFile "nix/shared.yaml");
    defaultSopsFormat = lib.mkDefault "yaml";
    # CI builds with a dummy secrets tree, so the build-time key check would
    # abort. Activation still decrypts the real files.
    validateSopsFiles = lib.mkDefault false;
  };

  # Custom-packages overlay — used by every host. Workstation-only overlays
  # (NUR, vscode-extensions, nix-topology, nixpkgs-master) stay in
  # workstation.nix; the `stable` overlay below stays universal so any host
  # can do `pkgs.stable.X` from headless and workstation modules alike.
  nixpkgs.overlays = [
    inputs.nix-packages.overlays.default
    # Packages held back from nixos-unstable while broken there; ours too.
    (inputs.nix-detour-fleet.lib.mkOverlay {
      extraOverlays = [ inputs.nix-packages.overlays.default ];
    })
    (_final: prev: {
      stable = import inputs.nixpkgs-stable {
        inherit (prev.stdenv.hostPlatform) system;
        config.allowUnfree = true;
      };
      # No package fixes here: a nixos-unstable regression goes to
      # kleinbem/nix-detour-fleet (a hold, or a fix with a patch or override),
      # where it ends by itself once nixpkgs builds again.
    })
  ];

  # Global home-manager settings (no-op on hosts that don't define users).
  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    extraSpecialArgs = {
      inherit inputs myInventory secretFile;
      inherit (config) my;
    };
    backupFileExtension = "backup";
  };
}
