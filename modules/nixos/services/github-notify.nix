{
  config,
  lib,
  options,
  pkgs,
  myInventory,
  ...
}:
let
  cfg = config.my.services.githubNotify;
  stateDir = "/var/lib/github-notify";

  notify = pkgs.writeShellApplication {
    name = "github-notify";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.jq
    ];
    text = ''
      # Tokens go to curl as header files on a file descriptor, never in argv
      # (/proc/*/cmdline is world-readable).
      gh_header() { printf 'Authorization: Bearer %s\n' "$(cat ${lib.escapeShellArg cfg.githubTokenFile})"; }
      ntfy_header() {
        if [ -r ${lib.escapeShellArg (toString cfg.ntfy.tokenFile)} ]; then
          printf 'Authorization: Bearer %s\n' "$(cat ${lib.escapeShellArg (toString cfg.ntfy.tokenFile)})"
        fi
      }
      topic=$(cat ${lib.escapeShellArg cfg.ntfy.topicFile})

      gh() {
        curl -fsS --max-time 30 -H @<(gh_header) \
          -H "Accept: application/vnd.github+json" \
          -H "X-GitHub-Api-Version: 2022-11-28" "$@"
      }

      # First run (or lost state): look back one poll window only, so a fresh
      # start doesn't replay the whole unread inbox.
      state=''${STATE_DIRECTORY:-${stateDir}}/since
      since=$(cat "$state" 2>/dev/null || date -u -d '-10 minutes' +%Y-%m-%dT%H:%M:%SZ)
      now=$(date -u +%Y-%m-%dT%H:%M:%SZ)

      # Every page of unread threads updated since the last poll. Files, not
      # variables in jq's argv: a busy inbox exceeds the argument size limit.
      pages=$(mktemp -d)
      trap 'rm -rf "$pages"' EXIT
      # A failed request must stop the run (errexit), not end the loop early.
      page=1
      while :; do
        gh "https://api.github.com/notifications?since=$since&per_page=50&page=$page" >"$pages/$page.json"
        [ "$(jq length "$pages/$page.json")" -eq 50 ] || break
        page=$((page + 1))
      done

      # Oldest first.
      jq -c --argjson quiet ${lib.escapeShellArg (builtins.toJSON cfg.quietOwners)} \
          --argjson quietReasons ${lib.escapeShellArg (builtins.toJSON cfg.quietOwnerReasons)} \
          --argjson reasons ${lib.escapeShellArg (builtins.toJSON cfg.reasons)} '
          sort_by(.updated_at)[]
          | select(
              if (.repository.owner.login | IN($quiet[])) then (.reason | IN($quietReasons[]))
              else (.reason | IN($reasons[])) end)' <(jq -s add "$pages"/*.json) \
        | while read -r n; do
            repo=$(jq -r '.repository.full_name' <<<"$n")
            title=$(jq -r '.subject.title' <<<"$n")
            reason=$(jq -r '.reason' <<<"$n")
            # Link to the latest comment when there is one, else the PR/issue.
            api=$(jq -r '.subject.latest_comment_url // .subject.url // empty' <<<"$n")
            # CI notifications carry no subject URL; the Actions page is closest.
            click=https://github.com/$repo
            [ "$(jq -r '.subject.type' <<<"$n")" != CheckSuite ] || click=https://github.com/$repo/actions
            if [ -n "$api" ]; then
              click=$(gh "$api" | jq -r '.html_url // empty') || true
              [ -n "$click" ] || click=https://github.com/$repo
            fi
            case "$reason" in
              review_requested | assign | security_alert) prio=high ;;
              mention | team_mention) prio=high ;;
              *) prio=default ;;
            esac
            # The URL goes in the body too, so it shows and can be copied.
            # --data-raw: titles come from outsiders, and a leading @ would
            # make curl send a local file.
            curl -fsS --max-time 15 -H @<(ntfy_header) \
              -H "Title: $repo" -H "Priority: $prio" -H "Tags: $reason" \
              -H "Click: $click" -H "Actions: view, Open, $click" \
              --data-raw "$title ($reason)"$'\n'"$click" \
              ${lib.escapeShellArg cfg.ntfy.url}/"$topic" >/dev/null
          done

      # Advance only after every message went out; a failed run retries the
      # same window next time.
      printf '%s\n' "$now" >"$state"
    '';
  };
in
{
  options.my.services.githubNotify = {
    enable = lib.mkEnableOption "forwarding of GitHub notifications to ntfy";

    githubTokenFile = lib.mkOption {
      type = lib.types.str;
      description = ''
        File with a classic GitHub token that has only the `notifications`
        scope. Fine-grained tokens and GitHub App tokens can't read
        notifications.
      '';
    };

    ntfy = {
      url = lib.mkOption {
        type = lib.types.str;
        default = "https://${myInventory.network.nodes.ntfy.domain}";
      };
      topicFile = lib.mkOption {
        type = lib.types.str;
        description = "File holding the ntfy topic (a secret).";
      };
      tokenFile = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "File with an ntfy access token that may write the topic.";
      };
    };

    reasons = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "review_requested"
        "assign"
        "security_alert"
        "mention"
        "team_mention"
        "author"
        "comment"
        "state_change"
      ];
      description = "Notification reasons forwarded for repositories of other owners (upstream work).";
    };

    quietOwners = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "kleinbem"
        "kleinbem-dev"
      ];
      description = ''
        Owners whose repositories only forward `quietOwnerReasons`. On our own
        repos, author and mention notifications are mostly bots (CodeRabbit,
        Dependabot) on agent-opened PRs.
      '';
    };

    quietOwnerReasons = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "review_requested"
        "assign"
        "security_alert"
      ];
    };

    interval = lib.mkOption {
      type = lib.types.str;
      default = "5min";
      description = "Poll interval (systemd time span).";
    };
  };

  config = lib.mkIf cfg.enable (
    {
      assertions = [
        {
          assertion = cfg.ntfy.tokenFile == null || lib.hasPrefix "https://" cfg.ntfy.url;
          message = "my.services.githubNotify.ntfy.tokenFile is set, but ntfy.url is not https://: the bearer token would go out in clear text.";
        }
      ];

      systemd.services.github-notify = {
        description = "Forward GitHub notifications to ntfy";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe notify;
          StateDirectory = "github-notify";
          DynamicUser = false;
          ProtectSystem = "strict";
          ProtectHome = true;
          PrivateTmp = true;
          NoNewPrivileges = true;
        };
      };
      systemd.timers.github-notify = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "2min";
          OnUnitActiveSec = cfg.interval;
        };
      };
    }
    # The poll cursor, so a reboot (tmpfs /var) neither replays nor skips.
    // lib.optionalAttrs (options.environment ? persistence) {
      environment.persistence."/nix/persist".directories = [ stateDir ];
    }
  );
}
