{
  pkgs,
  config,
  options,
  lib,
  myInventory,
  secretFile ? null,
  ...
}:

let
  lokiHost = myInventory.network.nodes.loki.ip;

  # nix-security-audit is now defined globally in scripts.nix as an overlay
  sharedSops = if secretFile != null then secretFile "nix/shared.yaml" else null;
  hasAlertToken =
    sharedSops != null
    && builtins.pathExists sharedSops
    && lib.hasInfix "\nntfy_alert_token:" ("\n" + builtins.readFile sharedSops);
  alertTokenPath = "/run/secrets/ntfy_alert_token";

  # Container journals nix-gantry forwards to the host, one directory each. Read
  # from the real nspawn flags: an input whose directory never appears fails.
  forwardedJournals = lib.concatMap (
    c:
    map (lib.removePrefix "--forward-journal=") (
      lib.filter (lib.hasPrefix "--forward-journal=") (c.extraFlags or [ ])
    )
  ) (lib.attrValues config.containers);

  # Journal cursors, so a fluent-bit restart resumes instead of skipping what
  # was logged while it was down. read_from_tail still applies on first start.
  fluentStateDir = "/var/lib/fluent-bit";

  trivyCacheDir = "/var/cache/trivy";
in
{
  sops.secrets = {
    ntfy_alert_topic = { };
    ntfy_alert_token = lib.mkIf hasAlertToken { };
  };
  # ==========================================
  # KERNEL AUDIT SUBSYSTEM
  # ==========================================
  security.auditd = {
    enable = true;
    # Group-readable audit.log, so fluent-bit (group audit) can ship it.
    settings.log_group = "audit";
  };
  security.audit = {
    enable = true;
    # Safety net for a noisy rule: normal volume is a few records/s. Excess
    # records are dropped instead of flooding journald, auditd and fluent-bit.
    rateLimit = 1000;
    rules = [

      # --- Critical Identity & Access ---
      "-w /etc/passwd -p wa -k identity"
      "-w /etc/group -p wa -k identity"
      "-w /etc/shadow -p wa -k identity"
      "-w /etc/sudoers -p wa -k identity"
      "-w /etc/sudoers.d -p wa -k identity"

      # --- System Operations ---
      # Blanket `-S mount` / `-S setsockopt` were ~99.8% of audit volume and
      # caught nothing useful, so both are narrowed.

      # Mounts by a logged-in user only; container and PrivateTmp mounts run
      # with auid=unset (CIS-standard filter).
      "-a always,exit -F arch=b64 -S mount -F auid>=1000 -F auid!=unset -k mounts"

      # Firewall changes: opening a netfilter netlink socket (AF_NETLINK=16,
      # NETLINK_NETFILTER=12), which nft and iptables-nft both use. Also logs
      # podman/fail2ban rule updates; add `-F auid>=1000 -F auid!=unset` for
      # operator changes only.
      "-a always,exit -F arch=b64 -S socket -F a0=16 -F a2=12 -k nftables_changes"

      # --- Runtime Behavioral Monitoring (Worm & Malware Detection) ---
      # 1. Execution from Temporary / Shared Memory Directories
      "-w /tmp -p x -k tmp_exec"
      "-w /var/tmp -p x -k tmp_exec"
      "-w /dev/shm -p x -k shm_exec"

      # 2. 32-bit Execution (Often used by legacy malware/worms to bypass 64-bit eBPF/audit rules)
      "-a always,exit -F arch=b32 -S execve -k 32bit_exec"

      # 3. Unauthorized DNS & Hostname Modifications
      "-w /etc/resolv.conf -p wa -k dns_modification"
      "-w /etc/hosts -p wa -k dns_modification"
      "-a always,exit -F arch=b64 -S sethostname -S setdomainname -k sethostname"

      # 4. Kernel Module Loading / Rootkit Behavior
      # Syscall-level, not `-w /sbin/modprobe` etc.: those paths don't exist on
      # NixOS, and a watch on a missing path aborts the whole ruleset.
      "-a always,exit -F arch=b64 -S init_module -S delete_module -k kmod_change"

      # 5. Process Injection / Ptrace (Process Hollowing)
      # Only requests that attach to or write into a process. Blanket `-S ptrace`
      # logs several records per traced syscall; one `strace -f` froze the host.
      "-a always,exit -F arch=b64 -S ptrace -F a0=16 -k code_injection" # PTRACE_ATTACH
      "-a always,exit -F arch=b64 -S ptrace -F a0=16902 -k code_injection" # PTRACE_SEIZE
      "-a always,exit -F arch=b64 -S ptrace -F a0=4 -k code_injection" # PTRACE_POKETEXT
      "-a always,exit -F arch=b64 -S ptrace -F a0=5 -k code_injection" # PTRACE_POKEDATA
      "-a always,exit -F arch=b64 -S ptrace -F a0=6 -k code_injection" # PTRACE_POKEUSER
      "-a always,exit -F arch=b64 -S ptrace -F a0=13 -k code_injection" # PTRACE_SETREGS
      "-a always,exit -F arch=b64 -S ptrace -F a0=16901 -k code_injection" # PTRACE_SETREGSET

      # --- Sensitive File Access (Immutable Identity & Config) ---
      "-w /var/lib/sops -p r -k sops_read"
      "-w /etc/ssh -p wa -k sshd_config"
    ];
  };

  # ==========================================
  # VULNERABILITY SCANS (VULNIX & TRIVY)
  # ==========================================
  environment = {
    systemPackages = [
      # pkgs.vulnix # Deprecated in favor of unified Trivy auditing
      pkgs.trivy # Podman/Docker Images + NixOS Host FS
      pkgs.gitleaks # Secret scanning
      pkgs.ntfy-sh # Remote notifications
      pkgs.libnotify # Desktop notifications (notify-send)
      pkgs.lynis # Security auditing
    ];
  }
  # fluent-bit's journal cursors. optionalAttrs, not mkIf: a definition of an
  # undeclared option fails even under mkIf false (hosts without impermanence).
  // lib.optionalAttrs (options.environment ? persistence) {
    persistence."/nix/persist".directories = [
      "/var/lib/private/fluent-bit"
      # Trivy's vulnerability DB, so a reboot doesn't force a full re-download.
      trivyCacheDir
    ];
  };

  systemd = {
    # Centralized Notification Script (Template)
    services = {
      "security-notify@" = {
        description = "Send Security Alert: %i";
        serviceConfig = {
          Type = "oneshot";
          # Hardening
          ProtectSystem = "full";
          ProtectHome = "read-only";
          PrivateTmp = true;
          NoNewPrivileges = true;
          MemoryDenyWriteExecute = true;
          RestrictRealtime = true;
          RestrictSUIDSGID = true;
        };
        scriptArgs = "%I";
        script = ''
          # Input format: "Title|Message|ReportPath"
          IFS='|' read -r TITLE MESSAGE REPORT <<< "$1"

          echo "📢 Sending Alert: $TITLE - $MESSAGE"

          # 1. Desktop Notification
          USER_ID=$(id -u ${config.my.username} 2>/dev/null || true)
          if [ -n "$USER_ID" ]; then
            export DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$USER_ID/bus"

            /run/wrappers/bin/sudo -u ${config.my.username} DISPLAY=:0 \
              DBUS_SESSION_BUS_ADDRESS=$DBUS_SESSION_BUS_ADDRESS \
              ${lib.getExe' pkgs.libnotify "notify-send"} -u critical "$TITLE" "$MESSAGE" || true
          fi

          # 2. Remote Notification (ntfy)
          TOPIC="$(cat ${config.sops.secrets.ntfy_alert_topic.path} 2>/dev/null || true)"
          if [ -n "$TOPIC" ]; then
            AUTH=()
            if [ -r ${alertTokenPath} ]; then
              AUTH=(-H "Authorization: Bearer $(cat ${alertTokenPath})")
            fi
            ${lib.getExe pkgs.curl} -fsS --max-time 15 "''${AUTH[@]}" \
              -H "Title: $TITLE" -H "Priority: high" -H "Tags: warning" \
              -d "$MESSAGE. Report: $REPORT" \
              "https://ntfy.kleinbem.dev/$TOPIC" >/dev/null || true
          fi
        '';
      };

      # NixOS Host Scan (Unified Trivy)
      # NixOS Host Scan (Host + Data Volumes + Secrets + Lynis)
      # Unified Security Scan (Host + Data Volumes + Secrets + Lynis)
      vuln-scan = {
        description = "Daily Security Audit (Unified)";
        serviceConfig = {
          Type = "oneshot";
          Environment = [ "TRIVY_CACHE_DIR=${trivyCacheDir}" ];
          # Hardening
          ProtectSystem = "full";
          ProtectHome = "read-only";
          PrivateTmp = true;
          NoNewPrivileges = true;
          # nix-security-audit needs some privileges for lynis/trivy
        };
        script = ''
          ${lib.getExe pkgs.nix-security-audit} all
        '';
      };

      # Podman Image Scan
      container-scan = {
        description = "Daily Podman Image Vulnerability Scan";
        serviceConfig = {
          Type = "oneshot";
          Environment = [ "TRIVY_CACHE_DIR=${trivyCacheDir}" ];
          # Hardening
          ProtectSystem = "full";
          ProtectHome = "read-only";
          PrivateTmp = true;
          NoNewPrivileges = true;
        };
        script = ''
          ${lib.getExe pkgs.nix-security-audit} containers
        '';
      };

      # Daily Security Heartbeat
      security-heartbeat = {
        description = "Daily Security Status Heartbeat";
        serviceConfig = {
          Type = "oneshot";
          # Hardening
          ProtectSystem = "full";
          ProtectHome = "read-only";
          PrivateTmp = true;
          NoNewPrivileges = true;
        };
        script = ''
          HOST_REPORT="/var/log/security-audit/security-report-host.txt"
          CONT_REPORT="/var/log/security-audit/security-report-containers.txt"

          # Determine status
          STATUS="Healthy"
          if ( [ -s "$HOST_REPORT" ] && grep -E "Total: [1-9]|HIGH:|CRITICAL:|SCAN-FAILED" "$HOST_REPORT" ) || \
             ( [ -s "$CONT_REPORT" ] && grep -E "Total: [1-9]|HIGH:|CRITICAL:|SCAN-FAILED" "$CONT_REPORT" ); then
            STATUS="Issues-Detected"
          fi

          TITLE="Daily-Heartbeat"
          MSG="$STATUS-Checked-Host-and-Containers"
          ESCAPED=$(${lib.getExe' config.systemd.package "systemd-escape"} "$TITLE|$MSG|HEARTBEAT")
          ${lib.getExe' config.systemd.package "systemctl"} start "security-notify@$ESCAPED.service"
        '';
      };

      # Proactive Alerts: Notify on Home Manager failure
      "home-manager-${config.my.username}" = {
        unitConfig.OnFailure = "security-notify@HM\\x2dFailure\\x7cHome\\x2dManager\\x2dActivation\\x2dFailed\\x7cCHECK\\x2dLOGS.service";
      };

      # ---------------------------
      # Lynis Security Audit (Weekly)
      # ---------------------------
      lynis-audit = {
        description = "Lynis Security Audit";
        serviceConfig.Type = "oneshot";
        script = ''
          ${lib.getExe pkgs.lynis} audit system --no-colors --quiet > /var/log/security-audit/lynis-report.txt 2>&1
        '';
      };
    };

    timers = {
      security-heartbeat = {
        description = "Daily Security Heartbeat Timer";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "daily";
          Persistent = true;
          RandomizedDelaySec = "1h"; # Avoid bursty alerts
        };
      };
      vuln-scan = {
        description = "Daily NixOS Vulnerability Scan Timer";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "daily";
          Persistent = true;
          RandomizedDelaySec = "1h";
        };
      };
      container-scan = {
        description = "Daily Podman Vulnerability Scan Timer";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "daily";
          Persistent = true;
          RandomizedDelaySec = "1h";
        };
      };
      lynis-audit = {
        description = "Weekly Lynis Security Audit Timer";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "weekly";
          Persistent = true;
          RandomizedDelaySec = "1h";
        };
      };
    };

    # Reports are readable by root and fluent-bit (security-audit group); wheel gets the Lynis one.
    # setgid, so files gitleaks recreates keep the group.
    tmpfiles.rules = [
      "d /var/log/security-audit 2750 root security-audit - -"
      "f /var/log/security-audit/security-report-host.txt 0640 root security-audit - -"
      "f /var/log/security-audit/security-report-containers.txt 0640 root security-audit - -"
      "f /var/log/security-audit/security-report-secrets.json 0640 root security-audit - -"
      "f /var/log/security-audit/lynis-report.txt 0640 root security-audit - -"
      # wheel reads the Lynis report (workspace-atlas MCP), not the other reports:
      # traverse-only on the directory, read on that one file.
      "a+ /var/log/security-audit - - - - group:wheel:--x"
      "a+ /var/log/security-audit/lynis-report.txt - - - - group:wheel:r--"
      "d ${trivyCacheDir} 0755 root root - -"
      "d /var/log/audit 0750 root audit - -" # Ensure directory exists for auditd
    ];
  };

  # Fluent Bit ships logs to Loki. mem_buf_limit, retry_limit, log_level=error
  # and the grep filter on its own unit keep an unreachable Loki from
  # growing RAM or feeding fluent-bit's errors back into the journal.
  services.fluent-bit = lib.mkForce {
    enable = true;
    settings = {
      service = {
        flush = 1;
        daemon = "off";
        log_level = "error";
        http_server = "on";
        http_listen = "0.0.0.0";
        http_port = 2020;
        health_check = "on";
      };
      pipeline = {
        inputs = [
          {
            name = "tail";
            path = "/var/log/security-audit/security-report-host.txt,/var/log/security-audit/security-report-containers.txt,/var/log/security-audit/lynis-report.txt";
            tag = "security_audits";
          }
          {
            name = "tail";
            path = "/var/log/security-audit/security-report-secrets.json";
            tag = "secret_scans";
          }
          {
            name = "tail";
            path = "/var/log/audit/audit.log";
            tag = "auditd_logs";
          }
          {
            name = "systemd";
            tag = "systemd_journal";
            read_from_tail = "on";
            db = "${fluentStateDir}/journal.db";
            strip_underscores = "on";
            mem_buf_limit = "32M";
          }
        ]
        ++ map (path: {
          name = "systemd";
          inherit path;
          tag = "container_journal";
          read_from_tail = "on";
          db = "${fluentStateDir}/container-${baseNameOf (lib.removeSuffix "/" path)}.db";
          strip_underscores = "on";
          mem_buf_limit = "8M";
        }) forwardedJournals;
        filters = [
          {
            # Break the self-feeding loop: never ship fluent-bit's own logs, so
            # a dead sink can't amplify its failure lines back into the pipeline.
            name = "grep";
            match = "systemd_journal";
            exclude = "SYSTEMD_UNIT fluent-bit\\.service";
          }
        ];
        outputs = [
          {
            name = "loki";
            match = "security_audits";
            host = lokiHost;
            port = 3100;
            retry_limit = "5";
            labels = "job=security-audits, host=${config.networking.hostName}";
            line_format = "json";
          }
          {
            name = "loki";
            match = "auditd_logs";
            host = lokiHost;
            port = 3100;
            retry_limit = "5";
            labels = "job=auditd, host=${config.networking.hostName}";
            line_format = "json";
          }
          {
            name = "loki";
            match = "secret_scans";
            host = lokiHost;
            port = 3100;
            retry_limit = "5";
            labels = "job=secret-scans, host=${config.networking.hostName}";
            line_format = "json";
          }
          {
            name = "loki";
            match = "systemd_journal";
            host = lokiHost;
            port = 3100;
            retry_limit = "5";
            labels = "job=systemd-journal, host=${config.networking.hostName}";
            line_format = "json";
            # CMDLINE repeats the full argv on every line; one xargs-fed clamdscan
            # made each line ~130 KB and got the whole host rate-limited (429).
            remove_keys = "SYSLOG_IDENTIFIER,_HOSTNAME,CMDLINE";
            # Dynamic labels for systemd units in newer Loki plugin
            label_keys = "$SYSTEMD_UNIT";
          }
          {
            name = "loki";
            match = "container_journal";
            host = lokiHost;
            port = 3100;
            retry_limit = "5";
            # HOSTNAME is the container's own hostname from its journal entries.
            labels = "job=container-journal, host=${config.networking.hostName}, container=$HOSTNAME";
            line_format = "json";
            remove_keys = "SYSLOG_IDENTIFIER,CMDLINE";
            label_keys = "$SYSTEMD_UNIT";
          }
        ];
      };
    };
  };

  # DynamicUser: the state dir lives under /var/lib/private, and /var is tmpfs
  # (persisted with environment.systemPackages above).
  systemd.services.fluent-bit.serviceConfig = {
    StateDirectory = "fluent-bit";
    # DynamicUser: group membership must come from the unit, not users.groups.
    SupplementaryGroups = lib.mkForce [
      "systemd-journal"
      "security-audit"
      "audit"
    ];
  };
  users.groups = {
    security-audit = { };
    # Ensure fluent-bit can read the systemd journal and audit logs
    systemd-journal.members = [ "fluent-bit" ];
    audit.members = [ "fluent-bit" ]; # Required for auditd logs access
  };
}
