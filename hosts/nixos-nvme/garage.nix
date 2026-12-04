# Garage S3 storage, interim single node (replication_factor 1). Data sits on
# btrfs /mnt/data, whose CoW and snapshots soften the single-node crash risk
# (db_engine is sqlite).
# Later: add nasbook as a node, rebalance with `garage layout`, drain this one.
{
  config,
  pkgs,
  lib,
  secretFile,
  myInventory,
  ...
}:
{
  # --- Secrets ------------------------------------------------------------
  # The RPC secret and admin token live in infra/terraform.yaml, not the
  # default file, because the tofu garage bootstrap needs them too.
  sops = {
    secrets = {
      garage_rpc_secret = {
        sopsFile = secretFile "infra/terraform.yaml";
      };
      garage_admin_token = {
        sopsFile = secretFile "infra/terraform.yaml";
      };
    };

    # Rendered env file injected into the service (keeps secrets OUT of the
    # world-readable /etc/garage.toml in the Nix store). Garage reads these env vars.
    templates."garage.env".content = ''
      GARAGE_RPC_SECRET=${config.sops.placeholder.garage_rpc_secret}
      GARAGE_ADMIN_TOKEN=${config.sops.placeholder.garage_admin_token}
    '';
  };

  # Caddy on core-pi proxies the web admin UI (3903) and S3 API (3900); Gatus probes /health (3903).
  networking.firewall.extraInputRules = ''
    ip saddr { ${myInventory.hosts.core-pi.ip}, ${myInventory.hosts.core-pi.netbirdIp}, ${myInventory.network.nodes.caddy.ip} } tcp dport 3900 accept comment "caddy garage s3"
    ip saddr { ${myInventory.hosts.core-pi.ip}, ${myInventory.hosts.core-pi.netbirdIp}, ${myInventory.network.nodes.caddy.ip}, ${myInventory.network.nodes.gatus.ip} } tcp dport 3903 accept comment "caddy web admin, gatus garage health"
  '';

  # --- Storage dirs on /mnt/data, owned by a static garage user ---------------
  # (Static user instead of the module's default DynamicUser, so a fixed
  # external data dir has stable ownership.)
  users.users.garage = {
    isSystemUser = true;
    group = "garage";
  };
  users.groups.garage = { };

  # garage's ReadWritePaths must exist before systemd builds its mount namespace
  # (else 226/NAMESPACE). tmpfiles races a live switch and an ExecStartPre `+`
  # still runs in that namespace, so a plain oneshot creates the dirs first.
  systemd.services.garage-init-dirs = {
    description = "Pre-create Garage data/metadata directories";
    before = [ "garage.service" ];
    requiredBy = [ "garage.service" ];
    unitConfig.RequiresMountsFor = "/mnt/data";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    # $d is root:garage 0750: garage can traverse but not plant symlinks this root script
    # follows. chown -R (-h, no dereference) walks every object, so it runs
    # once per garage uid:gid recorded in the stamp; otherwise only meta/data.
    script = ''
      d=/mnt/data/garage
      for p in "$d" "$d/meta" "$d/data"; do
        if [ -L "$p" ]; then
          echo "refusing: $p is a symlink" >&2
          exit 1
        fi
      done
      mkdir -p "$d/meta" "$d/data"
      chown root:garage "$d"
      chmod 0750 "$d"
      ids="$(id -u garage):$(id -g garage)"
      if [ "$(cat "$d/.chown-recursive-done" 2>/dev/null)" != "$ids" ]; then
        chown -R -h garage:garage "$d/meta" "$d/data"
        rm -f "$d/.chown-recursive-done"
        echo "$ids" > "$d/.chown-recursive-done"
      fi
      chown -h garage:garage "$d/meta" "$d/data"
    '';
  };

  # Run garage as the static garage user (the module defaults to DynamicUser = a
  # random UID, which can't write the garage-owned dirs); wait for the mount.
  systemd.services.garage = {
    serviceConfig = {
      DynamicUser = lib.mkForce false;
      User = "garage";
      Group = "garage";
    };
    unitConfig.RequiresMountsFor = "/mnt/data";
  };

  # --- The service ------------------------------------------------------------
  services.garage = {
    enable = true;
    # Built withWebAdmin: the UI is served on the admin port under /ui/.
    package = pkgs.garage_2;
    environmentFile = config.sops.templates."garage.env".path;

    settings = {
      metadata_dir = "/mnt/data/garage/meta";
      data_dir = "/mnt/data/garage/data";

      # sqlite over the default lmdb: lmdb is crash-fragile on a single node.
      db_engine = "sqlite";

      replication_factor = 1; # single node (interim). Raise + add nodes later.

      # rpc + admin stay on loopback (single node — nothing else needs them).
      # For multi-node later, rpc must be reachable by the other node (bind the
      # LAN/NetBird interface + open 3901 then).
      rpc_bind_addr = "127.0.0.1:3901";
      rpc_public_addr = "127.0.0.1:3901";

      s3_api = {
        s3_region = "garage";
        # Bind all interfaces so Caddy on core-pi (over LAN/NetBird) and local
        # consumers can reach the S3 API (3900); the host firewall keeps other
        # LAN clients out, and S3 SigV4 access keys protect it regardless.
        # The `garage` node entry in inventory.nix points Caddy here.
        api_bind_addr = "[::]:3900";
        root_domain = ".s3.kleinbem.dev"; # vhost-style bucket addressing
      };

      # All interfaces, so Caddy on core-pi can reach the web admin; the
      # firewall rule above admits only core-pi, Caddy and Gatus, and every
      # API call needs an admin token (UI logins: `just containers::garage-webadmin-token`).
      admin.api_bind_addr = "[::]:3903";
      # Garage writes consistent sqlite snapshots itself; back those up instead of
      # stopping the S3 endpoint (backups/tofu-state buckets) during the job.
      metadata_auto_snapshot_interval = "6h";
    };
  };

  my.backup.items.garage = {
    tier = "secure";
    # Default metadata_snapshots_dir = <metadata_dir>/snapshots.
    # Back up meta/ (node_key, cluster_layout, peer_list, snapshots/) while
    # excluding the live SQLite DB; /mnt/data/garage/data is omitted (holds the
    # backups bucket itself).
    paths = [ "/mnt/data/garage/meta" ];
    exclude = [ "/mnt/data/garage/meta/db.sqlite*" ];
  };
}
# One-time init on the host after the first deploy (the `garage` wrapper loads
# the RPC secret + admin token):
#
#   # 1. give this node storage capacity and apply the layout:
#   garage layout assign -z dc1 -c 1T "$(garage node id -q | cut -d@ -f1)"
#   garage layout apply --version 1
#
#   # 2. create buckets + scoped keys (first consumers):
#   garage bucket create backups
#   garage bucket create tofu-state
#   garage key create restic-key
#   garage key create tofu-key
#   garage bucket allow --read --write backups     --key restic-key
#   garage bucket allow --read --write tofu-state  --key tofu-key
#   # → note each key's Key ID + Secret (shown once) for restic / the tofu pg-or-s3 config
