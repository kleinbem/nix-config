# Weekly read-only agy housekeeping full pass over active application repos:
# runs code-metrics, upkeep-scout, doc-path/arch-name checks, and ui-values
# (where applicable), deduplicates against existing issues, and files up to 10
# bounded `housekeeping` GitHub issues per repo without committing or pushing.
# Host-specific: requires the live ~/Develop/github.com/kleinbem checkouts.
{
  config,
  pkgs,
  ...
}:
let
  workspace = "${config.home.homeDirectory}/Develop/github.com/kleinbem";
  repos = [
    "kleinbem/layerstream-plugin"
    "kleinbem-dev/revue"
    "kleinbem/kleinbem-site"
  ];

  runScript = pkgs.writeShellScript "fleet-housekeeping-weekly" ''
    set -euo pipefail

    logdir="$HOME/.cache/fleet-housekeeping"
    mkdir -p "$logdir"
    today="$(date -u +%Y-%m-%d)"
    rc=0

    for repo in ${pkgs.lib.escapeShellArgs repos}; do
      name="''${repo#*/}"
      dir="${workspace}/$name"
      if [ ! -d "$dir" ]; then
        echo "fleet-housekeeping: $dir not found; skipping $repo" >&2
        continue
      fi

      log="$logdir/$today-$name.log"
      echo "fleet-housekeeping: scanning $repo -> $log"

      prompt="Load and follow the fleet-housekeeping skill in FULL PASS mode (including references/full-pass.md). Work ONLY on repository $repo (local checkout: $dir).
      1. STRICTLY READ-ONLY: do not commit, push, open PRs, merge, or delete branches. (If verifying a stale suppression requires a throwaway jj workspace, forget and delete it before finishing.)
      2. Run the deterministic scouts from $dir: code-metrics.py all, upkeep-scout.sh, check-doc-paths.sh AGENTS.md, check-arch-names.py docs/architecture.md (if present), and ui-values.sh (if the repo has a web UI).
      3. Deduplicate against open and closed GitHub issues on $repo (--label housekeeping --state all).
      4. File up to 10 bounded, single-PR GitHub issues labeled housekeeping (create the label if missing). State whether each is auto-merge eligible or needs review. NEVER add the automerge label.
      5. Never file a public issue for an exploitable security vulnerability or private detail; include security findings only in your summary output."

      if ! (cd "$dir" && agy \
        --print-timeout 25m \
        --dangerously-skip-permissions \
        --effort medium \
        --print "$prompt") >"$log" 2>&1; then
        echo "fleet-housekeeping: $repo failed (see $log)" >&2
        rc=1
      else
        echo "fleet-housekeeping: $repo completed ($log)"
      fi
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
      TimeoutStartSec = "80min";
      Nice = 15;
      Environment = [
        "PATH=/etc/profiles/per-user/martin/bin:/run/current-system/sw/bin:${config.home.homeDirectory}/.local/bin"
      ];
    };
  };

  systemd.user.timers.fleet-housekeeping = {
    Unit.Description = "Run weekly read-only fleet-housekeeping pass";
    Timer = {
      # Sunday 06:00, after nightly-vm-checks, steward-findings (03:00),
      # pr-shepherd (04:30), and comin's deploy window (04:00-05:45).
      OnCalendar = "Sun *-*-* 06:00:00";
      RandomizedDelaySec = "15min";
      Persistent = false;
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
