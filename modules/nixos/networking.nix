{
  config,
  lib,
  pkgs,
  ...
}:

let
  # NetBird's built-in SSH server for keyless `netbird ssh <host>`, gated by the
  # access policies in nix/infra/netbird/policies.tf. Only applies on the first
  # `netbird up`; an already-joined host needs a manual re-`up`.
  sshServerFlag = lib.optionalString config.my.services.netbird.allowServerSsh " --allow-server-ssh";

  vnc = config.my.services.netbird.vnc;

  # The embedded VNC server needs client 0.84+ (tracking: NixOS/nixpkgs#595954).
  netbird084 =
    if lib.versionAtLeast pkgs.netbird.version "0.84" then
      pkgs.netbird
    else
      pkgs.netbird.overrideAttrs {
        version = "0.84.1";
        src = pkgs.fetchFromGitHub {
          owner = "netbirdio";
          repo = "netbird";
          tag = "v0.84.1";
          hash = "sha256-M1ATAwUM9JAXXzX8zjlfOs4r7cIto287rXYOgoWnxkM=";
        };
        vendorHash = "sha256-PVwfCc3U3Px1IYafpkoC9GRdurwFlysmokO7IQWxbiE=";
      };

  # "New desktop" sessions get a hardcoded FHS PATH, where dbus-launch finds no session
  # command on NixOS. --replace-fail flags the patch once upstream changes it.
  # tracking: kleinbem/nix-config#1013 (upstream report pending).
  netbirdVnc = netbird084.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      substituteInPlace client/vnc/server/virtual_x11.go --replace-fail \
        '"PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",' \
        '"PATH=/run/wrappers/bin:/etc/profiles/per-user/" + vs.user.Username + "/bin:/run/current-system/sw/bin",'
    '';
  });
in
{
  options.my.services.netbird = {
    allowServerSsh = lib.mkEnableOption "the NetBird built-in SSH server on this host (keyless `netbird ssh`)";

    vnc = {
      enable = lib.mkEnableOption "the NetBird embedded VNC server (Dashboard browser viewer only)";
      requireApproval = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Ask the local user (via netbird-ui) to accept each session. Turn off on headless hosts,
          where nobody can answer; the Dashboard still grants access per session only.
        '';
      };
      sessionPackages = lib.mkOption {
        type = lib.types.listOf lib.types.package;
        default = [ pkgs.xterm ];
        defaultText = lib.literalExpression "[ pkgs.xterm ]";
        description = ''
          X11 session for the "New desktop" mode, found on the daemon's PATH (startplasma-x11,
          gnome-session, xfce4-session, openbox-session, then xterm). GNOME 49 has no X11 session.
        '';
      };
    };
  };

  config = {
    # ==========================================
    # NETWORKING & DNS (Secure & Resilient)
    # ==========================================

    networking = {
      # Public fallback resolvers. When services.dnsmasq is enabled, NixOS's
      # dnsmasq module adds 127.0.0.1 at default priority (resolveLocalQueries),
      # so mkAfter keeps local resolution first without placing 127.0.0.1 on
      # hosts with no local DNS (core-pi, hass-pi) or feeding loopback into
      # systemd-resolved.
      nameservers = lib.mkAfter [
        "1.1.1.1" # Cloudflare
        "8.8.8.8" # Google
        "9.9.9.9" # Quad9
      ];

      # Ensure resolvconf doesn't overwrite our preferred order
      resolvconf.enable = lib.mkDefault true;
    };

    # prioritize Netbird startup
    systemd.services.netbird = {
      after = [ "network.target" ];
      wantedBy = [ "multi-user.target" ];
      # "New desktop" sessions: Xvfb plus a session command, started via dbus-launch.
      path = lib.mkIf vnc.enable (
        [
          pkgs.xvfb
          pkgs.dbus
          pkgs.procps # ps: X11 display detection
        ]
        ++ vnc.sessionPackages
      );
    };

    # Merged into config.json on every start, so no re-`netbird up` is needed (unlike the SSH
    # flag). Written on every NetBird host: config.json keeps old values, so disabling must say false.
    services.netbird = lib.mkMerge [
      (lib.mkIf config.services.netbird.enable {
        clients.default.config = {
          ServerVNCAllowed = vnc.enable;
          DisableVNCApproval = vnc.enable && !vnc.requireApproval;
        };
      })
      (lib.mkIf vnc.enable { package = netbirdVnc; })
    ];

    # The daemon asks netbird-ui to approve each session; an older UI can't answer and every
    # connection is denied after a timeout.
    assertions = lib.optional (vnc.enable && vnc.requireApproval) {
      assertion =
        config.services.netbird.ui.enable
        && lib.versionAtLeast config.services.netbird.ui.package.version "0.84";
      message = "my.services.netbird.vnc.requireApproval needs netbird-ui >= 0.84 running on this host; set requireApproval = false on headless hosts.";
    };

    # The session's PATH (patched above) is the system and user profiles, not the daemon's.
    environment.systemPackages = lib.mkIf vnc.enable vnc.sessionPackages;

    # Keyboard and mouse input for console and virtual sessions.
    boot.kernelModules = lib.mkIf vnc.enable [ "uinput" ];

    # Automated NetBird joining (Securely using SOPS)
    systemd.services.netbird-autojoin =
      lib.mkIf (config.services.netbird.enable && config.sops.secrets ? netbird_setup_key)
        {
          description = "Automatically join NetBird network";
          after = [
            "netbird.service"
            "sops-install-secrets.service"
          ];
          requires = [ "netbird.service" ];
          wantedBy = [ "multi-user.target" ];
          environment.NB_DAEMON_ADDR = config.services.netbird.clients.default.environment.NB_DAEMON_ADDR;

          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            # Backstop: oneshot units have no start timeout by default.
            TimeoutStartSec = "5min";
          };

          script = ''
            NETBIRD=${lib.getExe config.services.netbird.package}
            # The daemon socket comes up after netbird.service is active. Wait
            # until status answers, or reports NeedsLogin, instead of guessing.
            READY=0
            DEADLINE=$((SECONDS + 60))
            while [ "$SECONDS" -lt "$DEADLINE" ]; do
              if STATUS=$(timeout 10 "$NETBIRD" status 2>&1) || echo "$STATUS" | grep -iq "NeedsLogin"; then
                READY=1
                break
              fi
              sleep 1
            done
            if [ "$READY" -ne 1 ]; then
              echo "NetBird daemon not ready after 60 s: $STATUS" >&2
              exit 1
            fi
            if echo "$STATUS" | grep -iq "NeedsLogin"; then
              echo "NetBird needs login. Attempting to join with setup key..."
              KEY_PATH="${config.sops.secrets.netbird_setup_key.path}"
              if [ -f "$KEY_PATH" ]; then
                # At boot the network may not be up yet.
                JOINED=0
                for _ in 1 2 3 4; do
                  if timeout 30 "$NETBIRD" up --setup-key-file "$KEY_PATH"${sshServerFlag}; then
                    JOINED=1
                    break
                  fi
                  sleep 10
                done
                if [ "$JOINED" -ne 1 ]; then
                  echo "Failed to join NetBird with the setup key; log in by hand." >&2
                  exit 1
                fi
              else
                echo "Error: Setup key file not found at $KEY_PATH"
                exit 1
              fi
            else
              echo "NetBird is already connected or authenticated."
            fi
          '';
        };

    # Ensure Tailscale is disabled as we transition to NetBird
    services.tailscale.enable = false;
  };
}
