{
  lib,
  inputs,
  myInventory,
  deployedContainers ? null,
  ...
}:
# Build/cache factory for all standalone containers (ADR 002). It never boots:
# CI builds `config.containers.<name>.path` from here, pushes to Attic and
# publishes the manifest devices pull from.
# `deployedContainers` (from modules/flake/hosts.nix) limits the build to what
# some host deploys; null enables the whole catalogue.
# Data dirs and secret paths don't reach the inner closure, so dummies do.
let
  # Dummy address, only for containers that run on nixos-nvme (.46). The baked
  # default gateway is .1 of the container's /24, so anything deployed to
  # another subnet must use its real inventory.nix address.
  ip = n: "10.85.46.${toString n}/24";
  dataDir = name: "/var/lib/factory/${name}";

  # Full catalogue: every nspawn container preset and the host-level attrs its
  # closure eval needs. Keyed by `my.containers.<name>` option name (a single
  # option may emit extra containers, e.g. langfuse → langfuse + langfuse-db;
  # deployment checks match on the option name, which hosts also enable).
  catalogue = {
    n8n = {
      ip = ip 20;
      hostDataDir = dataDir "n8n";
    };
    attic = {
      ip = "${myInventory.network.nodes.attic.ip}/24"; # core-pi
      hostDataDir = dataDir "attic";
      secretsFile = "/run/secrets/factory-dummy";
      autoReap.enable = true;
      # Baked into the closure (the container applies it to the cache on
      # start); kept in sync with hosts/core-pi/default.nix.
      inherit (import ../../modules/nixos/keys.nix) upstreamCacheKeyNames;
    };
    code-server = {
      ip = ip 22;
      hostDataDir = dataDir "code-server";
      # Same sources as forward-auth-guard.nix: core-pi (Caddy's masqueraded
      # cross-host traffic), Caddy itself, nixos-nvme's bridge.
      allowedSources = [
        myInventory.hosts.core-pi.ip
        myInventory.network.nodes.caddy.ip
        myInventory.hosts.nixos-nvme.ip
      ];
    };
    open-webui = {
      ip = "${myInventory.network.nodes.open-webui.ip}/24"; # mac-mini
      hostDataDir = dataDir "open-webui";
      secretsFile = "/run/secrets/factory-dummy";
      openaiUrl = "http://${myInventory.hosts.orin-nano.ip}:9337/v1";
      oidc.enable = true;
    };
    qdrant = {
      ip = "${myInventory.network.nodes.qdrant.ip}/24"; # nasbook
      hostDataDir = dataDir "qdrant";
    };
    playground = {
      ip = ip 25;
      hostDataDir = dataDir "playground";
    };
    langfuse = {
      # Real address, not a dummy: langfuse-db's pg_hba admits only the
      # app container's IP, so it's baked into that closure.
      ip = "${myInventory.network.nodes.langfuse.ip}/24"; # nixos-nvme
      hostDataDir = dataDir "langfuse";
      # Non-null so the cached closure includes the password-setup branch
      # (same dummy-path convention as ente/authentik below).
      dbPasswordFile = "/run/secrets/factory-dummy";
    };
    litellm = {
      ip = ip 29;
      hostDataDir = dataDir "litellm";
    };
    loki = {
      ip = "${myInventory.network.nodes.loki.ip}/24"; # nasbook
      hostDataDir = dataDir "loki";
    };
    crowdsec = {
      ip = "${myInventory.network.nodes.crowdsec.ip}/24"; # core-pi
      hostDataDir = dataDir "crowdsec";
    };
    ollama = {
      ip = ip 32;
      hostDataDir = dataDir "ollama";
    };
    openclaw = {
      ip = "${myInventory.network.nodes.openclaw.ip}/24"; # hass-pi
      hostDataDir = dataDir "openclaw";
      egress.restrictLan = false; # host-side table, see hermes
    };
    cloudflared = {
      ip = "${myInventory.network.nodes.cloudflared.ip}/24"; # core-pi
      tunnel = "core-pi";
      credentialsFile = "/run/secrets/factory-dummy";
      noTLSVerify = true;
      egress.restrictLan = false; # host-side tables, see hermes
      # The routes are baked into the closure, so core-pi uses the same source.
      inherit
        (import ../../lib/cloudflare-ingress.nix {
          inherit lib myInventory;
          inherit (catalogue.caddy) staticSites;
        })
        ingress
        ;
    };
    wyoming = {
      ip = "${myInventory.network.nodes.wyoming.ip}/24"; # hass-pi
      hostDataDir = dataDir "wyoming";
      # Baked into the container's firewall, so it must match hass-pi.
      allowedClients = [ myInventory.network.nodes.home-assistant.ip ];
    };
    node-red = {
      ip = "${myInventory.network.nodes.node-red.ip}/24"; # hass-pi
      hostDataDir = dataDir "node-red";
      # Baked into the container's settings, so it must match hass-pi.
      adminUser = "martin";
      adminPasswordHashFile = "/run/secrets/factory-dummy";
    };
    photo-frame = {
      ip = "${myInventory.network.nodes.photo-frame.ip}/24"; # hass-pi
      photoDir = dataDir "photos";
      # Baked into the container's firewall, so it must match hass-pi: the
      # infra and trusted VLANs, the only ones that reach hass-pi (openwrt-config
      # group_vars/all.yml `vlans`). hass-pi DNATs the panels' port without masquerade.
      allowedClients = [
        "10.0.0.0/24"
        "10.0.10.0/24"
      ];
    };
    music-assistant = {
      ip = "${myInventory.network.nodes.music-assistant.ip}/24"; # hass-pi
      hostDataDir = dataDir "music-assistant";
    };
    monitoring = {
      ip = "${myInventory.network.nodes.monitoring.ip}/24"; # mac-mini
      hostDataDir = dataDir "monitoring";
      # Must match mac-mini: nodeTargets is baked into VictoriaMetrics's scrape config.
      nodeTargets = [
        myInventory.hosts.nixos-nvme.ip
        myInventory.hosts.core-gateway.ip
        myInventory.hosts.ap-upstairs.ip
        myInventory.hosts.core-pi.ip
        myInventory.hosts.hass-pi.ip
        "10.85.50.1" # mac-mini itself
      ];
      # Non-null so the cached closure includes EnvironmentFile=/run/secrets/grafana.env.
      grafanaEnvFile = "/run/secrets/factory-dummy";
      # Non-null so the cached closure includes the auth.generic_oauth block.
      grafanaOidc = {
        enable = true;
        clientSecretFile = "/run/secrets/factory-dummy";
      };
    };
    agent-zero = {
      ip = "${myInventory.network.nodes.agent-zero.ip}/24"; # mac-mini
      hostDataDir = dataDir "agent-zero";
    };
    anythingllm = {
      ip = "${myInventory.network.nodes.anythingllm.ip}/24"; # mac-mini
      hostDataDir = dataDir "anythingllm";
    };
    buzz = {
      ip = "${myInventory.network.nodes.buzz.ip}/24"; # nixos-nvme
      hostDataDir = dataDir "buzz";
      secretsFile = "/run/secrets/factory-dummy";
      typesenseApiKeyFile = "/run/secrets/factory-dummy";
      relayUrl = "wss://buzz.example.invalid";
    };
    hindsight = {
      ip = "${myInventory.network.nodes.hindsight.ip}/24"; # mac-mini
      hostDataDir = dataDir "hindsight";
      secretsFile = "/run/secrets/factory-dummy";
      llm = {
        baseUrl = "http://${myInventory.hosts.orin-nano.ip}:9337/v1";
        # The id mesh-llm serves for orin-nano's "Qwen3-4B-Q4_K_M"; the short name 404s.
        model = "unsloth/Qwen3-4B-GGUF@main:Q4_K_M";
        # mesh-llm takes no key.
        keyless = true;
      };
    };
    # persona-runtime (an attrsOf preset) isn't here: it stays embedded on mac-mini.
    hermes = {
      ip = "${myInventory.network.nodes.hermes.ip}/24"; # mac-mini
      hostDataDir = dataDir "hermes";
      ollamaUrl = "https://litellm.internal/v1";
      secretsFile = "/run/secrets/factory-dummy";
      discord.enable = true;
      # A host-side nftables table, not part of the closure; the factory
      # has no nftables and never boots (nix-presets asserts it).
      egress.restrictLan = false;
    };
    caddy = {
      ip = "${myInventory.network.nodes.caddy.ip}/24"; # core-pi
      hostIP = myInventory.network.nodes.caddy.ip;
      proxyTargets = lib.filterAttrs (
        _: v: v ? externalPort && (v.enabled or true)
      ) myInventory.network.nodes;
      authUpstream = "${myInventory.network.nodes.authentik.ip}:${toString myInventory.network.nodes.authentik.port}";
      globalMaintenance = myInventory.network.globalMaintenance;
      # Must match core-pi's staticSites: the vhosts are built here, core-pi
      # only bind-mounts the content.
      staticSites."mta-sts.kleinbem.dev" = {
        hostPath = "/var/www/mta-sts.kleinbem.dev";
      };
    };
    cups.ip = "${myInventory.network.nodes.cups.ip}/24"; # core-pi
    # Settings shared with orin-nano, which runs this closure.
    frigate = import ../orin-nano/frigate-settings.nix // {
      ip = "${myInventory.network.nodes.frigate.ip}/24";
    };
    home-assistant.ip = "${myInventory.network.nodes.home-assistant.ip}/24"; # hass-pi
    paperless.ip = "${myInventory.network.nodes.paperless.ip}/24"; # nasbook
    stalwart = {
      ip = "${myInventory.network.nodes.stalwart.ip}/24"; # nasbook
      hostDataDir = dataDir "stalwart";
      # Non-null so the closure includes the fallback-admin and ACME DNS-01 blocks.
      adminPasswordFile = "/run/secrets/factory-dummy";
      acmeCloudflareTokenFile = "/run/secrets/factory-dummy";
      accounts = import ../../lib/stalwart-accounts.nix {
        secretPath = _: _: "/run/secrets/factory-dummy";
      };
    };
    roundcube = {
      ip = "${myInventory.network.nodes.roundcube.ip}/24"; # nasbook
      hostDataDir = dataDir "roundcube";
      inherit (myInventory.network.nodes.roundcube) domain;
      mailHost = "mail.kleinbem.dev";
      mailHostIp = myInventory.network.nodes.stalwart.ip;
      mailDomain = "kleinbem.dev";
      verifyMailCert = true;
    };
    forgejo = {
      ip = "${myInventory.network.nodes.forgejo.ip}/24"; # nasbook, real address like stalwart
      hostDataDir = dataDir "forgejo";
      # Must match nasbook: the admin and OIDC settings change the
      # bootstrap unit, so they change the closure. Paths are bind mounts
      # supplied by the deploying host.
      admin.passwordFile = "/run/secrets/factory-dummy";
      oidc = {
        enable = true;
        clientSecretFile = "/run/secrets/factory-dummy";
      };
    };
    # github-runner: opt-in debug runner, built embedded on nixos-nvme
    # (excludeFromUpdater) so it's not a factory target.
    llama-cpp = {
      ip = ip 43;
      modelPath = "/var/lib/factory/llama/model.gguf"; # host-level; not in closure
    };
    dashboard = {
      ip = "${myInventory.network.nodes.dashboard.ip}/24"; # core-pi
      hostBridgeIp = "10.85.48.1";
      # Non-null so the cached closure serves the mounts; core-pi supplies them.
      configFile = "/run/secrets/factory-dummy";
      feedDir = "/run/secrets/factory-dummy";
      gatusUrl = "http://${myInventory.network.nodes.gatus.ip}:${toString myInventory.network.nodes.gatus.port}";
    };
    ente = {
      ip = "${myInventory.network.nodes.ente.ip}/24"; # core-pi
      # Real hostname, not a dummy: it's baked into museum's WebAuthn config.
      inherit (myInventory.network.nodes.ente) domain;
      hostDataDir = dataDir "ente";
      # Non-null so the env-setup script keeps every `cat` branch; a null
      # bakes that branch out of the cached closure.
      jwtSecretFile = "/run/secrets/factory-dummy";
      keyEncryptionFile = "/run/secrets/factory-dummy";
      keyHashFile = "/run/secrets/factory-dummy";
      # Must match core-pi's ente: the closure is built here.
      garage = {
        enable = true;
        rpcSecretFile = "/run/secrets/factory-dummy";
      };
      s3 = {
        backend = "garage";
        accessKeyIdFile = "/run/secrets/factory-dummy";
        secretAccessKeyFile = "/run/secrets/factory-dummy";
      };
      minio.enable = false;
    };
    vaultwarden = {
      ip = "${myInventory.network.nodes.vaultwarden.ip}/24"; # core-pi
      hostDataDir = dataDir "vaultwarden";
      # Non-null so the cached closure includes the env-setup + admin branch.
      # Real bind mount is supplied by the deploying host (sops path).
      adminTokenFile = "/run/secrets/factory-dummy";
    };
    gatus = {
      ip = "${myInventory.network.nodes.gatus.ip}/24"; # core-pi
      # Non-null so the cached closure includes the config-setup branch.
      endpointsFile = "/run/secrets/factory-dummy";
      alerting.ntfy = {
        url = "https://${myInventory.network.nodes.ntfy.domain}";
        topicFile = "/run/secrets/factory-dummy";
      };
      alerting.fallback.topicFile = "/run/secrets/factory-dummy";
    };
    authentik = {
      ip = "${myInventory.network.nodes.authentik.ip}/24"; # core-pi
      hostDataDir = dataDir "authentik";
      # All non-null so the cached closure's env-setup writes every line
      # (each reads a fixed in-container path — see authentik.nix — bind-
      # mounted onto those paths by the deploying host, core-pi).
      secretKeyFile = "/run/secrets/factory-dummy";
      postgresPasswordFile = "/run/secrets/factory-dummy";
      bootstrapAdminPasswordFile = "/run/secrets/factory-dummy";
      bootstrapApiTokenFile = "/run/secrets/factory-dummy";
    };
    ntfy.ip = "${myInventory.network.nodes.ntfy.ip}/24"; # core-pi
    agent-team.ip = "${myInventory.network.nodes.agent-team.ip}/24"; # nasbook
    netdata = { };
    syncthing = {
      ip = "${myInventory.network.nodes.syncthing.ip}/24"; # nasbook (arm.nix overrides for orin-nano)
      # Non-null so the closure keeps the authenticated network GUI and LoadCredential unit.
      guiPasswordFile = "/run/secrets/factory-dummy";
    };
    backup.ip = "10.85.46.128/24"; # nixos-nvme (only host running the backup container)
    dev-db = {
      ip = "${myInventory.network.nodes.dev-db.ip}/24"; # nixos-nvme
      hostDataDir = dataDir "dev-db";
      # nixos-nvme's devshells (cbr0 address).
      allowedClients = [ "${myInventory.hosts.nixos-nvme.ip}/32" ];
    };
    caido = {
      ip = "${myInventory.network.nodes.caido.ip}/24"; # nixos-nvme
      hostDataDir = dataDir "caido";
    };
    # Settings shared with nixos-nvme, which runs this closure.
    revue = import ../nixos-nvme/revue-settings.nix { inherit myInventory; } // {
      ip = ip 52;
      hostDataDir = dataDir "revue";
      secretsFile = "/run/secrets/factory-dummy";
      skillsDir = dataDir "revue-skills";
    };
    qbittorrent = {
      ip = "${myInventory.network.nodes.qbittorrent.ip}/24"; # nasbook
      hostDataDir = dataDir "qbittorrent";
      downloadsDir = "/var/lib/factory/downloads";
    };
    miniflux = {
      ip = "${myInventory.network.nodes.miniflux.ip}/24"; # nasbook
      hostDataDir = dataDir "miniflux";
      oidc = {
        enable = true;
        clientSecretFile = "/run/secrets/factory-dummy";
      };
    };
    coderabbit-steward = {
      ip = "${myInventory.network.nodes.coderabbit-steward.ip}/24"; # nasbook
      hostDataDir = dataDir "coderabbit-steward";
      mode = "full";
      trustAuthentikHeader = true;
      secretsFile = "/run/secrets/factory-dummy";
      privateKeyFile = "/run/secrets/factory-dummy";
    };
    # Hybrid containers (comfyui, langflow) run Podman inside nspawn containers
    # with runtime image pulling and produce no static factory closure to cache.
  };

  realContainerNames = import ./real-names.nix;
  wanted =
    name:
    deployedContainers == null
    || builtins.elem name deployedContainers
    || lib.any (n: builtins.elem n deployedContainers) (realContainerNames.${name} or [ ]);
  cargoLibsOverlay = _final: prev: {
    # Using rust-jemalloc-sys segfaults on x86_64 (see stalwart_0_16/package.nix),
    # and cargoUseSystemLibs sets JEMALLOC_OVERRIDE to a non-existent sentinel.
    # Unset it after cargoUseSystemLibs so jemalloc-sys builds its static lib
    # (no-link: nixpkgs cargoUseSystemLibs regression, not yet filed upstream).
    stalwart_0_15 =
      if lib.hasInfix "unset JEMALLOC_OVERRIDE" (prev.stalwart_0_15.postConfigure or "") then
        prev.stalwart_0_15
      else
        prev.stalwart_0_15.overrideAttrs (old: {
          postConfigure = (old.postConfigure or "") + ''
            unset JEMALLOC_OVERRIDE
          '';
        });

    # nixpkgs cargoUseSystemLibs sets ZSTD_SYS_USE_PKG_CONFIG=1; qdrant has
    # pkg-config but is missing zstd in buildInputs
    # (no-link: nixpkgs cargoUseSystemLibs regression, not yet filed upstream).
    qdrant =
      if lib.elem prev.zstd (prev.qdrant.buildInputs or [ ]) then
        prev.qdrant
      else
        prev.qdrant.overrideAttrs (old: {
          buildInputs = (old.buildInputs or [ ]) ++ [ prev.zstd ];
        });
  };
