# Weekly read-only agy housekeeping full pass over active application repos:
# fetches origin and scouts an ephemeral jj workspace pinned to main@origin
# (never touching or reading stale primary checkouts), runs code-metrics,
# upkeep-scout, doc-path/arch-name checks, and ui-values (where applicable),
# deduplicates against existing issues, and files up to 10 bounded
# `housekeeping` GitHub issues per repo without committing or pushing.
# Host-specific: requires the live ~/Develop/github.com/kleinbem checkouts.
{
  config,
  pkgs,
  ...
}:
let
  workspace = "${config.home.homeDirectory}/Develop/github.com/kleinbem";
  repos = [
    "kleinbem/web-config"
    "kleinbem/kleinbem-site"
    "kleinbem-dev/foyer"
    "kleinbem-dev/attic-ui"
    "kleinbem-dev/meet-cue"
    "kleinbem-dev/coderabbit-steward"
    "kleinbem-dev/revue"
    "kleinbem-dev/cadre"
    "kleinbem-dev/nix-detour"
    "kleinbem-dev/nix-surveyor"
    "kleinbem-dev/nix-gantry"
    "kleinbem/mesh-dev-plugin"
    "kleinbem/mesh-distill-plugin"
    "kleinbem/layerstream-plugin"
    "kleinbem/hf-bench"
    "kleinbem/chrome-open-in-app"
    "kleinbem/jj-toolbox"
    "kleinbem/nix-toolbox"
    "kleinbem/kleinbem"
    "kleinbem/actions"
    "kleinbem/skills"
    "kleinbem/nix-omarchy"
    "kleinbem/nix-packages"
    "kleinbem/nix-presets"
    "kleinbem/nix-config"
    "kleinbem/openwrt-builder"
    "kleinbem/android-config"
    "kleinbem/mesh-llm-gpu"
    "kleinbem/aur-packages"
  ];

  runScript = pkgs.writeShellScript "fleet-housekeeping-weekly" ''
    set -euo pipefail

    JJ="${pkgs.jujutsu}/bin/jj"
    logdir="$HOME/.cache/fleet-housekeeping"
    mkdir -p "$logdir"
    today="$(date -u +%Y-%m-%d)"
    rc=0

    active_repo_dir=""
    active_ws_name=""
    active_ws_dir=""

    cleanup_ws() {
      if [ -n "$active_repo_dir" ] && [ -n "$active_ws_name" ]; then
        "$JJ" --no-pager -R "$active_repo_dir" workspace forget "$active_ws_name" >/dev/null 2>&1 || true
      fi
      if [ -n "$active_ws_dir" ] && [ -d "$active_ws_dir" ]; then
        rm -rf "$active_ws_dir" || true
      fi
      active_repo_dir=""
      active_ws_name=""
      active_ws_dir=""
    }
    trap cleanup_ws EXIT
    trap 'cleanup_ws; trap - INT; kill -INT $$' INT
    trap 'cleanup_ws; trap - TERM; kill -TERM $$' TERM

    for repo in ${pkgs.lib.escapeShellArgs repos}; do
      name="''${repo#*/}"
      dir="${workspace}/$name"
      if [ ! -d "$dir" ]; then
        echo "fleet-housekeeping: $dir not found; skipping $repo" >&2
        continue
      fi

      log="$logdir/$today-$name.log"
      echo "fleet-housekeeping: fetching and scanning $repo@main -> $log"

      if ! "$JJ" --no-pager -R "$dir" git fetch >"$log" 2>&1; then
        echo "fleet-housekeeping: git fetch failed for $repo (see $log)" >&2
        rc=1
        continue
      fi

      ws_name="hk-scan-$$-$name"
      ws_dir="$(mktemp -d -t "fleet-hk-$name.XXXXXX")"
      active_repo_dir="$dir"
      active_ws_name="$ws_name"
      active_ws_dir="$ws_dir"

      if ! "$JJ" --no-pager -R "$dir" workspace add "$ws_dir" --name "$ws_name" -r "main@origin" >>"$log" 2>&1; then
        echo "fleet-housekeeping: failed creating ephemeral workspace for $repo (see $log)" >&2
        cleanup_ws
        rc=1
        continue
      fi

      prompt="Load and follow the fleet-housekeeping skill in FULL PASS mode (including references/full-pass.md). Work ONLY on repository $repo inside this clean read-only checkout pinned to main@origin: $ws_dir.
      1. STRICTLY READ-ONLY: do not commit, push, open PRs, merge, or delete branches. (Pass -R $repo to gh commands since ephemeral jj workspaces have no .git directory.)
      2. Run the deterministic scouts from $ws_dir: code-metrics.py all, upkeep-scout.sh, check-doc-paths.sh AGENTS.md, check-arch-names.py docs/architecture.md (if present), and ui-values.sh (if the repo has a web UI).
      3. Deduplicate against open and closed GitHub issues on $repo (gh issue list -R $repo --label housekeeping --state all).
      4. File up to 10 bounded, single-PR GitHub issues labeled housekeeping. State whether each is auto-merge eligible or needs review (respecting the repo's AGENTS.md Protected paths). NEVER add the automerge label.
      5. Never file a public issue for an exploitable security vulnerability or private detail; include security findings only in your summary output."

      if ! (cd "$ws_dir" && agy \
        --print-timeout 18m \
        --dangerously-skip-permissions \
        --effort medium \
        --print "$prompt") >>"$log" 2>&1; then
        echo "fleet-housekeeping: $repo failed (see $log)" >&2
        rc=1
      else
        echo "fleet-housekeeping: $repo completed ($log)"
      fi

      cleanup_ws
    done

    exit "$rc"
  '';
in
{
  systemd.user.services.fleet-housekeeping = {
    Unit.Description = "Weekly read-only agy housekeeping full pass for active app repos";
    Service = {
      Type = "oneshot";
      WorkingDirectory = workspace;
      ExecStart = "${runScript}";
      TimeoutStartSec = "540min";
      Nice = 15;
      Environment = [
        "PATH=/etc/profiles/per-user/martin/bin:/run/current-system/sw/bin:${config.home.homeDirectory}/.local/bin"
      ];
    };
  };

  systemd.user.timers.fleet-housekeeping = {
    Unit.Description = "Run weekly read-only fleet-housekeeping pass";
    Timer = {
      # Sunday 07:00, after nightly-vm-checks, steward-findings (03:00),
      # comin's deploy window (04:00-05:45), and pr-shepherd (06:00).
      OnCalendar = "Sun *-*-* 07:00:00";
      RandomizedDelaySec = "15min";
      Persistent = false;
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
