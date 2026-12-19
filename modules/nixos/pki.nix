# pki.nix — Internal PKI for mTLS between containers.
# Generates a root CA and per-container certificates on first boot.
# Certificates are persisted in /nix/persist/pki/internal/.
{
  config,
  pkgs,
  lib,
  myInventory,
  ...
}:

let
  pkiDir = "/nix/persist/pki/internal";
  caSubject = "/CN=NixOS Internal CA/O=kleinbem";
  certDays = "3650"; # 10 years (internal only)
  renewBeforeSec = 30 * 24 * 3600;

  # All container nodes from the inventory
  containerNodes = myInventory.network.nodes;

  # Generate a shell script fragment that creates a cert for one container
  mkCertGenScript =
    name: node:
    let
      inherit (node) ip;
    in
    ''
      crt="${pkiDir}/certs/${name}.crt"
      key="${pkiDir}/certs/${name}.key"
      # Regenerate a pair whose keys differ (a run interrupted between the two
      # renames), whose SAN lacks the node's current inventory IP, or that
      # expires within 30 days.
      if [ ! -f "$crt" ] || [ ! -f "$key" ] \
        || [ "$(${lib.getExe pkgs.openssl} x509 -in "$crt" -noout -pubkey 2>/dev/null)" \
          != "$(${lib.getExe pkgs.openssl} pkey -in "$key" -pubout 2>/dev/null)" ] \
        || ! grep -qwF "IP Address:${ip}" \
          <<<"$(${lib.getExe pkgs.openssl} x509 -in "$crt" -noout -ext subjectAltName 2>/dev/null)" \
        || ! ${lib.getExe pkgs.openssl} x509 -in "$crt" -noout -checkend ${toString renewBeforeSec} >/dev/null 2>&1; then
        echo "  Generating certificate for: ${name} (${ip})"
        tmp_key="${pkiDir}/certs/${name}.key.new"
        tmp_crt="${pkiDir}/certs/${name}.crt.new"
        tmp_csr="/tmp/pki-${name}.csr"
        rm -f "$tmp_key" "$tmp_crt" "$tmp_csr"
        ${lib.getExe pkgs.openssl} req -new -nodes \
          -keyout "$tmp_key" \
          -out "$tmp_csr" \
          -subj "/CN=${name}/O=kleinbem" \
          -addext "subjectAltName=DNS:${name},DNS:${name}.local,IP:${ip}"

        ${lib.getExe pkgs.openssl} x509 -req \
          -in "$tmp_csr" \
          -CA "${pkiDir}/ca.crt" \
          -CAkey "${pkiDir}/ca.key" \
          -CAcreateserial \
          -out "$tmp_crt" \
          -days ${certDays} \
          -extfile <(echo "subjectAltName=DNS:${name},DNS:${name}.local,IP:${ip}")

        ${lib.getExe pkgs.openssl} x509 -in "$tmp_crt" -noout >/dev/null
        chmod 600 "$tmp_key"
        chmod 644 "$tmp_crt"
        mv -f "$tmp_key" "${pkiDir}/certs/${name}.key"
        mv -f "$tmp_crt" "${pkiDir}/certs/${name}.crt"
        rm -f "$tmp_csr"
      fi
    '';

  allCertScripts = lib.concatStringsSep "\n" (lib.mapAttrsToList mkCertGenScript containerNodes);

  pkiService = {
    serviceConfig = {
      Type = "oneshot";
      PrivateNetwork = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      ReadWritePaths = [ pkiDir ];
      NoNewPrivileges = true;

      # STIG / Hardening baseline
      CapabilityBoundingSet = "";
      DevicePolicy = "closed";
      LockPersonality = true;
      MemoryDenyWriteExecute = true;
      PrivateDevices = true;
      ProtectClock = true;
      ProtectControlGroups = true;
      ProtectHostname = true;
      ProtectKernelLogs = true;
      ProtectKernelModules = true;
      ProtectKernelTunables = true;
      ProtectProc = "invisible";
      RestrictAddressFamilies = [ "AF_UNIX" ];
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      SystemCallArchitectures = "native";
      SystemCallFilter = [
        "@system-service"
        "~@privileged"
      ];
    };

    path = [
      pkgs.openssl
      pkgs.util-linux
    ];

    script = ''
      set -euo pipefail

      # internal-pki and internal-pki-renew write the same .new files and ca.srl.
      exec 9>"${pkiDir}/.lock"
      flock 9

      echo "🔐 Internal PKI: Checking certificate state..."

      # --- Generate CA if missing ---
      if [ ! -f "${pkiDir}/ca.crt" ]; then
        echo "  Generating Internal CA..."
        openssl req -new -x509 -nodes \
          -keyout "${pkiDir}/ca.key" \
          -out "${pkiDir}/ca.crt" \
          -days ${certDays} \
          -subj "${caSubject}"

        chmod 600 "${pkiDir}/ca.key"
        chmod 644 "${pkiDir}/ca.crt"
      fi

      # --- Generate per-container server certificates ---
      ${allCertScripts}

      echo "✅ Internal PKI: All certificates ready."
    '';
  };

  # Containers (caddy, nix-gantry tls sidecars) that bind-mount from pkiDir.
  consumers = lib.filterAttrs (
    _: c:
    # hostPath = null means the same path as mountPoint (nixos-containers).
    lib.any (
      m: lib.hasPrefix pkiDir (if m.hostPath or null != null then m.hostPath else m.mountPoint)
    ) (lib.attrValues c.bindMounts)
  ) config.containers;
in
{
  options.my.pki.enable = lib.mkOption {
    type = lib.types.bool;
    default = consumers != { };
    defaultText = lib.literalMD "true when a container bind-mounts from `${pkiDir}`";
    description = "Generate the internal CA and per-container mTLS certificates.";
  };

  config = lib.mkIf config.my.pki.enable {
    # Ensure PKI directory structure exists
    systemd = {
      tmpfiles.settings."10-internal-pki" = {
        "${pkiDir}".d = {
          mode = "0755";
          user = "root";
          group = "root";
        };
        "${pkiDir}/certs".d = {
          mode = "0755";
          user = "root";
          group = "root";
        };
        # The shared client pair: every TLS container held its key, so one
        # compromised container could call any listener. Containers use their own.
        "${pkiDir}/certs/client.key".r = { };
        "${pkiDir}/certs/client.crt".r = { };
      };

      # One-shot service: generate CA + certs on first boot (idempotent)
      services.internal-pki = pkiService // {
        description = "Internal PKI — Generate CA and container certificates";
        wantedBy = [ "multi-user.target" ];
        before = lib.mapAttrsToList (name: _: "container@${name}.service") containerNodes;
        after = [ "local-fs.target" ];
        serviceConfig = pkiService.serviceConfig // {
          RemainAfterExit = true;
        };
      };

      # internal-pki stays active after boot, so starting it again would not rerun
      # the script: a separate unit rechecks the 30-day expiry window daily.
      services.internal-pki-renew = pkiService // {
        description = "Internal PKI — Reissue stale or expiring container certificates";
        after = [ "internal-pki.service" ];
      };
      timers.internal-pki-renew = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "daily";
          RandomizedDelaySec = "1h";
          Persistent = true;
        };
      };
    };
  };
}