in
{
  imports = [
    ../../modules/nixos/options.nix

    # --- Every container module exposed by nix-presets ---
    inputs.nix-presets.nixosModules.n8n
    inputs.nix-presets.nixosModules.attic
    inputs.nix-presets.nixosModules.code-server
    inputs.nix-presets.nixosModules.open-webui
    inputs.nix-presets.nixosModules.qdrant
    inputs.nix-presets.nixosModules.ntfy
    inputs.nix-presets.nixosModules.stalwart
    inputs.nix-presets.nixosModules.roundcube
    inputs.nix-presets.nixosModules.forgejo
    inputs.nix-presets.nixosModules.playground
    inputs.nix-presets.nixosModules.caddy
    inputs.nix-presets.nixosModules.comfyui
    inputs.nix-presets.nixosModules.langfuse
    inputs.nix-presets.nixosModules.langflow
    inputs.nix-presets.nixosModules.monitoring
    inputs.nix-presets.nixosModules.litellm
    inputs.nix-presets.nixosModules.loki
    inputs.nix-presets.nixosModules.crowdsec
    inputs.nix-presets.nixosModules.netdata
    inputs.nix-presets.nixosModules.openclaw
    inputs.nix-presets.nixosModules.buzz
    inputs.nix-presets.nixosModules.hermes
    inputs.nix-presets.nixosModules.agent-zero
    inputs.nix-presets.nixosModules.agent-team
    inputs.nix-presets.nixosModules.cups
    inputs.nix-presets.nixosModules.ollama
    inputs.nix-presets.nixosModules.syncthing
    inputs.nix-presets.nixosModules.backup
    inputs.nix-presets.nixosModules.paperless
    inputs.nix-presets.nixosModules.llama-cpp
    inputs.nix-presets.nixosModules.frigate
    inputs.nix-presets.nixosModules.home-assistant
    inputs.nix-presets.nixosModules.music-assistant
    inputs.nix-presets.nixosModules.wyoming
    inputs.nix-presets.nixosModules.cloudflared
    inputs.nix-presets.nixosModules.node-red
    inputs.nix-presets.nixosModules.photo-frame-container
    inputs.nix-presets.nixosModules.anythingllm
    inputs.nix-presets.nixosModules.hindsight
    inputs.nix-presets.nixosModules.dashboard-foyer
    inputs.nix-presets.nixosModules.ente
    inputs.nix-presets.nixosModules.vaultwarden
    inputs.nix-presets.nixosModules.authentik
    inputs.nix-presets.nixosModules.gatus
    inputs.nix-presets.nixosModules.dev-db
    inputs.nix-presets.nixosModules.caido
    inputs.nix-presets.nixosModules.qbittorrent
    inputs.nix-presets.nixosModules.miniflux
    inputs.nix-presets.nixosModules.revue
    inputs.nix-presets.nixosModules.coderabbit-steward
    # dashboard-homer declares the same `my.containers.dashboard` option as
    # dashboard-foyer, so only one can be imported. Swap them to cache another variant.
  ];

  # The same held packages as the hosts (modules/nixos/base.nix).
  nixpkgs.overlays = [
    inputs.nix-packages.overlays.default
    (inputs.nix-detour-fleet.lib.mkOverlay {
      extraOverlays = [ inputs.nix-packages.overlays.default ];
    })
    cargoLibsOverlay
  ];

  # Standalone containers evaluate their own nixpkgs; stalwart uses container pkgs.
  containers = lib.optionalAttrs (wanted "stalwart") {
    stalwart.config.nixpkgs.overlays = [ cargoLibsOverlay ];
  };

  # Minimal host scaffolding to satisfy NixOS assertions during evaluation.
  fileSystems."/" = {
    device = "dummy";
    fsType = "tmpfs";
  };
  boot.loader.systemd-boot.enable = true;
  system.stateVersion = "25.11";

  my = {
    network = {
      hostAddress = "10.85.46.1";
      bridge = "br0";
    };
    hardware.gpuRenderNode = "/dev/dri/renderD128";
    # Build-only host that enables every preset → every preset registers
    # its backup items here. Backups belong to the hosts that actually run
    # the services, not to this one.
    backup.warnIfDisabled = false;

    containers = lib.mapAttrs (name: def: def // { enable = wanted name; }) catalogue;
  };
}
