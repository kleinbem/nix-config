# Nightly agy pass over coderabbit-steward findings: picks at most one repo per
# night (preferring status=real, falling back to status=new), triages findings
# against main in a fresh jj workspace, and opens one tested PR (ready with
# cr-review + --auto --squash by default; --draft for high-blast-radius repos).
# Host-specific: requires the live ~/Develop/github.com/kleinbem checkouts,
# YubiKey no-touch signing, and /run/secrets/cr_steward_cli_token.
{
  config,
  inputs,
  pkgs,
  ...
}:
let
  workspace = "${config.home.homeDirectory}/Develop/github.com/kleinbem";
  tokenFile = "/run/secrets/cr_steward_cli_token";
  # The same package the steward container runs (nix-presets' input).
  crSteward =
    pkgs.lib.getExe
      inputs.nix-presets.inputs.coderabbit-steward.packages.${pkgs.stdenv.hostPlatform.system}.default;

  runScript = pkgs.writeShellScript "steward-findings-nightly" ''
    set -euo pipefail

    if [ ! -r "${tokenFile}" ]; then
      echo "steward-findings: ${tokenFile} not readable; skipping" >&2
      exit 0
    fi

    export CR_STEWARD_URL="https://steward.kleinbem.dev"
    export CR_STEWARD_API_TOKEN_FILE="${tokenFile}"
    GH="${pkgs.gh}/bin/gh"

    # Fail loudly on steward or gh errors instead of exiting 0.
    target_repo=""
    target_status=""
    for status in real new; do
      repos=$(${crSteward} repos --with-findings "$status")

      for repo in $repos; do
        name="''${repo#*/}"
        [ -d "${workspace}/$name" ] || continue
        open_fix=$("$GH" api --paginate --slurp "repos/$repo/pulls?state=open&per_page=100" \
          --jq '[.[][] | select(.head.ref | startswith("fix/cr-findings-"))] | length')
        if [ "$open_fix" = "0" ]; then
          target_repo="$repo"
          target_status="$status"
          break 2
        fi
      done
    done

    if [ -z "$target_repo" ]; then
      echo "steward-findings: no eligible repo with real or new findings"
      exit 0
    fi

    today="$(date -u +%Y-%m-%d)"
    echo "steward-findings: selected $target_repo (priority status=$target_status)"

    prompt="Load and follow the steward-findings skill. Work ONLY on repository $target_repo (workspace dir: ''${target_repo#*/}).
    1. Fetch findings for $target_repo from https://steward.kleinbem.dev/api/v1/findings?repo=$target_repo&status=$target_status using /run/secrets/cr_steward_cli_token (cap at 8 findings in one focused batch).
    2. Claim a fresh jj workspace (just jj::ws-new ''${target_repo#*/} cr-findings-$today) and rebase onto main@origin.
    3. Verify each finding against current main: mark false positives as false, ambiguous design trade-offs as needs-martin, and genuine bugs as real via PATCH /api/v1/findings/<id>.
    4. Fix the verified real issues minimally and run the repo's real test/check suite (cargo test + clippy, nix flake check, pytest, etc.).
    5. If at least one real issue was fixed and all checks pass, push bookmark fix/cr-findings-$today and open ONE PR referencing the repo's cr-findings issue and listing each finding ID addressed:
       - Pass --label cr-review only on public repos (when the cr-review label exists).
       - For nix-config, nix-presets, github-config, or changes touching auth, firewall, secrets, or data deletion: open with --draft and do NOT arm auto-merge.
       - Otherwise: open ready and arm gh pr merge <pr-url> --auto --squash (or fix/cr-findings-$today; never omit the PR target on detached jj HEAD)."

    cd "${workspace}"
    exec agy \
      --print-timeout 45m \
      --dangerously-skip-permissions \
      --effort medium \
      --print "$prompt"
  '';
in
{
  systemd.user.services.steward-findings = {
    Unit.Description = "Nightly agy triage and draft fix PR for coderabbit-steward findings";
    Service = {
      Type = "oneshot";
      WorkingDirectory = workspace;
      ExecStart = "${runScript}";
      TimeoutStartSec = "55min";
      Nice = 10;
      Environment = [
        "PATH=/etc/profiles/per-user/martin/bin:/run/current-system/sw/bin:${config.home.homeDirectory}/.local/bin"
      ];
    };
  };

  systemd.user.timers.steward-findings = {
    Unit.Description = "Run nightly coderabbit-steward findings worker";
    Timer = {
      OnCalendar = "*-*-* 03:00:00";
      RandomizedDelaySec = "15min";
      Persistent = false;
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
