{ config, pkgs, ... }:

let
  # nix/tools/phone-deploy.sh and phone-ssh-deploy.sh put the scripts here.
  toolsDir = "${config.user.home}/tools";
  portDashboard = "8080";
  portConsole = "7681";

  olivetinTemplate = pkgs.writeText "olivetin-template.yaml" ''
    listenAddressSingleHTTPFrontend: "127.0.0.1:${portDashboard}"

    authRequireGuestsToLogin: true

    defaultPermissions:
      view: false
      exec: false
      logs: false
      kill: false

    authLocalUsers:
      enabled: true
      users:
        - username: "@USERNAME@"
          usergroup: "admins"
          password: "@PASSWORD_HASH@"

    accessControlLists:
      - name: "Admins"
        matchUsernames:
          - "@USERNAME@"
        addToEveryAction: true
        permissions:
          view: true
          exec: true
          logs: true
          kill: true

    actions:
      - title: "🔄 Sync & Switch"
        icon: "⚡"
        shell: "bash ${toolsDir}/phone-activate.sh"
        timeout: 600

      - title: "🛡️ Create Backup"
        icon: "💾"
        shell: "bash ${toolsDir}/phone-backup.sh"
        timeout: 300

      - title: "🧹 Nix Garbage Collect"
        icon: "🧹"
        shell: "nix-collect-garbage -d"
        timeout: 300

      - title: "📊 System Status"
        icon: "📱"
        shell: "termux-battery-status && df -h /data"
  '';
in
{
  environment.packages = with pkgs; [
    olivetin-3k
    libargon2
    openssl
    ttyd
    # phone-backup.sh encrypts the snapshot to the fleet's YubiKeys.
    age
    age-plugin-yubikey
    # Helper script to launch the dashboard and console in the background
    (pkgs.writeShellScriptBin "start-dashboard" ''
      set -euo pipefail
      echo "🚀 Starting Mobile Command Center..."

      AUTH_DIR="''${XDG_CONFIG_HOME:-$HOME/.config}/dashboard"
      AUTH_FILE="$AUTH_DIR/credentials"
      mkdir -p "$AUTH_DIR"
      if [ ! -f "$AUTH_FILE" ]; then
        (
          umask 077
          PASS=$(head -c 16 /dev/urandom | base64 | tr -dc 'a-zA-Z0-9' | head -c 16)
          echo "DASHBOARD_USER=admin" > "$AUTH_FILE"
          echo "DASHBOARD_PASS=$PASS" >> "$AUTH_FILE"
        )
        echo "🔑 Generated initial dashboard credentials at $AUTH_FILE"
      fi

      # shellcheck disable=SC1090
      source "$AUTH_FILE"
      USER="''${DASHBOARD_USER:-admin}"
      PASS="''${DASHBOARD_PASS:-}"

      if [ -z "$PASS" ]; then
        echo "ERROR: DASHBOARD_PASS is empty in $AUTH_FILE" >&2
        exit 1
      fi
      if [[ ! "$USER" =~ ^[A-Za-z0-9._-]+$ ]]; then
        echo "ERROR: DASHBOARD_USER contains unsupported characters: $USER" >&2
        exit 1
      fi

      SALT=$(${pkgs.openssl}/bin/openssl rand -base64 16)
      PASS_HASH=$(printf '%s' "$PASS" | ${pkgs.libargon2}/bin/argon2 "$SALT" -id -t 4 -m 16 -p 6 -l 32 -e)

      RUNTIME_DIR="''${XDG_RUNTIME_DIR:-/tmp}/olivetin"
      mkdir -p "$RUNTIME_DIR"
      chmod 700 "$RUNTIME_DIR"
      RUNTIME_CONFIG="$RUNTIME_DIR/config.yaml"
      (
        umask 077
        shopt -u patsub_replacement 2>/dev/null || true
        content=$(<"${olivetinTemplate}")
        content="''${content//@USERNAME@/$USER}"
        content="''${content//@PASSWORD_HASH@/$PASS_HASH}"
        printf '%s\n' "$content" > "$RUNTIME_CONFIG"
      )

      # 1. Start OliveTin (Dashboard) — bound to loopback only with local auth
      ${pkgs.olivetin-3k}/bin/OliveTin -configdir "$RUNTIME_DIR" > /tmp/olivetin.log 2>&1 &
      OLIVETIN_PID=$!
      sleep 1
      if ! kill -0 "$OLIVETIN_PID" 2>/dev/null; then
        echo "ERROR: OliveTin failed to start (see /tmp/olivetin.log)" >&2
        cat /tmp/olivetin.log >&2 || true
        exit 1
      fi

      # 2. Start TTyd (Console) — bound to loopback only
      ${pkgs.ttyd}/bin/ttyd -W -i 127.0.0.1 -p ${portConsole} -c "$USER:$PASS" zsh > /tmp/ttyd.log 2>&1 &
      TTYD_PID=$!
      sleep 1
      if ! kill -0 "$TTYD_PID" 2>/dev/null; then
        echo "ERROR: ttyd failed to start (see /tmp/ttyd.log)" >&2
        cat /tmp/ttyd.log >&2 || true
        kill "$OLIVETIN_PID" 2>/dev/null || true
        exit 1
      fi

      echo "✨ Dashboard: http://127.0.0.1:${portDashboard}"
      echo "✨ Console:   http://127.0.0.1:${portConsole}"
      echo "🔐 Logged in as: $USER (credentials in $AUTH_FILE)"
    '')
  ];
}
