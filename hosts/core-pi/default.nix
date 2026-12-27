# core-pi — Raspberry Pi 5 (AI & Infrastructure Services)
{
  config,
  lib,
  pkgs,
  inputs,
  self,
  myInventory,
  secretFile,
  ...
}:
let
  # Single source of truth for this host's LUKS volume name — feeds both
  # rpi5-disko.nix (via _module.args below) and my.boot.clevis-initrd.
  luksVolumeName = "core_crypt";

  caddyPortsList = [
    80
    443
  ]
  ++ (lib.mapAttrsToList (_: node: node.externalPort) (
    lib.filterAttrs (_: v: v ? externalPort && (v.enabled or true)) myInventory.network.nodes
  ));
  caddyPortsStr = lib.concatMapStringsSep ", " toString (lib.unique caddyPortsList);

  # Real fleet-specific endpoint list for the gatus preset's endpointsFile
  # (bind-mounted into the container at runtime — see nix-presets'
  # containers/gatus.nix for why this can't be baked into the preset
  # itself: container-factory builds that closure once, centrally).
  # Every endpoint alerts to ntfy (provider set up by the preset's alerting.ntfy),
  # unless it says `alert = false`.
  # The ntfy probe also alerts on the public fallback: it fails exactly when the
  # tunnel, Caddy or ntfy is down, i.e. when the main route can't deliver.
  hasFallback = config.sops.secrets ? ntfy_fallback_topic;
  withAlerts =
    e:
    # `service` and `alert` are ours, not Gatus fields.
    removeAttrs e [
      "service"
      "alert"
    ]
    // lib.optionalAttrs (e.alert or true) {
      alerts = [
        { type = "ntfy"; }
      ]
      ++ lib.optional (hasFallback && e.name == "ntfy") { type = "custom"; };
    };
  nodes = myInventory.network.nodes;
  # Probe a container directly: Gatus resolves public DNS only, and behind
  # forward-auth Caddy would answer for a dead backend. `service` ties the
  # probe to its inventory node for Foyer.
  direct =
    id: path: conditions:
    let
      n = nodes.${id};
    in
    {
      inherit (n.meta) name;
      service = id;
      group = n.meta.category;
      url = "http://${n.ip}:${toString n.port}${path}";
      interval = "3m";
      inherit conditions;
    };
  up = [ "[STATUS] == 200" ];
  # A refused connection has status 0, which would pass "< 500" alone.
  answers = [
    "[CONNECTED] == true"
    "[STATUS] < 500"
  ];
  gatusEndpoints = [
    {
      name = "kleinbem.dev";
      group = "Public";
      url = "https://kleinbem.dev";
      interval = "3m";
      conditions = answers ++ [
        "[RESPONSE_TIME] < 3000"
      ];
    }
    {
      name = "Dashboard";
      group = "Public";
      url = "https://home.kleinbem.dev";
      interval = "3m";
      conditions = answers;
    }
    {
      # meshOnly: public DNS sends hass.kleinbem.dev to Cloudflare, which
      # answers 404 without a tunnel route. Probe the container directly.
      name = "Home Assistant";
      group = "Apps";
      url = "http://${nodes.home-assistant.ip}:${toString nodes.home-assistant.port}/manifest.json";
      interval = "3m";
      conditions = [
        "[STATUS] == 200"
        "[BODY].name == Home Assistant"
      ];
    }
    {
      name = "Vaultwarden";
      group = "Identity";
      url = "https://vault.kleinbem.dev";
      interval = "3m";
      conditions = answers;
    }
    {
      # museum's own liveness endpoint, end to end through the tunnel.
      name = "Ente Auth API";
      group = "Identity";
      url = "https://2fa-api.kleinbem.dev/ping";
      interval = "3m";
      conditions = [
        "[STATUS] == 200"
        "[BODY].message == pong"
      ];
    }
    {
      name = "Ente Auth Web";
      group = "Identity";
      url = "https://2fa.kleinbem.dev";
      interval = "3m";
      conditions = [ "[STATUS] == 200" ];
    }
    {
      name = "Authentik";
      group = "Identity";
      # Not `/` or /-/health/*: those answer even when the Django server
      # behind the Rust front is down. This endpoint only returns 200 when
      # the real server is serving.
      url = "https://auth.kleinbem.dev/api/v3/root/config/";
      interval = "3m";
      conditions = [
        "[STATUS] == 200"
        "[RESPONSE_TIME] < 3000"
      ];
    }
    {
      name = "Grafana";
      group = "Infrastructure";
      url = "https://grafana.kleinbem.dev";
      interval = "3m";
      conditions = answers;
    }
    {
      name = "ntfy";
      group = "Infrastructure";
      url = "https://${myInventory.network.nodes.ntfy.domain}";
      interval = "3m";
      conditions = answers;
    }
    {
      # meshOnly like Home Assistant above; atticd serves this page itself.
      name = "Attic cache";
      group = "Infrastructure";
      url = "http://${nodes.attic.ip}:${toString nodes.attic.port}/";
      interval = "3m";
      conditions = [ "[STATUS] == 200" ];
    }
    {
      name = "Chat";
      group = "Apps";
      url = "https://chat.kleinbem.dev";
      interval = "3m";
      conditions = answers;
    }
    {
      # Through the tunnel: tells whether the status page is reachable.
      name = "Status";
      group = "Public";
      url = "https://${nodes.gatus.domain}/health";
      interval = "3m";
      conditions = up;
    }
    {
      name = "Miniflux";
      group = "Media";
      url = "https://${nodes.miniflux.domain}/healthcheck";
      interval = "3m";
      conditions = up;
    }
    (direct "cadre" "/health" up)
    (direct "revue" "/health" up)
    (direct "coderabbit-steward" "/health" up)
    (direct "code-server" "/healthz" up)
    (direct "forgejo" "/api/healthz" [
      "[STATUS] == 200"
      "[BODY].status == pass"
    ])
    (direct "stalwart" "/healthz/live" up)
    (direct "roundcube" "/" up)
    (direct "alertmanager" "/-/healthy" up)
    (direct "paperless" "/" answers)
    (direct "syncthing" "/rest/noauth/health" up)
    (direct "frigate" "/api/version" answers)
    # The admin API's health page: the S3 port answers 403 without a key.
    (direct "garage" "/" [ "[STATUS] == 200" ] // { url = "http://${nodes.garage.ip}:3903/health"; })
    (direct "garage-webadmin" "/ui/" up)
    (direct "buzz" "/" answers)
  ];
  # Gatus -> each container it probes by IP rather than through Caddy.
  gatusFlows = lib.concatMap (
    e:
    let
      m = builtins.match "https?://([0-9.]+):([0-9]+).*" e.url;
    in
    lib.optional (m != null) {
      src = nodes.gatus.ip;
      dst = lib.elemAt m 0;
      dport = lib.toInt (lib.elemAt m 1);
      comment = "Gatus -> ${e.name}";
    }
  ) gatusEndpoints;
  gatusEndpointsFile = (pkgs.formats.yaml { }).generate "gatus-endpoints.yaml" {
    endpoints = map withAlerts gatusEndpoints;
  };

  foyerConfigFile = pkgs.writeText "foyer-config.json" (
    builtins.toJSON (import ./foyer.nix { inherit lib myInventory gatusEndpoints; })
  );

  # attic-ui ships neutral upstream defaults; layer fleet settings via /config.json.
  atticUiRoot = pkgs.symlinkJoin {
    name = "attic-ui-fleet";
    paths = [
      inputs.attic-ui.packages.${pkgs.stdenv.hostPlatform.system}.default
      (pkgs.writeTextDir "config.json" (
        builtins.toJSON {
          defaultCache = "system";
          upstreamFallback = true;
          footer = "kleinbem fleet infrastructure";
          publicKeys.system = "system:dCe+aNk1+Dwf3IG6OVBKcf5h0oL0hkRVqYiLN7iOJhU=";
          presets =
            map (domain: {
              label = domain;
              endpoint = "https://${domain}";
              cacheName = "system";
            }) ([ nodes.attic.domain ] ++ (nodes.attic.extraDomains or [ ]))
            ++ [
              {
                label = "cache.nixos.org";
                endpoint = "https://cache.nixos.org";
                cacheName = "";
              }
            ];
          specs = {
            "Host Machine" = "core-pi (${nodes.attic.ip})";
            "Transport" = "NetBird Mesh + Caddy TLS";
            "Compression" = "zstd (level 3)";
            "NAR Threshold" = "1 MiB (un-chunked)";
            "Average Chunk" = "4 MiB";
            "Retention & Reaper" = "12h GC pass; weekly reaper Sunday 05:30";
          };
        }
      ))
    ];
  };

  cloudflareIngress = import ../../lib/cloudflare-ingress.nix {
    inherit lib myInventory;
    inherit (config.my.containers.caddy) staticSites;
  };
in
{
  imports = [
    "${self}/modules/nixos/rpi5-node.nix"
    inputs.nix-gantry.nixosModules.host
    inputs.nix-gantry.nixosModules.host-persistence
    inputs.nix-gantry.nixosModules.updater
    "${self}/modules/nixos/rpi5-disko.nix"
    ./secrets.nix
    ./foyer-attention.nix
    inputs.nix-presets.nixosModules.dashboard-foyer
    inputs.nix-presets.nixosModules.ente
    inputs.nix-presets.nixosModules.vaultwarden
    inputs.nix-presets.nixosModules.gatus
    inputs.nix-presets.nixosModules.authentik
    inputs.nix-presets.nixosModules.cups
    inputs.nix-presets.nixosModules.attic
    inputs.nix-presets.nixosModules.ntfy
    inputs.nix-presets.nixosModules.caddy
    inputs.nix-presets.nixosModules.crowdsec
    inputs.nix-presets.nixosModules.cloudflared
    inputs.nix-presets.nixosModules.herdr-remote-client
  ];

  _module.args.luksName = luksVolumeName;

  # A public or meshOnly node without a Caddy vhost would get a tunnel route or
  # NetBird DNS record that dead-ends.
  assertions =
    lib.mapAttrsToList (name: n: {
      assertion = n ? domain && n ? externalPort;
      message = "inventory node `${name}` is public = true but lacks `domain` or `externalPort`: Caddy would have no vhost for its tunnel route.";
    }) cloudflareIngress.publicNodes
    ++ lib.mapAttrsToList (name: n: {
      assertion = n ? domain && n ? externalPort;
      message = "inventory node `${name}` is meshOnly = true but lacks `domain` or `externalPort`: NetBird DNS would resolve it to Caddy with no vhost.";
    }) (lib.filterAttrs (_: n: (n.meshOnly or false) && (n.enabled or true)) myInventory.network.nodes);

  # Read by the foyer-config flake check (modules/flake/checks.nix).
  system.build.foyerConfig = foyerConfigFile;

  # Adds to rpi5-node.nix's keys; only this host runs Caddy. keys.nix
  # explains why it's a plain unattended key, not FIDO2.
  users.users.martin.openssh.authorizedKeys.keys = [
    (import "${self}/modules/nixos/keys.nix").ssh.caddy-ca-refresh
  ];

  networking = {
    hostName = "core-pi";

    # ─── Firewall and NAT for Caddy ──────────────────────────────
    nftables = {
      enable = true;
      tables.netbird-nat = {
        family = "inet";
        content = ''
          chain prerouting {
            type nat hook prerouting priority dstnat; policy accept;
            iifname "wt0" tcp dport { ${caddyPortsStr} } dnat ip to ${myInventory.network.nodes.caddy.ip}
          }
        '';
      };
    };

    firewall = {
      interfaces."wt0".allowedTCPPorts = [ 22 ] ++ lib.unique caddyPortsList;
      interfaces."end0".allowedTCPPorts = [ 7654 ]; # Tang
      extraForwardRules = ''
        # Allow NetBird traffic that was NAT'd to reach the Caddy container
        iifname "wt0" oifname "${myInventory.network.bridge}" ip daddr ${myInventory.network.nodes.caddy.ip} tcp dport { ${caddyPortsStr} } accept
      '';
    };
  };

  my = {
    # External dead-man's switch (modules/nixos/heartbeat.nix): <host>-alive
    # every 5 min + a ping per backup job; missing pings alert from
    # healthchecks.io, outside the fleet. Always-on hosts only.
    heartbeat.enable = true;
    # comin pull-deploy (modules/nixos/comin.nix) follows the signed production
    # branch. requireCache: this host never compiles a closure, CI builds its
    # toplevel before promote moves the branch.
    deploy = {
      autoUpgrade.enable = false;
      comin = {
        enable = true;
        requireCache = true;
        # CI caches only the packages; the host assembles the system.
        localAssembly = true;
      };
    };
    # ─── Clevis LUKS & Network Identity ─────────────────────────
    boot.clevis-initrd = {
      enable = true;
      luksDevice = luksVolumeName;
      hostIp = "10.0.0.22";
      secretFile = secretFile "initrd/cryptroot_core-pi.jwe";
    };

    herdr-remote-client = {
      enable = true;
      serverIp = myInventory.hosts.nixos-nvme.physicalIp;
    };

    services = {
      tang.enable = true;

      # Inert until the keys exist in nix/per-host/core-pi.yaml (secrets.nix).
      githubNotify = lib.mkIf (config.sops.secrets ? github_notifications_token) {
        enable = true;
        githubTokenFile = config.sops.secrets.github_notifications_token.path;
        ntfy = {
          url = "https://${myInventory.network.nodes.ntfy.domain}";
          topicFile = config.sops.secrets.ntfy_dev_topic.path;
          tokenFile = config.sops.secrets.ntfy_dev_token.path or null;
        };
      };
    };

    # Fleet wiring in modules/nixos/backup.nix. vaultwarden, authentik, ente,
    # caddy (local CA) and tang register their own items. R2 credentials come
    # from backup_r2_rclone_config in nix/per-host/core-pi.yaml.
    backup.enable = true;

    zeroTrust.extraFlows = gatusFlows ++ [
      {
        src = nodes.cloudflared.ip;
        dst = nodes.caddy.ip;
        dport = 443;
        comment = "cloudflared -> Caddy (tunnel ingress)";
      }
      {
        src = nodes.dashboard.ip;
        dst = nodes.gatus.ip;
        dport = nodes.gatus.port;
        comment = "Foyer dashboard -> Gatus health proxy";
      }
    ];

    # ─── Containers ──────────────────────────────────────────────
    containers = {
      caddy = {
        enable = lib.mkForce true;
        ip = "${myInventory.network.nodes.caddy.ip}/24";
        hostIP = myInventory.network.nodes.caddy.ip;
        proxyTargets =
          lib.mapAttrs
            (
              _: node:
              node
              // {
                publicCert = node.publicCert or (node ? domain && !(node.insecure or false));
              }
            )
            (
              (lib.filterAttrs (_: v: v ? externalPort && (v.enabled or true)) myInventory.network.nodes)
              // lib.optionalAttrs (myInventory.network.nodes.attic.enabled or true) {
                attic = myInventory.network.nodes.attic // {
                  spa = {
                    root = atticUiRoot;
                    backendPaths = [
                      "/system*"
                      "/api/*"
                      "/_api/*"
                      "/_attic/*"
                      "/nix-cache-info"
                      "*.narinfo"
                      "/nar/*"
                    ];
                  };
                };
              }
            );
        authUpstream = "${myInventory.network.nodes.authentik.ip}:${toString myInventory.network.nodes.authentik.port}";
        globalMaintenance = myInventory.network.globalMaintenance;
        hostDataDir = "/var/lib/caddy";
        memoryLimit = "512M";
        # CLOUDFLARE_API_TOKEN for publicCert vhosts (secrets.nix).
        secretsFile = lib.mkIf (lib.any (n: n.publicCert or false) (
          lib.attrValues myInventory.network.nodes
        )) config.sops.templates."caddy.env".path;
        # MTA-STS policy for the _mta-sts TXT record in nix/infra. Bump that
        # record's id with every change here. `testing` until Stalwart has a
        # publicly trusted cert: senders would refuse its self-signed one.
        staticSites."mta-sts.kleinbem.dev" = {
          hostPath = "${pkgs.writeTextDir ".well-known/mta-sts.txt" ''
            version: STSv1
            mode: testing
            mx: mail.kleinbem.dev
            max_age: 86400
          ''}";
        };
      };

      crowdsec = {
        enable = true;
        ip = "${myInventory.network.nodes.crowdsec.ip}/24";
        hostDataDir = "/var/lib/images/crowdsec";
      };

      # The public path's tunnel connector. Settings match the factory's entry.
      cloudflared = {
        enable = true;
        ip = "${myInventory.network.nodes.cloudflared.ip}/24";
        tunnel = "core-pi";
        credentialsFile = config.sops.templates."cloudflare-tunnel-credentials.json".path;
        noTLSVerify = true;
        inherit (cloudflareIngress) ingress;
      };

      # Fleet-deploy signal (promote-production → nixos-upgrade-listener).
      # Lives here, not on the workstation: core-pi already fronts the public
      # path (cloudflared + caddy) and is always on.
      ntfy = {
        enable = true;
        ip = "${myInventory.network.nodes.ntfy.ip}/24";
        # Declarative users/ACLs/tokens rendered by secrets.nix once the
        # ntfy_auth_* keys exist in nix/per-host/core-pi.yaml; the server
        # runs deny-all from then on. null = today's open server.
        secretsFile =
          if config.sops.templates ? "ntfy.env" then config.sops.templates."ntfy.env".path else null;
      };

      ente = {
        enable = true;
        ip = "${myInventory.network.nodes.ente.ip}/24";
        inherit (myInventory.network.nodes.ente) domain;
        hostDataDir = "/var/lib/ente";
        jwtSecretFile = config.sops.secrets.ente_jwt_secret.path;
        keyEncryptionFile = config.sops.secrets.ente_key_encryption.path;
        keyHashFile = config.sops.secrets.ente_key_hash.path;
        # Objects in a Garage inside the container; MinIO is archived and its
        # image can't be pulled any more (it held no data).
        # no-link: minio/minio is archived, so there is no upstream to report to.
        garage = {
          enable = true;
          rpcSecretFile = config.sops.secrets.ente_garage_rpc_secret.path;
        };
        s3 = {
          backend = "garage";
          accessKeyIdFile = config.sops.secrets.ente_s3_access_key_id.path;
          secretAccessKeyFile = config.sops.secrets.ente_s3_secret_access_key.path;
        };
        minio.enable = false;
      };

      vaultwarden = {
        enable = true;
        ip = "${myInventory.network.nodes.vaultwarden.ip}/24";
        hostDataDir = "/var/lib/vaultwarden";
        inherit (myInventory.network.nodes.vaultwarden) domain port;
        # Argon2 PHC hash — add `vaultwarden_admin_token` to
        # kleinbem-secrets/nix/shared.yaml before the first deploy (needs
        # YubiKey). Until then /admin is disabled; the service still runs.
        adminTokenFile = config.sops.secrets.vaultwarden_admin_token.path;
      };

      gatus = {
        enable = true;
        ip = "${myInventory.network.nodes.gatus.ip}/24";
        inherit (myInventory.network.nodes.gatus) port;
        # Most probes use `[STATUS] < 500`: apps behind forward-auth or
        # Cloudflare Access answer a redirect, not 200. The list is a
        # bind-mounted file because container-factory builds the closure
        # centrally (ADR-002), so inline endpoints would never reach core-pi.
        endpointsFile = gatusEndpointsFile;
        alerting.ntfy = {
          url = "https://${myInventory.network.nodes.ntfy.domain}";
          topicFile = config.sops.secrets.ntfy_alert_topic.path;
          tokenFile = config.sops.secrets.ntfy_alert_token.path or null;
        };
        alerting.fallback.topicFile = config.sops.secrets.ntfy_fallback_topic.path or null;
      };

      # Shared IdP: kleinbem.dev visitor login, persona OIDC, Matrix
      # federation, sigstore. Applications are managed by Terraform in
      # nix/infra/, not by NixOS options.
      authentik = {
        enable = true;
        ip = "${myInventory.network.nodes.authentik.ip}/24";
        hostDataDir = "/var/lib/authentik";
        inherit (myInventory.network.nodes.authentik) domain;
        secretKeyFile = config.sops.secrets.authentik_secret_key.path;
        postgresPasswordFile = config.sops.secrets.authentik_postgres_password.path;
        bootstrapAdminPasswordFile = config.sops.secrets.authentik_bootstrap_admin_password.path;
        bootstrapApiTokenFile = config.sops.secrets.authentik_bootstrap_api_token.path;
        # The preset's 1G gets the worker OOM-killed on every outpost refresh
        # once a forward_domain Proxy Provider exists, crash-looping the
        # container and the public login with it.
        memoryLimit = "2G";
      };

      dashboard = {
        enable = true;
        ip = "${myInventory.network.nodes.dashboard.ip}/24";
        hostBridgeIp = "10.0.0.22"; # core-pi IP
        memoryLimit = "128M";
        configFile = foyerConfigFile;
        gatusUrl = "http://${myInventory.network.nodes.gatus.ip}:${toString myInventory.network.nodes.gatus.port}";
      };

      cups = {
        enable = true;
        ip = "${myInventory.network.nodes.cups.ip}/24";
      };

      attic = {
        enable = true;
        ip = "${myInventory.network.nodes.attic.ip}/24";
        hostDataDir = "/var/lib/images/attic";
        secretsFile = config.sops.templates."attic.env".path;
        # atticd marks superseded chunks deleted but never unlinks them here;
        # weekly reaper reclaims the dead files (Sun 05:30, post-autoUpgrade).
        autoReap.enable = true;
        inherit (import ../../modules/nixos/keys.nix) upstreamCacheKeyNames;
      };

    };

    # This host IS the cache entrypoint: its own pulls must go straight to the
    # local caddy container — traffic to its own NetBird IP never traverses the
    # wt0 PREROUTING DNAT (see modules/nixos/attic-pull.nix).
    atticPull.cacheHostIp = myInventory.network.nodes.caddy.ip;
  };

  services = {
    nix-gantry.host = {
      enable = true;
      subnet = myInventory.hosts.core-pi.containerSubnet;
      hostAddress = "10.85.48.1";
      manifestUrl = "https://github.com/kleinbem/nix-config/releases/download/container-manifest/manifest.json";
      # nix-gantry defaults this off to avoid requiring impermanence; this
      # fleet always imports it.
      enablePersistence = true;
      excludeFromStandalone = [
        "caddy"
      ];
      # caddy logs every request: 256M held about a day of it.
      journal.maxUseFor.caddy = "1G";
    };

    nix-gantry.updater = {
      # The cache keeps serving while the other containers stage and restart.
      activateLast = [ "attic" ];
      # Auto-rollback guards both via HTTP healthchecks.
      healthchecks = {
        attic = "${pkgs.curl}/bin/curl -fsS http://${myInventory.network.nodes.attic.ip}:${toString myInventory.network.nodes.attic.port}/ >/dev/null";
        crowdsec = "${pkgs.curl}/bin/curl -fsS http://${myInventory.network.nodes.crowdsec.ip}:8080/health >/dev/null";
      };
    };

    crowdsec-firewall-bouncer = {
      enable = true;
      secrets.apiKeyPath = "/var/lib/images/crowdsec/bouncer-key";
      settings = {
        api_url = "http://${myInventory.network.nodes.crowdsec.ip}:8080/";
        api_keyfile = "/var/lib/images/crowdsec/bouncer-key";
      };
    };
  };

  systemd.services = {
    crowdsec-firewall-bouncer = {
      after = [ "container@crowdsec.service" ];
      wants = [ "container@crowdsec.service" ];
      preStart = ''
        until ${pkgs.curl}/bin/curl -s http://${myInventory.network.nodes.crowdsec.ip}:8080/ > /dev/null; do
          echo "Waiting for CrowdSec LAPI..."
          sleep 2
        done
      '';
    };

    "container@caddy".postStart = ''
      SRC_CERT="/var/lib/caddy/.local/share/caddy/pki/authorities/local/root.crt"
      if [ -f "$SRC_CERT" ]; then
        mkdir -p /home/${config.my.username}/.pki
        cp -f "$SRC_CERT" /home/${config.my.username}/.pki/caddy-root.crt
        chown ${config.my.username}:users /home/${config.my.username}/.pki/caddy-root.crt
        
        cat /etc/ssl/certs/ca-certificates.crt "$SRC_CERT" > /var/lib/caddy/ca-bundle.crt
        chmod 644 /var/lib/caddy/ca-bundle.crt
        echo "✅ Caddy Root CA copied and combined bundle generated."
      else
        echo "⚠️ Caddy Root CA not found at $SRC_CERT. Skipping copy."
      fi
    '';

    "container@crowdsec".preStart = ''
      mkdir -p /var/lib/images/crowdsec
      if [ ! -f /var/lib/images/crowdsec/bouncer-key ]; then
        tr -dc A-Za-z0-9 </dev/urandom | head -c 32 > /var/lib/images/crowdsec/bouncer-key
        chmod 600 /var/lib/images/crowdsec/bouncer-key
      fi
    '';
  };
}
