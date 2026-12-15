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
      # Regenerate missing, corrupt or mismatched pairs, or when the CA changed.
      if [ "$ca_regenerated" -eq 1 ] || ! valid_pair "$crt" "$key"; then
        echo "  Generating certificate for: ${name} (${ip})"
        tmp_key="${pkiDir}/certs/${name}.key.new"
        tmp_crt="${pkiDir}/certs/${name}.crt.new"
        tmp_csr="/tmp/pki-${name}.csr"
        rm -f "$tmp_key" "$tmp_crt" "$tmp_csr"
        openssl req -new -nodes \
          -keyout "$tmp_key" \
          -out "$tmp_csr" \
          -subj "/CN=${name}/O=kleinbem" \
          -addext "subjectAltName=DNS:${name},DNS:${name}.local,IP:${ip}"

        openssl x509 -req \
          -in "$tmp_csr" \
          -CA "${pkiDir}/ca.crt" \
          -CAkey "${pkiDir}/ca.key" \
          -CAcreateserial \
          -out "$tmp_crt" \
          -days ${certDays} \
          -extfile <(echo "subjectAltName=DNS:${name},DNS:${name}.local,IP:${ip}")

        valid_pair "$tmp_crt" "$tmp_key"
        chmod 600 "$tmp_key"
        chmod 644 "$tmp_crt"
        mv -f "$tmp_key" "$key"
        mv -f "$tmp_crt" "$crt"
        rm -f "$tmp_csr"
      fi
    '';

  allCertScripts = lib.concatStringsSep "\n" (lib.mapAttrsToList mkCertGenScript containerNodes);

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
    systemd.tmpfiles.settings."10-internal-pki" = {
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
    systemd.services.internal-pki = {
      description = "Internal PKI — Generate CA and container certificates";
      wantedBy = [ "multi-user.target" ];
      before = lib.mapAttrsToList (name: _: "container@${name}.service") containerNodes;
      after = [ "local-fs.target" ];

      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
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

      path = [ pkgs.openssl ];

      script = ''
        set -euo pipefail

        valid_pair() {
          local crt="$1" key="$2" crt_pub key_pub
          [ -s "$crt" ] && [ -s "$key" ] || return 1
          crt_pub=$(openssl x509 -in "$crt" -noout -pubkey 2>/dev/null) || return 1
          key_pub=$(openssl pkey -in "$key" -pubout 2>/dev/null) || return 1
          [ -n "$crt_pub" ] && [ "$crt_pub" = "$key_pub" ]
        }

        echo "🔐 Internal PKI: Checking certificate state..."

        # --- Generate CA if missing or damaged ---
        ca_regenerated=0
        if ! valid_pair "${pkiDir}/ca.crt" "${pkiDir}/ca.key"; then
          echo "  Generating Internal CA..."
          tmp_ca_key="${pkiDir}/ca.key.new"
          tmp_ca_crt="${pkiDir}/ca.crt.new"
          rm -f "$tmp_ca_key" "$tmp_ca_crt"
          openssl req -new -x509 -nodes \
            -keyout "$tmp_ca_key" \
            -out "$tmp_ca_crt" \
            -days ${certDays} \
            -subj "${caSubject}"

          valid_pair "$tmp_ca_crt" "$tmp_ca_key"
          chmod 600 "$tmp_ca_key"
          chmod 644 "$tmp_ca_crt"
          mv -f "$tmp_ca_key" "${pkiDir}/ca.key"
          mv -f "$tmp_ca_crt" "${pkiDir}/ca.crt"
          ca_regenerated=1
        fi

        # --- Generate per-container server certificates ---
        ${allCertScripts}

        echo "✅ Internal PKI: All certificates ready."
      '';
    };
  };
}
