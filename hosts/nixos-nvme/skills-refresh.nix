# Monthly refresh of the contribution skills in kleinbem/skills: runs the repo's
# own scripts/refresh-skills.sh (prompt, scoped token, throwaway clone, one
# auto-merging PR). Replaces the Claude cloud routine (tracking: kleinbem/skills#30).
# Host-specific: needs /run/secrets/skills_refresh_token and Martin's claude login.
{
  config,
  inputs,
  pkgs,
  ...
}:
let
  tokenFile = "/run/secrets/skills_refresh_token";

  # Run the script from the locked flake input, not the working checkout: what runs
  # unattended with the write token changes only through a reviewed lock bump.
  runScript = pkgs.writeShellScript "skills-refresh-monthly" ''
    set -euo pipefail
    if [ ! -r "${tokenFile}" ]; then
      echo "skills-refresh: ${tokenFile} not readable; skipping" >&2
      exit 0
    fi
    exec ${pkgs.bash}/bin/bash "${inputs.kleinbem-skills}/scripts/refresh-skills.sh"
  '';
in
{
  systemd.user.services.skills-refresh = {
    Unit.Description = "Monthly refresh of the kleinbem/skills contribution skills";
    Service = {
      Type = "oneshot";
      ExecStart = "${runScript}";
      # About 70 skills, each rereading upstream sources and PR history.
      TimeoutStartSec = "3h";
      Nice = 10;
      Environment = [
        "PATH=/etc/profiles/per-user/martin/bin:/run/current-system/sw/bin:${config.home.homeDirectory}/.local/bin"
      ];
    };
  };

  systemd.user.timers.skills-refresh = {
    Unit.Description = "Run the monthly kleinbem/skills refresh";
    Timer = {
      # 1st of the month, after pr-shepherd (06:00) and clear of the 03:00 jobs.
      OnCalendar = "*-*-01 07:00:00";
      RandomizedDelaySec = "15min";
      # A month is long: catch up after a boot if the PC was off on the 1st.
      Persistent = true;
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
