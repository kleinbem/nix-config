# Nightly agy pass over coderabbit-steward findings: picks at most one repo per
# night, triages findings against main in a fresh jj workspace, and opens one
# tested Draft PR (never merges blindly overnight).
# Host-specific: requires the live ~/Develop/github.com/kleinbem checkouts,
# YubiKey no-touch signing, and /run/secrets/cr_steward_cli_token.
{ config, pkgs, ... }:
let
  workspace = "${config.home.homeDirectory}/Develop/github.com/kleinbem";
  tokenFile = "/run/secrets/cr_steward_cli_token";

  runScript = pkgs.writeShellScript "steward-findings-nightly" ''
    set -euo pipefail

    if [ ! -r "${tokenFile}" ]; then
      echo "steward-findings: ${tokenFile} not readable; skipping" >&2
      exit 0
    fi

    TOKEN="$(cat "${tokenFile}")"
    API="https://steward.kleinbem.dev/api/v1"
    CURL="${pkgs.curl}/bin/curl"
    JQ="${pkgs.jq}/bin/jq"
    GH="${pkgs.gh}/bin/gh"

    # Prefer repos with findings Martin already marked real; fall back to new.
    pick_repo() {
      local status="$1"
      local repos
      repos=$("$CURL" -fsS "$API/findings?status=$status" \
        -H "Authorization: Bearer $TOKEN" \
        | "$JQ" -r '[.[].repo] | unique | .[]')

      for repo in $repos; do
        local name="''${repo#*/}"
        [ -d "${workspace}/$name" ] || continue
        local open_fix
        open_fix=$("$GH" pr list --repo "$repo" --state open --json headRefName \
          --jq '[.[] | select(.headRefName | startswith("fix/cr-findings-"))] | length' 2>/dev/null || echo "1")
        if [ "$open_fix" = "0" ]; then
          printf '%s\t%s\n' "$repo" "$status"
          return 0
        fi
      done
      return 1
    }

    choice=""
    if choice=$(pick_repo real); then
      :
    elif choice=$(pick_repo new); then
      :
    else
      echo "steward-findings: no eligible repo with open findings"
      exit 0
    fi

    target_repo="''${choice%%	*}"
    target_status="''${choice##*	}"
    today="$(date -u +%Y-%m-%d)"
    echo "steward-findings: selected $target_repo (priority status=$target_status)"

    prompt="Load and follow the steward-findings skill. Work ONLY on repository $target_repo (workspace dir: ''${target_repo#*/}).
    1. Fetch findings for $target_repo from https://steward.kleinbem.dev/api/v1/findings using /run/secrets/cr_steward_cli_token (prioritize status=real, then status=new; cap at 8 findings in one focused batch).
    2. Claim a fresh jj workspace (just jj::ws-new ''${target_repo#*/} cr-findings-$today) and rebase onto main@origin.
    3. Verify each finding against current main: mark false positives as false and design/product trade-offs as needs-martin via PATCH /api/v1/findings/<id>.
    4. Fix the verified real issues minimally and run the repo's real test/check suite (cargo test + clippy, nix flake check, pytest, etc.).
    5. If at least one real issue was fixed and all checks pass, push bookmark fix/cr-findings-$today and open ONE Draft PR (gh pr create --draft --label cr-review) referencing the repo's cr-findings issue and listing each finding ID addressed. Do NOT arm auto-merge."

    cd "${workspace}"
    exec agy \
      --print \
      --print-timeout 45m \
      --dangerously-skip-permissions \
      --effort medium \
      "$prompt"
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
