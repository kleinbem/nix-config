# nasbook — QNAP TBS-453A
{
  lib,
  inputs,
  self,
  myInventory,
  config,
  secretFile,
  ...
}:
let
  keys = import "${self}/modules/nixos/keys.nix";
in
{
  imports = [
    # Disk setup via disko (replaces legacy hardware-configuration.nix, see ./disko.nix)
    inputs.disko.nixosModules.disko
    ./disko.nix
    "${self}/modules/nixos/data-disk.nix"
    ./data-disk.nix
    "${self}/modules/nixos/base.nix" # foundational, imported by every entry-point bundle
    "${self}/modules/nixos/headless.nix"
    "${self}/modules/nixos/hosts.nix"
    "${self}/modules/nixos/clevis-initrd.nix"
    # Root is stateless tmpfs (disko.nix) — this binds /var/lib/* service
    # state back from the persistent /nix/persist btrfs subvolume.
    "${self}/modules/nixos/persistence.nix"
    "${self}/modules/nixos/pull-deploy-node.nix"
    # ADR-002: containers below are decoupled/pulled, not built on this weak
    # host (see container-factory's catalogue for their pre-built closures).
    inputs.nix-gantry.nixosModules.host
    inputs.nix-gantry.nixosModules.host-persistence
    inputs.nix-gantry.nixosModules.updater

    # ─── Services moved from Workstation ─────────────────────
    inputs.nix-presets.nixosModules.paperless
    inputs.nix-presets.nixosModules.agent-team
    inputs.nix-presets.nixosModules.monitoring
    inputs.nix-presets.nixosModules.loki
    inputs.nix-presets.nixosModules.syncthing
    inputs.nix-presets.nixosModules.qdrant
    inputs.nix-presets.nixosModules.backup
    inputs.nix-presets.nixosModules.monitoring-node
    inputs.nix-presets.nixosModules.herdr-remote-client
    inputs.nix-presets.nixosModules.qbittorrent
    inputs.nix-presets.nixosModules.miniflux
    inputs.nix-presets.nixosModules.stalwart
    inputs.nix-presets.nixosModules.roundcube
    inputs.nix-presets.nixosModules.forgejo
    inputs.nix-presets.nixosModules.coderabbit-steward

    # Needs SOPS to unlock the secrets below
    ./secrets.nix
  ];

  # headless.nix only creates the user; each host authorizes its own keys.
  users.users.martin.openssh.authorizedKeys.keys = [
    keys.ssh.yubikey
    keys.ssh.fido2
    keys.ssh.fido2-backup
  ];

  my = {
    # External dead-man's switch (modules/nixos/heartbeat.nix): <host>-alive
    # every 5 min + a ping per backup job; missing pings alert from
    # healthchecks.io, outside the fleet. Always-on hosts only.
    heartbeat.enable = true;
    # Tang auto-unlock; the LUKS passphrase on HDMI/TTY is the fallback.
    # Binds only to other hosts' tang servers: nasbook can't serve itself
    # before it's unlocked. Gated on the JWE made at provisioning.
    boot.clevis-initrd = {
      enable = builtins.pathExists (secretFile "initrd/cryptroot_nasbook.jwe");
      luksDevice = "nasbook_crypt";
      hostIp = "10.0.0.30"; # inventory.nix — excludes nasbook's own tang server from the wait loop
      secretFile = secretFile "initrd/cryptroot_nasbook.jwe";
      fallbackMessage = "Tang still unreachable; falling back to the recovery passphrase over initrd SSH or the HDMI/TTY console.";
    };

    herdr-remote-client = {
      enable = true;
      serverIp = "10.0.0.5"; # nixos-nvme physical LAN IP (inventory.nix)
    };

    # Fleet wiring and required secrets: modules/nixos/backup.nix. tang,
    # paperless and qbittorrent register their own items.
    backup = {
      enable = true;
      items = {
        syncthing = {
          tier = "secure";
          paths = [ "/var/lib/images/syncthing" ];
          exclude = [ "/var/lib/images/syncthing/syncthing.lock" ];
        };
        qdrant = {
          tier = "bulk";
          paths = [ "/var/lib/images/qdrant" ];
          stopUnits = [ "container@qdrant.service" ];
        };
        # Merges with the paperless preset's item, which adds hostDataDir
        # (/mnt/data/Archive/Paperless): that is what these excludes trim.
        paperless-documents = {
          paths = [ "/mnt/data/Archive/Inbox" ];
          exclude = [
            "/mnt/data/Archive/Paperless/index"
            "/mnt/data/Archive/Paperless/log"
            "/mnt/data/Archive/Paperless/celerybeat-schedule.db*"
          ];
        };
      };
    };

    # comin follows the production branch, signed heads only. requireCache:
    # this host never compiles; CI builds its toplevel before promote.
    deploy = {
      autoUpgrade.enable = false;
      comin = {
        enable = true;
        requireCache = true;
        # CI caches only the packages; the host assembles the system.
        localAssembly = true;
      };
    };

    # enp4s0 (Realtek, r8169) is the cabled port; enp3s0 (Intel I210) is unused.
    network.externalInterface = "enp4s0";

    # my.virtualisation.enable gates podman-network-cbr0, which creates the
    # cbr0 bridge every container attaches to; podman.enable alone is inert.
    virtualisation = {
      enable = true;
      libvirtd.enable = false;
      podman.enable = true;
    };

    # ─── Data & Analytics Hub Services ───────────────────────
    containers = {
      paperless = {
        enable = true;
        ip = "${myInventory.network.nodes.paperless.ip}/24";
        hostDataDir = "/mnt/data/Archive/Paperless";
        hostConsumptionDir = "/mnt/data/Archive/Inbox";
        passwordFile = config.sops.secrets.paperless_password.path;
      };

      agent-team = {
        enable = false;
        ip = "${myInventory.network.nodes.agent-team.ip}/24";
      };

      monitoring = {
        enable = false;
        ip = "${myInventory.network.nodes.monitoring.ip}/24";
        hostDataDir = "/var/lib/images/monitoring";
        # Automatically scrape the host and important infrastructure nodes
        nodeTargets = [
          myInventory.hosts.nixos-nvme.ip
          myInventory.hosts.core-gateway.ip
          myInventory.hosts.ap-upstairs.ip
        ];
      };

      loki = {
        enable = true;
        ip = "${myInventory.network.nodes.loki.ip}/24";
        hostDataDir = "/var/lib/images/loki";
      };

      qdrant = {
        enable = true;
        ip = "${myInventory.network.nodes.qdrant.ip}/24";
        hostDataDir = "/var/lib/images/qdrant";
        memoryLimit = "2G";
      };

      syncthing = {
        enable = true;
        ip = "${myInventory.network.nodes.syncthing.ip}/24";
        hostDataDir = "/var/lib/images/syncthing";
      };

      qbittorrent = {
        enable = true;
        ip = "${myInventory.network.nodes.qbittorrent.ip}/24";
        hostDataDir = "/var/lib/images/qbittorrent";
        downloadsDir = "/mnt/data/Downloads";
      };

      miniflux = {
        enable = true;
        ip = "${myInventory.network.nodes.miniflux.ip}/24";
        hostDataDir = "/var/lib/images/miniflux";
        oidc = {
          enable = true;
          clientSecretFile = config.sops.secrets.miniflux_oauth_client_secret.path;
        };
      };

      stalwart = {
        enable = true;
        ip = "${myInventory.network.nodes.stalwart.ip}/24";
        hostDataDir = "/var/lib/images/stalwart";
        domain = "kleinbem.dev";
        memoryLimit = "1G";
        adminPasswordFile = lib.mkIf config.my.containers.stalwart.enable config.sops.secrets.stalwart_admin_password_hash.path;
        # Each login's sha-512 hash and address are `stalwart_mailbox_<login>_hash`
        # and `_email` in kleinbem-secrets/nix/per-container/stalwart.yaml.
        accounts = lib.mkIf config.my.containers.stalwart.enable (
          import "${self}/lib/stalwart-accounts.nix" {
            secretPath = login: kind: config.sops.secrets."stalwart_mailbox_${login}_${kind}".path;
          }
        );
      };

      roundcube = {
        enable = true;
        ip = "${myInventory.network.nodes.roundcube.ip}/24";
        hostDataDir = "/var/lib/images/roundcube";
        inherit (myInventory.network.nodes.roundcube) domain;
        mailHost = myInventory.network.nodes.stalwart.ip;
        mailDomain = "kleinbem.dev";
        # Stalwart's certificate is self-signed.
        # tracking: kleinbem/nix-config#1154
        verifyMailCert = false;
      };

      forgejo = {
        enable = true;
        ip = "${myInventory.network.nodes.forgejo.ip}/24";
        domain = myInventory.network.nodes.forgejo.domain;
        memoryLimit = "1G";
        admin.passwordFile = lib.mkIf config.my.containers.forgejo.enable config.sops.secrets.forgejo_admin_password.path;
        oidc = {
          enable = true;
          clientSecretFile = lib.mkIf config.my.containers.forgejo.enable config.sops.secrets.forgejo_oauth_client_secret.path;
        };
      };

      coderabbit-steward = {
        enable = true;
        ip = "${myInventory.network.nodes.coderabbit-steward.ip}/24";
        hostDataDir = "/var/lib/images/coderabbit-steward";
        mode = "full";
        trustAuthentikHeader = true;
        secretsFile =
          lib.mkIf config.my.containers.coderabbit-steward.enable
            config.sops.templates."coderabbit-steward.env".path;
        privateKeyFile = lib.mkIf config.my.containers.coderabbit-steward.enable config.sops.secrets.coderabbit_steward_app_private_key.path;
      };
    };
    zeroTrust.extraFlows = [
      {
        src = myInventory.network.nodes.roundcube.ip;
        dst = myInventory.network.nodes.stalwart.ip;
        dport = 143;
        comment = "Roundcube -> Stalwart IMAP";
      }
      {
        src = myInventory.network.nodes.roundcube.ip;
        dst = myInventory.network.nodes.stalwart.ip;
        dport = 587;
        comment = "Roundcube -> Stalwart SMTP submission";
      }
      {
        src = myInventory.network.nodes.roundcube.ip;
        dst = myInventory.network.nodes.stalwart.ip;
        dport = 993;
        comment = "Roundcube -> Stalwart IMAPS";
      }
    ];

    monitoring.node.enable = true;
    services.tang.enable = true;
  };

  systemd = {
    # IMAGE STATE STORAGE
    # Data dirs: "-" creates them as root 0755 but leaves existing ones alone; an
    # explicit owner/mode resets them on every switch, under the running services.
    tmpfiles.rules = [
      "d /var/lib/images 0755 root root - -"
      "d /var/lib/images/loki - - - - -"
      "d /var/lib/images/monitoring - - - - -"
      "d /var/lib/images/qdrant - - - - -"
      "d /var/lib/images/syncthing - - - - -"
      "d /var/lib/images/miniflux - - - - -"
      "d /var/lib/images/stalwart - - - - -"
      "d /var/lib/images/roundcube - - - - -"
      "d /var/lib/images/forgejo - - - - -"
      "d /var/lib/images/coderabbit-steward - - - - -"
      "d /mnt/data/Archive 0755 martin users - -"
      "d /mnt/data/Archive/Inbox 0755 martin users - -"
      "d /mnt/data/Archive/Paperless 0755 root root - -"
      # agent-team's bind-mount sources; the container won't start without them.
      "d /var/lib/images/agent-team - - - - -"
      "d /var/lib/images/agent-team/workspace - - - - -"
      "d /var/lib/images/agent-team/state - - - - -"
    ];
  };

  # ─── Networking & Security ──────────────────────────────────
  services = {
    # Sets my.network.subnet/.hostAddress plus updater and persistence wiring;
    # externalInterface stays set above.
    nix-gantry.host = {
      enable = true;
      subnet = myInventory.hosts.nasbook.containerSubnet;
      hostAddress = "10.85.47.1";
      manifestUrl = "https://github.com/kleinbem/nix-config/releases/download/container-manifest/manifest.json";
      # nix-gantry defaults this off (it needs impermanence); this fleet has it.
      enablePersistence = true;
    };

    netbird.enable = true;
    fstrim.enable = true;

    # dhcpcd points resolv.conf at the resolved stub, so resolved must run, or
    # DNS (and with it NTP) fails.
    resolved.enable = true;
  };

  # dhcpcd's DUID and leases; on tmpfs the DUID changes with every boot.
  environment.persistence."/nix/persist".directories = [ "/var/lib/dhcpcd" ];

  # paperless trusts the X-Authentik-Username header for SSO, and its port is
  # routable fleet-wide, so a spoofed header would log anyone in. Only Caddy
  # may reach it. core-pi masquerades all cbr0 egress, so Caddy arrives as
  # core-pi's LAN IP. 10.85.47.1 is this host's bridge, for local admin.
  networking = {
    hostName = "nasbook";

    nftables = {
      enable = true;
      # Inbound SMTP: forwards WAN:25 to Stalwart on cbr0.
      tables.mail-nat = {
        family = "inet";
        content = ''
          chain prerouting {
            type nat hook prerouting priority dstnat; policy accept;
            iifname "enp4s0" tcp dport 25 dnat ip to ${myInventory.network.nodes.stalwart.ip}
          }
        '';
      };
    };

    firewall = {
      enable = true;
      backend = "nftables";
      filterForward = true;
      interfaces."wt0".allowedTCPPorts = [ 22 ];
      extraForwardRules = lib.mkBefore ''
        ip daddr ${myInventory.network.nodes.paperless.ip} tcp dport ${toString myInventory.network.nodes.paperless.port} ip saddr { ${myInventory.hosts.core-pi.ip}, 10.85.47.1 } accept
        ip daddr ${myInventory.network.nodes.paperless.ip} tcp dport ${toString myInventory.network.nodes.paperless.port} drop
        ip daddr ${myInventory.network.nodes.coderabbit-steward.ip} tcp dport ${toString myInventory.network.nodes.coderabbit-steward.port} ip saddr { ${myInventory.hosts.core-pi.ip}, 10.85.47.1 } accept
        ip daddr ${myInventory.network.nodes.coderabbit-steward.ip} tcp dport ${toString myInventory.network.nodes.coderabbit-steward.port} drop
        ip daddr ${myInventory.network.nodes.roundcube.ip} tcp dport ${toString myInventory.network.nodes.roundcube.port} ip saddr { ${myInventory.hosts.core-pi.ip}, 10.85.47.1 } accept
        ip daddr ${myInventory.network.nodes.roundcube.ip} tcp dport ${toString myInventory.network.nodes.roundcube.port} drop
      '';
    };
  };

  boot.loader = {
    systemd-boot.enable = true;
    efi.canTouchEfiVariables = true;
  };

  boot.initrd = {
    # The default initrd has no Ethernet drivers, so Tang would silently fall
    # back to FIDO2/passphrase. Both onboard NICs, in case the cable moves.
    kernelModules = [
      "r8169"
      "igb"
    ];

    # Remote unlock fallback, same pattern as nixos-nvme/mac-mini — lets us
    # unlock over SSH instead of needing physical HDMI/keyboard access.
    network.ssh = {
      enable = true;
      port = 2222;
      authorizedKeys = [
        keys.ssh.yubikey
        keys.ssh.fido2
        keys.ssh.fido2-backup
      ];
      hostKeys = [ "/etc/ssh/ssh_host_ed25519_key_nasbook" ];
    };
    secrets."/etc/ssh/ssh_host_ed25519_key_nasbook" = lib.mkForce config.my.hostSecrets.initrdSshKey;
  };

  system.stateVersion = "25.11"; # Or whatever the current state version is
}
