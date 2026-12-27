{
  config,
  options,
  lib,
  pkgs,
  ...
}:

let
  home = "/home/${config.my.username}";
  clamDir = "/var/lib/clamav";

  # clamd runs as `clamav` and has no session bus, so VirusEvent hands the alert
  # to security-notify@ (audit.nix): desktop notification for the user + ntfy.
  # '|' separates the template fields, so it is swapped out of the payload. The
  # alert unit's PrivateTmp dir embeds the unit name, which caps the instance at
  # 175 chars; the full path is in the journal line. The time+PID suffix keeps a
  # second detection from merging into a running alert.
  notifyScript = pkgs.writeShellScript "clamav-notify" ''
    escape=${lib.getExe' config.systemd.package "systemd-escape"}
    VIRUS="$CLAM_VIRUSEVENT_VIRUSNAME"
    FILE="$CLAM_VIRUSEVENT_FILENAME"
    echo "VIRUS DETECTED: $VIRUS in $FILE"
    name=$(${pkgs.coreutils}/bin/basename -- "$FILE")
    ref="clamav-daemon-journal-$(${pkgs.coreutils}/bin/date +%s)-$$"
    msg="''${VIRUS:0:60} in ''${name:0:30}"
    instance=$($escape "ClamAV-virus-detected|''${msg//|//}|$ref")
    if [ "''${#instance}" -gt 175 ]; then
      instance=$($escape "ClamAV-virus-detected|See-clamav-daemon-journal|$ref")
    fi
    ${lib.getExe' config.systemd.package "systemctl"} start --no-block "security-notify@$instance.service"
  '';

  # Config for clamdscan client
  scanConfig = pkgs.writeText "clamd-scan.conf" ''
    LocalSocket /run/clamav/clamd.ctl
  '';
in
{
  environment = {
    systemPackages = with pkgs; [
      clamav
      clamtk # GUI
      libnotify # For notifications
    ];
  }
  # The signature DB (~300 MB) would otherwise sit in RAM and be fetched again
  # after every boot. optionalAttrs: hosts without impermanence lack the option.
  // lib.optionalAttrs (options.environment ? persistence) {
    persistence."/nix/persist".directories = [
      {
        directory = clamDir;
        user = "clamav";
        group = "clamav";
        mode = "0755";
      }
    ];
  };

  services.clamav = {
    daemon = {
      enable = true;
      settings = {
        DatabaseDirectory = clamDir;
        LogSyslog = true;
        LogTime = true;
        VirusEvent = "${notifyScript}";

        # PUA Detection & Performance
        DetectPUA = true;
        # The PUA.Win.* rules match plain JS and multi-part gzip logs. Windows
        # malware signatures (Win.*) are not PUA and stay active.
        ExcludePUA = [ "Win" ];
        ConcurrentDatabaseReload = true;

        # Performance & On-Access
        OnAccessPrevention = true;
        OnAccessIncludePath = [ "${home}/Downloads" ];
        OnAccessExcludeUname = "clamav";
        OnAccessExtraScanning = true;
      };
    };

    updater = {
      enable = true;
      frequency = 12; # Update every 2 hours
      settings = {
        DatabaseDirectory = clamDir;
        LogSyslog = true;
      };
    };

    clamonacc.enable = true;
  };

  # ---------------------------
  # Smart Scan (Nightly)
  # ---------------------------
  systemd = {
    services = {
      clamav-smart-scan = {
        description = "ClamAV Smart Scan (Recently Modified Files)";
        serviceConfig = {
          Type = "oneshot";
          User = "root";
          PrivateTmp = true;
        };
        # Files go in through --file-list, not xargs: thousands of paths on the
        # command line end up in _CMDLINE on every journal line (~130 KB each).
        # --infected keeps the per-file "OK" lines out of the journal.
        script = ''
          echo "🛡️ Starting ClamAV Smart Scan..."
          list=$(mktemp)
          ${pkgs.findutils}/bin/find ${home} \
            -mtime -1 -type f \
            -not -path "*/.cache/*" -not -path "*/.git/*" -not -path "*/node_modules/*" \
            -not -path "*/.cargo/registry/*" \
            > "$list" || true # files vanishing mid-walk must not abort the scan
          # Verify clamd is reachable before scanning so a dead daemon/socket fails the unit.
          ${pkgs.clamav}/bin/clamdscan -c ${scanConfig} --ping 1
          if [ -s "$list" ]; then
            err=$(mktemp)
            rc=0
            ${pkgs.clamav}/bin/clamdscan -c ${scanConfig} --multiscan --fdpass --infected --file-list="$list" 2>"$err" || rc=$?
            cat "$err" >&2
            # clamdscan exits 0 (clean) or 1 (infected); 2+ is an error.
            # Tolerate vanished-file errors during live home walks, but fail on other operational errors.
            if [ "$rc" -gt 1 ]; then
              if [ ! -s "$err" ] || grep -qvE "Can't access file|No such file or directory|File path check failure|^$" "$err"; then
                echo "clamav-smart-scan: clamdscan operational error (exit $rc)" >&2
                exit "$rc"
              fi
            fi
          fi
        '';
      };

      clamav-daemon.serviceConfig = {
        RuntimeDirectoryPreserve = "yes";
        Nice = 19;
        IOSchedulingClass = "idle";
      };

      clamav-clamonacc = {
        after = [ "clamav-daemon.service" ];
        wants = [ "clamav-daemon.service" ];
        serviceConfig = {
          ExecStart = [
            ""
            "${pkgs.clamav}/bin/clamonacc -F --fdpass --wait"
          ];
          Nice = 19;
          IOSchedulingClass = "idle";
          Restart = "on-failure";
          RestartSec = "5s";
        };
      };
    };

    sockets.clamav-daemon.partOf = [ "clamav-daemon.service" ];

    timers.clamav-smart-scan = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "daily";
        Persistent = true;
        RandomizedDelaySec = "1h";
      };
    };

    # ---------------------------
    # Permissions Fixes
    # ---------------------------
    # Ensure ClamAV directories exist with correct permissions
    tmpfiles.rules = [
      "d ${clamDir} 0755 clamav clamav - -"
      "d /var/log/clamav 0755 clamav clamav - -"
    ];
  };

  # Lets clamd's VirusEvent start the alert unit, nothing else.
  security.polkit = {
    enable = true;
    extraConfig = ''
      polkit.addRule(function(action, subject) {
        if (action.id == "org.freedesktop.systemd1.manage-units" &&
            subject.user == "clamav" &&
            action.lookup("verb") == "start" &&
            action.lookup("unit").indexOf("security-notify@") == 0) {
          return polkit.Result.YES;
        }
      });
    '';
  };

  boot.kernel.sysctl = {
    # ClamAV On-Access Scanning (essential for large directories)
    "fs.inotify.max_user_watches" = 524288;
  };
}
