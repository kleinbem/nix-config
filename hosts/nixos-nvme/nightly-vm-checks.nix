# Nightly `nix flake check` of repos whose NixOS VM tests GitHub CI skips (its
# runners have no reliable KVM). Runs on main of the remote flake, never on a
# checkout. A failure opens or updates one issue in that repo; a pass closes it.
# Host-specific: needs KVM (system-features nixos-test, kvm) and gh auth.
{ config, pkgs, ... }:
let
  repos = [ "kleinbem/nix-omarchy" ];
  issueTitle = "Nightly VM checks failing";
  # Skip the night instead of pushing a busy desktop into swap.
  maxSwapUsedPct = 50;
  # A source host being down is not the repo's fault: retry once.
  downloadErrors = "cannot download source from any mirror|returned error: 5[0-9][0-9]|Could not resolve host";

  path = pkgs.lib.makeBinPath [
    pkgs.gh
    pkgs.jq
    pkgs.coreutils
    pkgs.gnugrep
    pkgs.gawk
    pkgs.util-linux
  ];

  script = pkgs.writeShellScript "nightly-vm-checks" ''
    set -uo pipefail
    export PATH=${path}:$PATH
    swap=$(free | awk '/^Swap:/ { print ($2 ? int($3 * 100 / $2) : 0) }')
    if [ "$swap" -ge ${toString maxSwapUsedPct} ]; then
      echo "nightly-vm-checks: swap ''${swap}% used; skipping tonight" >&2
      exit 0
    fi
    logdir=$HOME/.cache/nightly-vm-checks
    mkdir -p "$logdir"
    # shellcheck disable=SC2043 # one repo today; the list grows
    for repo in ${pkgs.lib.escapeShellArgs repos}; do
      rev=$(gh api "repos/$repo/commits/main" --jq .sha) || continue
      log=$logdir/''${repo//\//-}.log
      echo "nightly-vm-checks: $repo@''${rev:0:12}"
      # nix-daemon already builds at idle CPU priority on this host.
      status=fail
      for attempt in 1 2; do
        if nix flake check -L --keep-going "github:$repo/$rev" >"$log" 2>&1; then
          status=pass
          break
        fi
        grep -qE '${downloadErrors}' "$log" || { status=fail; break; }
        status=download
        [ "$attempt" = 2 ] || {
          echo "nightly-vm-checks: $repo hit a download error; retrying in 10 min" >&2
          sleep 600
        }
      done
      if [ "$status" = download ]; then
        echo "nightly-vm-checks: $repo still hits download errors; not reporting. Log in $log" >&2
        continue
      fi
      # A failed lookup reads as "no issue": a duplicate on a red night, a stale one on green.
      if ! issue=$(gh issue list -R "$repo" --state open --limit 200 --json number,title \
        --jq '[.[] | select(.title == "${issueTitle}")][0].number // empty'); then
        echo "nightly-vm-checks: $repo: gh issue list failed; not reporting" >&2
        continue
      fi
      if [ "$status" = pass ]; then
        echo "nightly-vm-checks: $repo passed"
        [ -z "$issue" ] || gh issue close "$issue" -R "$repo" \
          --comment "Passed on $rev." >/dev/null
        continue
      fi
      echo "nightly-vm-checks: $repo FAILED; log in $log" >&2
      body=$(mktemp)
      {
        echo "\`nix flake check\` (VM tests included) failed on nixos-nvme for main at $rev."
        echo "Full log on nixos-nvme: \`$log\`. Last lines:"
        echo
        echo '```'
        grep -vE '^\s*$' "$log" | tail -n 40
        echo '```'
      } >"$body"
      if [ -n "$issue" ]; then
        gh issue comment "$issue" -R "$repo" --body-file "$body" >/dev/null
      else
        gh issue create -R "$repo" --title "${issueTitle}" --body-file "$body" >/dev/null
      fi
      rm -f "$body"
    done
  '';
in
{
  systemd.user = {
    services.nightly-vm-checks = {
      Unit.Description = "Nightly nix flake check (VM tests) of repos GitHub CI can't run";
      Service = {
        Type = "oneshot";
        ExecStart = "${script}";
        TimeoutStartSec = "3h";
        Nice = 19;
        IOSchedulingClass = "idle";
        Environment = [
          "PATH=/etc/profiles/per-user/martin/bin:/run/current-system/sw/bin:${config.home.homeDirectory}/.local/bin"
        ];
      };
    };

    # Before steward-findings (03:00) and pr-shepherd (04:30).
    timers.nightly-vm-checks = {
      Unit.Description = "Run the nightly VM checks";
      Timer = {
        OnCalendar = "*-*-* 01:30:00";
        RandomizedDelaySec = "10min";
        Persistent = false;
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };
}
