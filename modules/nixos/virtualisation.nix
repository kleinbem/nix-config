{
  pkgs,
  lib,
  config,
  myInventory,
  ...
}:

let
  cfg = config.my.virtualisation;

  # LAN sources allowed to open connections into this host's containers:
  # every inventory host on 10.0.0.0/24, plus planned APs not in inventory yet.
  lanSources = lib.unique (
    lib.filter (lib.hasPrefix "10.0.0.") (
      lib.mapAttrsToList (_: h: h.physicalIp or h.ip or "") myInventory.hosts
    )
    ++ [
      "10.0.0.3"
      "10.0.0.4"
      "10.0.0.6"
      "10.0.0.7"
    ]
  );
in
{
  options.my.virtualisation = {
    enable = lib.mkEnableOption "Virtualisation (Docker, Podman, Libvirt)";

    libvirtd.enable = lib.mkOption {
      type = lib.types.bool;
      # Default `false` so headless hosts don't pull in virt-manager (the only
      # GUI app in the headless tier). Workstations that actually use KVM
      # opt in explicitly.
      default = false;
      description = "Enable host-level libvirtd daemon and tools (incl. virt-manager GUI).";
    };

    podman.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable host-level Podman container engine and tools.";
    };

  };

  config = lib.mkIf cfg.enable {
    boot.kernel.sysctl."net.ipv4.ip_forward" = 1;

    # ==========================================
    # VIRTUALIZATION
    # ==========================================
    virtualisation = {
      libvirtd = {
        inherit (cfg.libvirtd) enable;
        onBoot = "start";
      };

      # Docker (Disabled in favor of Podman)
      docker.enable = false;

      # Podman (Side-by-side)
      podman = {
        inherit (cfg.podman) enable;
        # Provide Docker-compatible socket via Podman
        dockerSocket.enable = cfg.podman.enable;
        dockerCompat = cfg.podman.enable;
        defaultNetwork.settings.dns_enabled = true;
        autoPrune = {
          inherit (cfg.podman) enable;
          dates = "daily";
          flags = [ "--all" ];
        };
      };

      # Redirect Podman storage to disk (Prevent /var tmpfs exhaustion)
      containers = lib.mkIf cfg.podman.enable {
        enable = true;
        storage.rootful.settings = {
          storage = {
            driver = "overlay";
            graphroot = "/var/lib/images/podman";
            runroot = "/run/containers/storage";
          };
        };

        # Unlike most distros, NixOS sets no search registry, so short image
        # names (e.g. "frdel/agent-zero:latest") fail to pull without this.
        registries.settings.unqualified-search-registries = [ "docker.io" ];
      };
    };

    # Native Bridge for NixOS Containers (Replaces Incusd's bridge)
    networking = {
      bridges."${config.my.network.bridge}".interfaces = [ ];
      networkmanager.unmanaged = [ config.my.network.bridge ];
      # We still keep the NAT and basic interface config for firewall/routing
      # We don't assign the IP here; podman-network-cbr0.service will handle it
      # to avoid "subnet already exists" conflicts during Podman activation.
      interfaces."${config.my.network.bridge}".ipv4.addresses = [
        {
          address = config.my.network.hostAddress;
          prefixLength = 24;
        }
      ];
      # Native nftables masquerade, not networking.nat: that module trips an
      # assertion with firewall.backend = "nftables", while this table works
      # with either firewall backend.
      nftables.tables.virtualisation-nat = {
        family = "inet";
        content =
          let
            internalIfaces = [
              config.my.network.bridge
            ]
            ++ lib.optional cfg.libvirtd.enable "virbr0";
            internalIfaceSet = lib.concatMapStringsSep ", " (i: "\"${i}\"") internalIfaces;
          in
          ''
            chain postrouting {
              type nat hook postrouting priority srcnat; policy accept;
              iifname { ${internalIfaceSet} } oifname "${config.my.network.externalInterface}" masquerade
            }
          '';
      };

      # Drop forwarded Tang requests from the container bridge ahead of nixos-fw's
      # established/related accept (containers can read /nix/store, which carries
      # every host's clevis JWE).
      nftables.tables.tang-egress-guard = lib.mkIf config.networking.nftables.enable {
        family = "inet";
        content = ''
          chain forward {
            type filter hook forward priority filter - 10; policy accept;
            iifname "${config.my.network.bridge}" tcp dport 7654 drop
          }
        '';
      };

      firewall = {
        trustedInterfaces = lib.optional cfg.libvirtd.enable "virbr0";
        extraForwardRules = ''
          # Container Bridge
          iifname "${config.my.network.bridge}" oifname "${config.my.network.externalInterface}" accept
          iifname "${config.my.network.externalInterface}" oifname "${config.my.network.bridge}" ct state { established, related } accept
          iifname "${config.my.network.externalInterface}" oifname "${config.my.network.bridge}" ip saddr { ${lib.concatStringsSep ", " lanSources} } accept
        ''
        + lib.optionalString cfg.libvirtd.enable ''

          # Libvirt Bridge (Bluefin)
          iifname "virbr0" oifname "${config.my.network.externalInterface}" accept
          iifname "${config.my.network.externalInterface}" oifname "virbr0" ct state { established, related } accept
        '';
      };
    };

    # ==========================================
    # PODMAN SOCKETS (Rootful & Rootless)
    # ==========================================

    systemd = {
      # Ensure /images is owned by the user and libvirtd group
      tmpfiles.rules = lib.flatten [
        (lib.optional cfg.libvirtd.enable "d /images 0775 ${config.my.username} libvirtd - -")
        (lib.optionals cfg.podman.enable [
          "d /var/lib/images/podman 0755 root root - -"
          "d /var/lib/images/podman/tmp 1777 root root - -"
        ])
      ];

      # Consolidated services
      services = {
        # Ensure the Podman network exists and provides the physical bridge for ALL containers
        podman-network-cbr0 = lib.mkIf cfg.podman.enable {
          description = "Ensure Podman cbr0 network exists";
          after = [
            "podman.service"
            "network-pre.target"
          ];
          before = [
            "podman-litellm.service"
            "podman-langfuse.service"
            "podman-langfuse-db.service"
            "container@n8n.service"
            "container@code-server.service"
            "container@open-webui.service"
            "container@comfyui.service"
            "container@langflow.service"
            "container@dashboard.service"
            "container@qdrant.service"
          ];
          wantedBy = [
            "multi-user.target"
          ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            # Recreate only when subnet, gateway or bridge changed, and without -f:
            # `rm -f` also removes every container attached to the network.
            want="${config.my.network.subnet} ${config.my.network.hostAddress} ${config.my.network.bridge}"
            have=$(${pkgs.podman}/bin/podman network inspect cbr0 \
              --format '{{range .Subnets}}{{.Subnet}} {{.Gateway}}{{end}} {{.NetworkInterface}}' 2>/dev/null || true)
            if [ "$have" != "$want" ]; then
              if [ -n "$have" ]; then
                ${pkgs.podman}/bin/podman network rm cbr0
              fi
              # mode=unmanaged: the bridge is ours. No DNS: port 53 on the gateway is taken.
              ${pkgs.podman}/bin/podman network create \
                --driver bridge \
                --interface-name ${config.my.network.bridge} \
                --subnet ${config.my.network.subnet} \
                --gateway ${config.my.network.hostAddress} \
                --disable-dns \
                --opt mode=unmanaged \
                --opt "com.docker.network.bridge.name=${config.my.network.bridge}" \
                cbr0
            fi

            # Force the interface UP (redundant but safe)
            ${pkgs.iproute2}/bin/ip link set ${config.my.network.bridge} up || true
          '';
        };

        # Ensure libvirt 'default' network is active
        libvirtd = lib.mkIf cfg.libvirtd.enable {
          postStart = ''
            ${pkgs.libvirt}/bin/virsh net-start default || true
          '';
        };
      };

    };

    programs.virt-manager.enable = cfg.libvirtd.enable;

    environment.systemPackages = lib.flatten [
      (lib.optionals cfg.libvirtd.enable [
        pkgs.virt-manager
        pkgs.libvirt
      ])
      (lib.optionals cfg.podman.enable [
        pkgs.podman-tui
        pkgs.podman-compose
        pkgs.docker-compose
      ])
      (lib.optional cfg.libvirtd.enable pkgs.crosvm)
    ];
  };
}
