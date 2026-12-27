{ inputs, self, ... }:
{
  perSystem =
    {
      config,
      lib,
      system,
      ...
    }:
    {
      # ---------------------------------------------------------
      # 1. The Agentic Development Shell
      # ---------------------------------------------------------
      formatter = inputs.nix-devshells.formatter.${system};

      # x86 only: the override misses the cache, and on aarch64 that means
      # building devenv's Rust chain from source. ARM hosts have no dev shells.
      devShells = lib.optionalAttrs (system == "x86_64-linux") {
        default = inputs.nix-devshells.devShells.${system}.default.overrideAttrs (old: {
          shellHook = ''
            ${old.shellHook or ""}
            ${config.checks.pre-commit-check.shellHook}
          '';
        });
      };

      # ---------------------------------------------------------
      # 3. Topology (Auto-generated network diagrams)
      # ---------------------------------------------------------
      topology.modules = [
        ../../topology.nix
        { inherit (self) nixosConfigurations; }
      ];

      # ---------------------------------------------------------
      # 4. Checks & Verifications
      # ---------------------------------------------------------
      checks =
        let
          # Filter hosts that match the current system (excluding non-bootable helpers)
          systemHosts = lib.filterAttrs (
            name: host:
            !(lib.hasPrefix "container-factory" name) && host.pkgs.stdenv.hostPlatform.system == system
          ) self.nixosConfigurations;

          # Create a check derivation for each matching host
          hostChecks = lib.mapAttrs' (
            name: host: lib.nameValuePair "host-${name}" host.config.system.build.toplevel
          ) systemHosts;

          # Host and factory settings of every deployed container build the
          # same closure (nix-gantry's lib.containerParity). One check per host:
          # each evaluates its containers twice, and all of them in one
          # evaluation don't fit a CI runner's memory. Not policy-* checks for
          # the same reason: too slow for ci.yml.
          parityChecks =
            let
              policy = import ../../lib/policy/common.nix { inherit lib; };
              factoryName = if system == "x86_64-linux" then "container-factory" else "container-factory-aarch64";
            in
            lib.mapAttrs'
              (
                name: host:
                lib.nameValuePair "container-parity-${name}" (
                  policy.mkCheck inputs.nixpkgs.legacyPackages.${system} "container-parity-${name}" (
                    inputs.nix-gantry.lib.containerParity.check {
                      hosts.${name} = host;
                      factory = self.nixosConfigurations.${factoryName};
                      optionPath = [
                        "my"
                        "containers"
                      ];
                      realNames = import ../../hosts/container-factory/real-names.nix;
                      known = import ../../hosts/container-factory/known-mismatches.nix;
                    }
                  )
                )
              )
              (
                lib.filterAttrs (
                  _: host: host.config.services.nix-gantry.updater.containers or [ ] != [ ]
                ) systemHosts
              );

          # No host-phone check: nix-on-droid pins proot-static as a bare store
          # path, which pure eval rejects. It builds on-device only
          # (nixOnDroidConfigurations.phone).

        in
        {
          pre-commit-check = inputs.git-hooks.lib.${system}.run {
            src = ../../.;
            # Rewritten by Nix App Center in its own layout, so no hook runs on
            # them. no-link: generated output, not a bug.
            excludes = [ "^nix-app-center-(home|system)\\.nix$" ];
            hooks = {
              nixfmt.enable = true;
              statix.enable = true;
              deadnix.enable = true;
              semgrep = {
                enable = true;
                package = inputs.nixpkgs-stable.legacyPackages.${system}.semgrep;
                entry = "env SSL_CERT_FILE=${
                  inputs.nixpkgs.legacyPackages.${system}.cacert
                }/etc/ssl/certs/ca-bundle.crt SEMGREP_ENABLE_VERSION_CHECK=0 ${
                  inputs.nixpkgs-stable.legacyPackages.${system}.semgrep
                }/bin/semgrep scan --config .semgrep/ --metrics=off --disable-version-check --error";
              };
            };
          };

          # flake.lock must never pin a local file:// input; local OVERRIDES
          # evals dirty the lock. A flake check rather than a pre-commit hook,
          # so it runs on every PR, not only ones touching the lock.
          flake-lock-no-file-url =
            inputs.nixpkgs.legacyPackages.${system}.runCommand "flake-lock-no-file-url" { }
              ''
                if grep -n 'file://' ${../../flake.lock}; then
                  echo "ERROR: flake.lock pins local file:// inputs (lines above) — non-reproducible." >&2
                  echo "Fix: re-resolve the sibling to github (nix flake update <sib>, same rev) and" >&2
                  echo "restore its inputs.<sib>.follows dedup in flake.nix, then re-lock." >&2
                  exit 1
                fi
                touch "$out"
              '';

          # Packages from our open nixpkgs PRs (nix-packages' nixpkgs-prs.json)
          # that hosts install, built from each host's own pkgs, so a breaking
          # update stops in its PR and the builds reach Attic before promote.
          # orin-nano is left out: CI never builds its jetpack closure.
          nixpkgs-prs =
            let
              registry = lib.importJSON "${inputs.nix-packages}/nixpkgs-prs.json";
              entries = lib.attrValues registry;
              prAttrs = lib.concatMap (entry: entry.attrs) entries;
              prServices = lib.concatMap (entry: lib.attrNames (entry.modules or { })) entries;

              resolveAttr = pkgs: attr: lib.attrByPath (lib.splitString "." attr) null pkgs;

              installed =
                host:
                let
                  inherit (host) config pkgs;
                  userPackages = lib.concatMap (u: u.packages or [ ]) (lib.attrValues (config.users.users or { }));
                  hmPackages = lib.concatMap (u: u.home.packages or [ ]) (
                    lib.attrValues (config.home-manager.users or { })
                  );
                  outPaths =
                    map (p: p.outPath or "") (config.environment.systemPackages ++ userPackages ++ hmPackages)
                    ++ lib.concatMap (
                      name: lib.optional (config.services.${name}.enable or false) config.services.${name}.package.outPath
                    ) prServices;
                in
                # tryEval: a package no host installs may not even evaluate
                # with the fleet's nixpkgs; the hosts that install one fail
                # their own eval in that case.
                lib.filter (
                  attr:
                  let
                    pkg = resolveAttr pkgs attr;
                    outPath = builtins.tryEval (if pkg == null then "" else pkg.outPath or "");
                  in
                  outPath.success && outPath.value != "" && lib.elem outPath.value outPaths
                ) prAttrs;

              builtHosts = lib.filterAttrs (name: _: name != "orin-nano") systemHosts;
            in
            inputs.nixpkgs.legacyPackages.${system}.linkFarm "nixpkgs-prs" (
              lib.concatLists (
                lib.mapAttrsToList (
                  hostName: host:
                  map (attr: {
                    name = "${hostName}-${lib.replaceStrings [ "." ] [ "-" ] attr}";
                    path = resolveAttr host.pkgs attr;
                  }) (installed host)
                ) builtHosts
              )
            );

          code-server-test = import ../../tests/code-server.nix {
            pkgs = inputs.nixpkgs.legacyPackages.${system};
            inherit inputs;
          };

          caddy-test = import ../../tests/caddy.nix {
            pkgs = inputs.nixpkgs.legacyPackages.${system};
            inherit inputs;
          };

          mobile-link-test = import ../../tests/mobile-link.nix {
            pkgs = inputs.nixpkgs.legacyPackages.${system};
            inherit inputs self;
          };

          recovery-test = import ../../tests/recovery.nix {
            pkgs = inputs.nixpkgs.legacyPackages.${system};
            inherit inputs;
          };
        }
        // hostChecks
        // parityChecks
        # Reads every host regardless of system, like the policy checks.
        // lib.optionalAttrs (system == "x86_64-linux") {
          # Foyer drops what it can't parse without a word; its own checker
          # fails here instead.
          foyer-config =
            let
              pkgs = inputs.nixpkgs.legacyPackages.${system};
              # The text, not core-pi's file: that is an aarch64 derivation.
              json = pkgs.writeText "foyer-config.json" self.nixosConfigurations.core-pi.config.system.build.foyerConfig.text;
            in
            pkgs.runCommand "foyer-config-check"
              { nativeBuildInputs = [ inputs.nix-presets.inputs.foyer.packages.${system}.foyer-check-config ]; }
              ''
                foyer-check-config ${json} > $out
              '';

          container-parity-known =
            (import ../../lib/policy/common.nix { inherit lib; }).mkCheck
              inputs.nixpkgs.legacyPackages.${system}
              "container-parity-known"
              (
                inputs.nix-gantry.lib.containerParity.staleKnown {
                  hosts = self.nixosConfigurations;
                  known = import ../../hosts/container-factory/known-mismatches.nix;
                }
              );

          script-tests =
            let
              pkgs = inputs.nixpkgs.legacyPackages.${system};
            in
            pkgs.runCommand "script-tests"
              {
                nativeBuildInputs = [
                  self.legacyPackages.${system}.agent-python
                  pkgs.ruff
                  pkgs.go
                ];
              }
              ''
                cd ${../..}
                python3 -m pytest -o cache_dir="$TMPDIR/pytest" ./scripts/tests/
                RUFF_CACHE_DIR="$TMPDIR/ruff" ruff check ./scripts/
                (cd scripts/gen-ansible-inventory && GOCACHE="$TMPDIR/go" go test ./...)
                nix-surveyor lint
                touch "$out"
              '';
        };
    };
}
