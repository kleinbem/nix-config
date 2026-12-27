# Pull-based deploy via comin (github:nlewo/comin): the host polls the
# `production` branch of kleinbem/nix-config and switches to signed heads.
# Per-host opt-in, mutually exclusive with my.deploy.autoUpgrade.
{
  config,
  lib,
  pkgs,
  inputs,
  options,
  myInventory,
  ...
}:
let
  cfg = config.my.deploy.comin;
  keys = import ./keys.nix;

  # keys.nix carries comments after the key material; comin's allowed-signers
  # parser accepts only "principal [namespaces=...] type base64".
  bareKey = k: lib.concatStringsSep " " (lib.take 2 (lib.splitString " " k));
  allowedSigners = pkgs.writeText "comin-allowed-signers" (
    lib.concatMapStrings (k: ''martin.kleinberger@gmail.com namespaces="git" ${bareKey k}'' + "\n") (
      with keys.ssh;
      [
        fido2-notouch
        fido2
        fido2-backup
      ]
    )
  );

  # localAssembly: comin waits for confirmation after each evaluation and
  # keeps max-jobs = 0. comin-assemble checks the evaluated drv: when no
  # package is missing from the cache (scripts/heavy-drvs.sh) it builds the
  # assembly steps and confirms, and comin's build then finds everything.
  heavyDrvs = pkgs.callPackage ../../scripts/heavy-drvs.nix { nix = config.nix.package; };
  stateDir = "/run/comin-assemble";
  alertAfterSec = 3 * 3600;
  hasAlertTopic = config.sops.secrets ? ntfy_alert_topic;

  assemble = pkgs.writeShellApplication {
    name = "comin-assemble";
    runtimeInputs = [
      config.nix.package
      config.services.comin.package
      pkgs.coreutils
      pkgs.curl
      pkgs.gnused
      pkgs.jq
      heavyDrvs
    ];
    text = ''
      st=$(comin status --json)
      uuid=$(jq -r '.build_confirmer.submitted // ""' <<<"$st")
      [ -n "$uuid" ] || exit 0
      # The builder may already hold a newer generation; name the commit
      # only when it is the one waiting.
      current=false
      if [ "$(jq -r '.builder.generation.uuid // ""' <<<"$st")" = "$uuid" ]; then
        current=true
        what=$(jq -r '.builder.generation.source.git.selected_commit_id // ""' <<<"$st")
      else
        what="generation $uuid"
      fi

      # One alert when a generation waits too long, whatever holds it.
      mkdir -p ${stateDir}
      [ -e "${stateDir}/$uuid" ] || touch "${stateDir}/$uuid"
      waited=$(($(date +%s) - $(stat -c %Y "${stateDir}/$uuid")))
      if [ "$waited" -ge ${toString alertAfterSec} ] && [ ! -e "${stateDir}/$uuid.alerted" ]; then
        ${
          if hasAlertTopic then
            ''
              topic=$(cat ${config.sops.secrets.ntfy_alert_topic.path} 2>/dev/null || true)
              auth=()
              if [ -r /run/secrets/ntfy_alert_token ]; then
                auth=(-H "Authorization: Bearer $(cat /run/secrets/ntfy_alert_token)")
              fi
              # Marked sent only on success, so the next run retries.
              if [ -n "$topic" ] && curl -fsS --max-time 15 "''${auth[@]}" \
                -H "Title: ${cfg.hostName}: deploy stuck" -H "Tags: warning" \
                -d "comin has waited $((waited / 3600)) h to build $what; see journalctl -u comin-assemble." \
                "https://${myInventory.network.nodes.ntfy.domain}/$topic" >/dev/null; then
                touch "${stateDir}/$uuid.alerted"
              else
                echo "comin-assemble: stuck-deploy alert for $what not sent; retrying next run"
              fi
            ''
          else
            ''
              echo "comin-assemble: $what has waited $((waited / 3600)) h; no ntfy_alert_topic on this host"
              touch "${stateDir}/$uuid.alerted"
            ''
        }
      fi

      if [ "$current" != true ] || [ "$(jq -r '.builder.generation.eval_status' <<<"$st")" != evaluated ]; then
        exit 0
      fi
      drv=$(jq -r '.builder.generation.drv_path' <<<"$st")
      # Negative TTL 0: see a package as soon as CI pushes it.
      if ! out=$(nix build --no-link --dry-run --option always-allow-substitutes true \
        --option narinfo-cache-negative-ttl 0 "$drv^*" 2>&1); then
        echo "$out"
        echo "comin-assemble: dry-run of $drv ($what) failed"
        exit 1
      fi
      classified=$(heavy-drvs <<<"$out")
      heavy=$(sed -n 's/^heavy //p' <<<"$classified")
      if [ -n "$heavy" ]; then
        echo "comin-assemble: $what waits for $(wc -l <<<"$heavy") packages from CI, e.g. $(head -1 <<<"$heavy")"
        exit 0
      fi
      mapfile -t small < <(sed -n 's/^small //p' <<<"$classified")
      if [ "''${#small[@]}" -gt 0 ]; then
        # Pin every non-assembly input derivation with --max-jobs 0 before
        # building assembly steps, so weekly GC cannot evict a package between
        # dry-run and the assembly build and force local compilation.
        gcroot=$(mktemp -d /run/comin-assemble-gcroot.XXXXXX)
        trap 'rm -rf "$gcroot"' EXIT
        trap 'exit 129' HUP
        trap 'exit 130' INT
        trap 'exit 143' TERM
        small_json=$(printf '%s\n' "''${small[@]}" | jq -R . | jq -s .)
        drv_json=$(nix derivation show "''${small[@]}")
        deps_out=$(jq -r --argjson small "$small_json" '
          [
            (.derivations // .) | to_entries[]
            | (.value.inputs.drvs // .value.inputDrvs // {}) | to_entries[]
            | {
                drv: (if (.key | startswith("/nix/store/")) then .key else "/nix/store/" + .key end),
                outs: (if (.value | type) == "object" then (.value.outputs // []) else .value end)
              }
            | select((.drv as $d | ($small | index($d)) == null) and ((.outs | length) > 0))
            | .drv as $drv | .outs[] | "\($drv)^\(.)"
          ] | unique | .[]
        ' <<<"$drv_json")
        deps=()
        if [ -n "$deps_out" ]; then
          mapfile -t deps <<<"$deps_out"
        fi
        if [ "''${#deps[@]}" -gt 0 ]; then
          nix build --max-jobs 0 --option always-allow-substitutes true \
            --out-link "$gcroot/dep" "''${deps[@]}"
        fi
        echo "comin-assemble: building ''${#small[@]} assembly steps for $what"
        nix build --no-link -L --option always-allow-substitutes true "''${small[@]/%/^*}"
      fi
      # Bind confirmation to the exact UUID checked above; if a newer
      # generation replaced it, accept fails and leaves the new one for the
      # next assembly run.
      if comin confirmation accept --uuid "$uuid"${
        lib.optionalString (cfg.deployAt != null) " --for build"
      }; then
        rm -f "${stateDir}/$uuid" "${stateDir}/$uuid.alerted"
      else
        cur=$(comin status --json | jq -r '.build_confirmer.submitted // ""') || exit 1
        [ "$cur" != "$uuid" ] || exit 1
        rm -f "${stateDir}/$uuid" "${stateDir}/$uuid.alerted"
        echo "comin-assemble: generation $uuid replaced before confirmation; leaving for next run"
      fi
    '';
  };
  # The Persistent catch-up after a night spent off runs at boot, before
  # comin has its socket or has built anything. It switches only to the
  # commit comin fetches first after boot (up to an hour), so a commit
  # promoted later in the morning still waits for the night. A scheduled
  # run accepts whatever is held and only retries a missing socket.
  deployHeld = pkgs.writeShellApplication {
    name = "comin-deploy";
    runtimeInputs = [
      config.services.comin.package
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      now=$(date +%s)
      boot=false
      [ "$(cut -d. -f1 /proc/uptime)" -lt 3600 ] && boot=true
      wait=300
      [ "$boot" = true ] && wait=3600
      deadline=$((now + wait))
      reached=false
      target=""
      while :; do
        if st=$(comin status --json 2>/dev/null); then
          reached=true
          held=$(jq -r '.deploy_confirmer.submitted // ""' <<<"$st")
          if [ "$boot" != true ]; then
            [ -z "$held" ] || exec comin confirmation accept --for deploy
            exit 0
          fi
          if [ -z "$target" ]; then
            fetched=$(jq -r '.fetcher.git_repository_status.remotes[0].fetched_at // ""' <<<"$st")
            if [ -n "$fetched" ] && [ "$(date -d "$fetched" +%s)" -ge "$now" ]; then
              target=$(jq -r '.fetcher.git_repository_status.selected_commit_id // ""' <<<"$st")
            fi
          fi
          if [ -n "$target" ]; then
            if [ "$(jq -r '.deployer.deployment.generation.source.git.selected_commit_id // ""' <<<"$st")" = "$target" ]; then
              echo "comin-deploy: $target is already deployed"
              exit 0
            fi
            if [ -n "$held" ] &&
              [ "$(jq -r '.builder.generation.uuid // ""' <<<"$st")" = "$held" ] &&
              [ "$(jq -r '.builder.generation.source.git.selected_commit_id // ""' <<<"$st")" = "$target" ]; then
              if comin confirmation accept --for deploy --uuid "$held"; then
                exit 0
              fi
              cur=$(comin status --json | jq -r '.deploy_confirmer.submitted // ""') || exit 1
              [ "$cur" != "$held" ] || exit 1
              echo "comin-deploy: held generation $held changed before confirmation; continuing wait"
            fi
          fi
        fi
        if [ "$(date +%s)" -ge "$deadline" ]; then
          if [ "$reached" != true ]; then
            echo "comin-deploy: comin unreachable for $((wait / 60)) min" >&2
            exit 1
          fi
          echo "comin-deploy: no generation held for ''${target:-the first fetch} after $((wait / 60)) min"
          exit 0
        fi
        sleep 30
      done
    '';
  };

  # Sync standalone container closures right after a successful host switch
  # instead of waiting up to a day for the nightly update-containers.timer.
  # Runs --no-block so comin returns immediately; update-containers.service
  # only restarts containers whose closure changed.
  postDeploy = pkgs.writeShellApplication {
    name = "comin-post-deploy";
    runtimeInputs = [
      pkgs.systemd
    ];
    text = ''
      [ "''${COMIN_STATUS:-}" = "done" ] || exit 0
      # Skip ephemeral testingBranch deploys; only sync containers on the main deploy branch.
      [ "''${COMIN_GIT_REF:-}" = "origin/${cfg.branch}" ] || exit 0
      if [ "$(systemctl show -p LoadState --value update-containers.service 2>/dev/null || true)" = "loaded" ]; then
        systemctl start --no-block update-containers.service
      fi
    '';
  };
in
{
  imports = [ inputs.comin.nixosModules.comin ];

  options.my.deploy.comin = {
    enable = lib.mkEnableOption ''
      pull-based deploy via comin: poll a branch of kleinbem/nix-config and
      switch to every new head. Replaces my.deploy.autoUpgrade on the host
    '';

    url = lib.mkOption {
      type = lib.types.str;
      default = "https://github.com/kleinbem/nix-config.git";
      description = "Git remote comin polls. Public repo, no auth needed.";
    };

    branch = lib.mkOption {
      type = lib.types.str;
      default = "production";
      description = ''
        Branch to deploy. promote-production advances it to the main SHA that
        passed build-all and the cache gate. comin refuses a head that is not
        a descendant of what it last deployed, so this branch only ever moves
        forward.
      '';
    };

    testingBranch = lib.mkOption {
      type = lib.types.str;
      default = "testing-${config.networking.hostName}";
      description = ''
        Per-host canary branch. A head on top of `branch` is applied with
        switch-to-configuration test (no boot entry) on this host only. Push
        one to try a change without SSH; delete it to fall back.
      '';
    };

    hostName = lib.mkOption {
      type = lib.types.str;
      default = config.networking.hostName;
      description = "nixosConfigurations attribute comin evaluates.";
    };

    pollPeriod = lib.mkOption {
      type = lib.types.int;
      default = 60;
      description = "Seconds between git fetches.";
    };

    verifySignatures = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Deploy only heads signed by Martin's SSH signing keys (keys.nix) or
        GitHub's shared web-flow key (pki/github-web-flow.asc, used for squash
        merges and the docs-sync bot). Blocks unsigned commits, while still
        relying on GitHub branch protection because the shared web-flow key
        signs web/API commits across all GitHub repositories.
      '';
    };

    requireCache = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Never compile on-device: comin's nix client runs with max-jobs = 0,
        so a closure the cache lacks fails fast instead of rebuilding a
        kernel on a Pi (same guard my.deploy.autoUpgrade.requireCache uses).
        comin retries every 30 s, so a cache blip costs nothing. Leave false
        only on a host that must build locally.
      '';
    };

    localAssembly = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        With `requireCache`, build the system-assembly steps (etc, units,
        the toplevel) on the host, so CI only has to cache the packages.
        comin waits for confirmation (buildConfirmer manual) and keeps
        max-jobs = 0; comin-assemble confirms once no package is missing
        from the cache (scripts/heavy-drvs.sh) and the assembly steps are
        built. A generation waiting over 3 h sends one ntfy alert.
      '';
    };

    deployAt = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "*-*-* 04..05:00/15";
      description = ''
        systemd calendar spec at which a built generation is switched to.
        Between those times comin holds it (deployConfirmer manual);
        `comin confirmation accept --for deploy` switches at once. For a
        desktop that shouldn't change under its user. null switches as
        soon as a generation is built.
      '';
    };

    buildTimeout = lib.mkOption {
      type = lib.types.int;
      default = 1800;
      description = "Seconds before comin cancels a build (substitute-only pulls take under a minute).";
    };

    exporter = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Serve comin's Prometheus metrics on the NetBird interface.";
      };
      port = lib.mkOption {
        type = lib.types.port;
        default = 4243;
        description = "Exporter port, opened on wt0 only.";
      };
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        assertions = [
          {
            assertion = cfg.localAssembly -> cfg.requireCache;
            message = "my.deploy.comin.localAssembly only applies with requireCache.";
          }
          {
            assertion = !config.my.deploy.autoUpgrade.enable;
            message = "my.deploy.comin and my.deploy.autoUpgrade would both switch this host; enable one.";
          }
        ];

        services.comin = {
          enable = true;
          # comin's module defaults to pkgs.comin, which only its overlay adds.
          # no-link: not reported upstream yet (no nlewo/comin issue or PR yet for --uuid
          # confirmation scoping); keeps helpers from confirming a replacement generation.
          package = inputs.comin.packages.${pkgs.stdenv.hostPlatform.system}.comin.overrideAttrs (old: {
            patches = (old.patches or [ ]) ++ [ ./comin-confirm-uuid.patch ];
          });
          hostname = cfg.hostName;
          inherit (cfg) buildTimeout;
          remotes = [
            {
              name = "origin";
              inherit (cfg) url;
              poller.period = cfg.pollPeriod;
              branches = {
                main.name = cfg.branch;
                testing.name = cfg.testingBranch;
              };
            }
          ];
          gpgPublicKeyPaths = lib.mkIf cfg.verifySignatures [ "${../../pki/github-web-flow.asc}" ];
          sshAllowedSignersPath = lib.mkIf cfg.verifySignatures "${allowedSigners}";
          postDeploymentCommand = lib.getExe postDeploy;
          exporter.port = cfg.exporter.port;
        };

        # Scoped to comin's nix client, not host-wide. always-allow-substitutes:
        # nixpkgs marks system-path, etc and writeText* `allowSubstitutes = false`,
        # which max-jobs = 0 can't build locally, so every upgrade would fail.
        systemd.services.comin.environment.NIX_CONFIG = lib.mkIf cfg.requireCache ''
          max-jobs = 0
          always-allow-substitutes = true
        '';

        networking.firewall.interfaces.wt0.allowedTCPPorts = lib.mkIf cfg.exporter.enable [
          cfg.exporter.port
        ];

        # Same structured journald event autoUpgrade emits, so the Loki
        # "current generation per host" query keeps working across both.
        system.activationScripts.deployLog = lib.stringAfter [ "users" ] ''
          ${pkgs.systemd}/bin/systemd-cat -t nix-config-deploy -p info <<EOF
          event=switch host=${cfg.hostName} system=$(readlink -f "$systemConfig") flake=${cfg.url}#${cfg.branch}
          EOF
        '';
      }

      (lib.mkIf cfg.localAssembly {
        services.comin.buildConfirmer.mode = "manual";
        systemd.services.comin-assemble = {
          description = "Assemble and confirm the generation comin waits on";
          after = [ "comin.service" ];
          # Runs every 2 min, more than the default 5 starts per interval.
          unitConfig.StartLimitIntervalSec = 0;
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe assemble;
            TimeoutStartSec = cfg.buildTimeout;
          };
        };
        systemd.timers.comin-assemble = {
          wantedBy = [ "timers.target" ];
          timerConfig.OnCalendar = "*:0/2";
        };
      })

      (lib.mkIf (cfg.deployAt != null) {
        services.comin = {
          deployConfirmer.mode = "manual";
        };
        systemd.services.comin-deploy = {
          description = "Switch to the generation comin holds for deployAt";
          after = [ "comin.service" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe deployHeld;
          };
        };
        systemd.timers.comin-deploy = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = cfg.deployAt;
            # Off overnight: switch once at the next boot, like autoUpgrade did.
            Persistent = true;
          };
        };
      })

      # comin's state (last deployed commit, deployment history behind the
      # boot entries it manages) must outlive the tmpfs root.
      (lib.optionalAttrs (options.environment ? persistence) {
        environment.persistence."/nix/persist".directories = [ "/var/lib/comin" ];
      })
    ]
  );
}
