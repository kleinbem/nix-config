{
  pkgs,
  myInventory,
  ...
}:

let
  # The DeskMini X600's Realtek 2.5G NIC, pinned to one name so the firewall,
  # NAT and routes don't depend on its PCI slot. The ZBOX's CNVi Wi-Fi (wlo1)
  # doesn't exist on AMD boards.
  lan = "lan0";
  inherit (myInventory.hosts.nixos-nvme) physicalIp;
  lanPorts = [
    7654
    8384
    8385
  ];
in
{
  systemd.network.links."10-${lan}" = {
    matchConfig.Driver = "r8169";
    linkConfig.Name = lan;
  };

  # NAT, ai-airlock and container routes leave through the wired NIC.
  my.network.externalInterface = lan;

  networking = {
    hostName = "nixos-nvme";
    # Needed besides firewall.backend: with nftables.enable = false,
    # nat-iptables.nix always injects extraCommands, which the nftables
    # firewall then rejects by assertion.
    nftables.enable = true;
    # TODO: remove once OpenWrt router is enrolled in NetBird and pushes DNS nameserver rules.
    # no-link: internal infra migration (router NetBird enrollment).
    # NetBird peer IPs are stable, but this bypasses proper split-DNS.
    hosts.${myInventory.hosts.orin-nano.netbirdIp} = [
      "orin-nano.netbird.cloud"
      "orin-nano"
    ];
    networkmanager = {
      enable = true;
      plugins = [ pkgs.networkmanager-openvpn ];
      # Stop Wi-Fi MAC randomization so the workstation keeps a stable DHCP lease
      # (Tang host for the Orin's headless LUKS unlock must stay put).
      settings = {
        device."wifi.scan-rand-mac-address" = "no";
        connection = {
          "wifi.cloned-mac-address" = "permanent";
          "ethernet.cloned-mac-address" = "permanent";
        };
      };
      # Static, so the Tang anchor stays on its address whatever MAC the router sees.
      ensureProfiles.profiles.${lan} = {
        connection = {
          id = lan;
          type = "ethernet";
          interface-name = lan;
          autoconnect-priority = 100;
        };
        ipv4 = {
          method = "manual";
          address1 = "${physicalIp}/16,10.0.0.1";
          dns = "10.0.0.1;";
        };
        ipv6.method = "auto";
      };
    };
    firewall = {
      enable = true;

      # extraForwardRules (used by forward-auth-guard.nix) is nftables-only
      # and silently inert on the iptables backend.
      backend = "nftables";

      # Without this the nftables firewall emits no forward chain, so
      # extraForwardRules is silently dropped.
      filterForward = true;

      # revue has no login: only Caddy may reach it, and Caddy puts Authentik
      # in front. Same sources as forward-auth-guard.nix.
      extraInputRules = ''
        ip saddr { ${myInventory.hosts.core-pi.ip}, ${myInventory.network.nodes.caddy.ip} } tcp dport ${toString myInventory.network.nodes.revue.port} accept comment "revue only via Caddy"
      '';

      # Zero Trust: NetBird is NOT blanket-trusted.
      # Only specific ports are open over the tunnel.
      interfaces = {
        wt0.allowedTCPPorts = [
          22 # SSH
          8384 # cadre web surface over mesh
          8385 # nix-detour web dashboard over mesh
        ];
        # Tang, cadre, nix-detour on the LAN (Ethernet, or Wi-Fi on the ZBOX)
        ${lan}.allowedTCPPorts = lanPorts;
        wlo1.allowedTCPPorts = lanPorts;
      };
      allowedTCPPortRanges = [
        {
          from = 1714;
          to = 1764;
        } # KDE Connect (GSConnect)
      ];
      allowedUDPPortRanges = [
        {
          from = 1714;
          to = 1764;
        } # KDE Connect (GSConnect)
      ];
    };
  };

  services = {
    netbird = {
      enable = true;
      ui.enable = true; # Adds the NetBird GUI/Tray Icon
    };

  };

  systemd.services = {
  };
}
