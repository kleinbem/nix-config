{
  config,
  lib,
  myInventory,
  ...
}:

let
  cfg = config.my.services.cloudflareTunnel;

  # Mesh-only services leave `public` unset and are reached over NetBird
  # (nix/infra/netbird/dns.tf); anything else hits the 404 default.
  inherit
    (import ../../../lib/cloudflare-ingress.nix {
      inherit lib myInventory;
      # Caddy's staticSites (the MTA-STS policy) aren't inventory nodes.
      staticSites = config.my.containers.caddy.staticSites or { };
    })
    publicNodes
    ingress
    ;
in
{
  options.my.services.cloudflareTunnel = {
    enable = lib.mkEnableOption "Cloudflare tunnel connecting public domains to the Caddy gateway";
  };

  config = lib.mkIf cfg.enable {
    assertions = lib.mapAttrsToList (name: n: {
      assertion = n ? domain && n ? externalPort;
      message = "inventory node `${name}` is public = true but lacks `domain` or `externalPort` — Caddy wouldn't have a vhost for it, so the tunnel route would dead-end.";
    }) publicNodes;

    services.cloudflared = {
      enable = true;
      tunnels = {
        "core-pi" = {
          credentialsFile = config.sops.templates."cloudflare-tunnel-credentials.json".path;
          originRequest = {
            noTLSVerify = true;
          };
          inherit ingress;
          default = "http_status:404";
        };
      };
    };

    systemd.services."cloudflared-tunnel-core-pi".serviceConfig = {
      # Hardening / STIG baseline
      CapabilityBoundingSet = "";
      DevicePolicy = "closed";
      LockPersonality = true;
      MemoryDenyWriteExecute = true;
      NoNewPrivileges = true;
      PrivateDevices = true;
      PrivateTmp = true;
      ProtectClock = true;
      ProtectControlGroups = true;
      ProtectHome = true;
      ProtectHostname = true;
      ProtectKernelLogs = true;
      ProtectKernelModules = true;
      ProtectKernelTunables = true;
      ProtectProc = "invisible";
      ProtectSystem = "strict";
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
        "AF_UNIX"
      ];
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      SystemCallArchitectures = "native";
      SystemCallFilter = [
        "@system-service"
        "~@privileged"
      ];
    };
  };
}
