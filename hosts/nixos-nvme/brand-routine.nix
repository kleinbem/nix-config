# Weekly brand routine: launch drafts, profile drift, CV, one ntfy digest.
# The logic is kleinbem-site's scripts/brand_routine.py; which steps run is set
# in Brand Studio (https://www.kleinbem.dev/studio). It files drafts and cannot
# approve or post them. Off until the agent token, minted by nix's
# tools/tf-apply.sh, is in this host's sops file too.
# Host-specific: needs martin's Claude login and Google Drive mount.
{
  config,
  lib,
  pkgs,
  secretFile,
  ...
}:

let
  tokenKey = "kleinbem_site_studio_agent_token";
  hostSops = secretFile "nix/per-host/nixos-nvme.yaml";
  hasToken =
    builtins.pathExists hostSops && lib.hasInfix "\n${tokenKey}:" ("\n" + builtins.readFile hostSops);

  inherit (config.sops) secrets;
  # The topic and its token are optional: without them the digest is only logged.
  ntfyArgs =
    lib.optionals (secrets ? ntfy_agents_topic) [
      "--ntfy-topic-file"
      secrets.ntfy_agents_topic.path
    ]
    ++ lib.optionals (secrets ? ntfy_agents_token) [
      "--ntfy-token-file"
      secrets.ntfy_agents_token.path
    ];

  routine = pkgs.writeShellApplication {
    name = "brand-routine";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.git
      pkgs.nodejs
      pkgs.poppler-utils
      pkgs.python3
    ];
    text = ''
      # A fresh clone of main: martin's checkout may hold unfinished work.
      src=$(mktemp -d)
      trap 'rm -rf "$src"' EXIT
      git clone --quiet --depth 1 https://github.com/kleinbem/kleinbem-site "$src"
      python3 "$src/scripts/brand_routine.py" \
        --token-file ${lib.escapeShellArg secrets.${tokenKey}.path} \
        ${lib.escapeShellArgs ntfyArgs} "$@"
    '';
  };
in
lib.mkIf hasToken {
  sops.secrets.${tokenKey} = {
    sopsFile = hostSops;
    owner = config.my.username;
    mode = "0400";
  };

  home-manager.users.${config.my.username} = {
    # On PATH for `brand-routine --dry-run`.
    home.packages = [ routine ];

    systemd.user.services.brand-routine = {
      Unit.Description = "Weekly brand routine (drafts, profile drift, CV, digest)";
      Service = {
        Type = "oneshot";
        ExecStart = lib.getExe routine;
        TimeoutStartSec = "45min";
        Nice = 15;
        # claude, soffice and magick come from the profiles.
        Environment = [
          "PATH=/etc/profiles/per-user/${config.my.username}/bin:/run/current-system/sw/bin"
        ];
      };
    };

    systemd.user.timers.brand-routine = {
      Unit.Description = "Run the brand routine on Mondays";
      Timer = {
        # An hour after kleinbem-site's weekly profile sync (08:00 UTC).
        OnCalendar = "Mon *-*-* 09:00:00 UTC";
        RandomizedDelaySec = "10min";
        Persistent = true;
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };
}
