# zero-trust.nix — Network micro-segmentation for the container bridge.
# Implements a default-deny policy between containers with explicit allow rules
# for known, legitimate traffic flows.
{
  config,
  lib,
  myInventory,
  ...
}:

let
  inv = myInventory.network;
  inherit (config.my.network) hostAddress subnet;
  cfg = config.my.zeroTrust;

  # SSDP, mDNS, Syncthing local discovery.
  discoveryPorts = "1900, 5353, 21027";

  # The subnet's directed broadcast address; nftables can't derive it.
  subnetBroadcast =
    let
      pow = b: n: lib.foldl' (acc: _: acc * b) 1 (lib.range 1 n);
      parts = lib.splitString "/" subnet;
      ip = lib.foldl' (acc: o: acc * 256 + lib.toInt o) 0 (lib.splitString "." (lib.head parts));
      bcast = lib.bitOr ip (pow 2 (32 - lib.toInt (lib.last parts)) - 1);
    in
    lib.concatMapStringsSep "." (i: toString (lib.mod (bcast / pow 256 i) 256)) [
      3
      2
      1
      0
    ];
  caddy = config.my.containers.caddy or { };

  # Caddy -> every upstream it dials, read from its own vhost config so the
  # list can't drift from it. Mirrors nix-presets caddy/helpers.nix mkUpstream
  # (mTLS nodes on port 80) and mkExtraRoutes.
  caddyFlows = lib.optionals (caddy.enable or false) (
    lib.concatLists (
      lib.mapAttrsToList (
        name: node:
        map
          (port: {
            src = caddy.hostIP;
            dst = node.ip;
            dport = port;
            comment = "Caddy -> ${name}";
          })
          (
            lib.unique (
              [ (if node.mtls or false then 80 else node.port) ] ++ lib.attrValues (node.extraRoutes or { })
            )
          )
      ) (lib.filterAttrs (_: n: n ? ip && n ? port) caddy.proxyTargets)
    )
    ++ lib.optional (caddy.authUpstream != null) (
      let
        parts = lib.splitString ":" caddy.authUpstream;
      in
      {
        src = caddy.hostIP;
        dst = lib.head parts;
        dport = lib.toInt (lib.last parts);
        comment = "Caddy -> Authentik (forward-auth)";
      }
    )
  );

  # ─── Allowed East-West Traffic Flows ────────────────────────
  # Each rule = { src, dst, dport, comment }
  # Only these container-to-container flows are permitted.
  allowedFlows = [
    # ─── AI Apps → LiteLLM Gateway (mTLS proxy or direct) ──────
    {
      src = inv.nodes.open-webui.ip;
      dst = inv.nodes.litellm.ip;
      dport = 443;
      comment = "Open WebUI -> LiteLLM (mTLS)";
    }
    {
      src = inv.nodes.agent-zero.ip;
      dst = inv.nodes.litellm.ip;
      dport = 443;
      comment = "Agent Zero -> LiteLLM (mTLS)";
    }
    {
      src = inv.nodes.n8n.ip;
      dst = inv.nodes.litellm.ip;
      dport = 443;
      comment = "n8n -> LiteLLM (mTLS)";
    }

    # ─── East-West mTLS Flows (all via port 443) ──────────────
    {
      src = inv.nodes.open-webui.ip;
      dst = inv.nodes.langfuse.ip;
      dport = 443;
      comment = "Open WebUI -> Langfuse (mTLS)";
    }
    {
      src = inv.nodes.n8n.ip;
      dst = inv.nodes.qdrant.ip;
      dport = 443;
      comment = "n8n -> Qdrant (mTLS)";
    }
    # ─── Monitoring & Logging ───────────────────────────────
    {
      src = inv.nodes.monitoring.ip;
      dst = subnet;
      dport = 9100;
      comment = "Monitoring -> All Node Exporters";
    }
    {
      src = subnet;
      dst = inv.nodes.loki.ip;
      dport = 3100;
      comment = "All Containers -> Loki Logging";
    }
    # ─── hass-pi: host LAN-address DNAT from the containers ───
    # Bridged traffic between containers skips this hook; a container calling
    # 10.0.0.21 is routed and DNATed, so it lands here.
    {
      src = inv.nodes.music-assistant.ip;
      dst = inv.nodes.home-assistant.ip;
      dport = 8123;
      comment = "Music Assistant -> Home Assistant (via host LAN DNAT)";
    }
    {
      src = inv.nodes.home-assistant.ip;
      dst = inv.nodes.music-assistant.ip;
      dport = 8095;
      comment = "Home Assistant -> Music Assistant API (via host LAN DNAT)";
    }
    {
      src = inv.nodes.home-assistant.ip;
      dst = inv.nodes.music-assistant.ip;
      dport = 8097;
      comment = "Home Assistant -> Music Assistant stream (via host LAN DNAT)";
    }
    {
      src = inv.nodes.home-assistant.ip;
      dst = inv.nodes.music-assistant.ip;
      dport = 8927;
      comment = "Home Assistant -> Music Assistant Sendspin (via host LAN DNAT)";
    }
  ];

  # `proto` defaults to tcp; a null `dport` (ICMP) matches the protocol alone.
  mkAllowRule =
    flow:
    let
      port = lib.optionalString (flow.dport or null != null) " th dport ${toString flow.dport}";
    in
    "    ip saddr ${flow.src} ip daddr ${flow.dst} meta l4proto ${flow.proto or "tcp"}${port} accept comment \"${flow.comment}\"";

  # First comment wins when two sources allow the same flow.
  flowKey = f: "${f.src} ${f.dst} ${f.proto or "tcp"} ${toString (f.dport or "any")}";
  dedupe = lib.foldl' (
    acc: f: if lib.any (a: flowKey a == flowKey f) acc then acc else acc ++ [ f ]
  ) [ ];

  allowRules = lib.concatMapStringsSep "\n" mkAllowRule (
    dedupe (allowedFlows ++ caddyFlows ++ cfg.extraFlows)
  );

  denyPrefix = audit: if audit then "ZT-AUDIT: " else "ZT-DENY: ";
  denyVerdict = audit: if audit then "accept" else "drop";

  mkChain = prelude: audit: ''
      chain forward {
        type filter hook forward priority filter; policy accept;

        # Only apply to IPv4 traffic within the container subnet
        ${prelude}
        ip saddr != ${subnet} accept
        ip daddr != ${subnet} accept

        # --- Always allow: established/related connections ---
        ct state established,related accept

        # --- Always allow: container -> host (DNS, Avahi, etc) ---
        ip daddr ${hostAddress} accept comment "Containers -> Host (DNS, services)"

        # --- Always allow: host -> containers (management) ---
        ip saddr ${hostAddress} accept comment "Host -> Containers (management)"

        # --- Explicitly allowed east-west flows ---
    ${allowRules}

        # --- Default deny: container-to-container ---
        # Log apart from the verdict (a limit on the drop would let excess through)
        # and per flow (one-way UDP stays `new`).
        ip saddr ${subnet} ip daddr ${subnet} meter zt-log { ip saddr . ip daddr . meta l4proto limit rate 6/minute burst 3 packets } log prefix "${denyPrefix audit}" comment "Zero Trust: log unlisted flow"
        ip saddr ${subnet} ip daddr ${subnet} ${denyVerdict audit} comment "Zero Trust: unlisted flow"
      }
  '';

in
{
  options.my.zeroTrust = {
    extraFlows = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            src = lib.mkOption { type = lib.types.str; };
            dst = lib.mkOption { type = lib.types.str; };
            proto = lib.mkOption {
              type = lib.types.enum [
                "tcp"
                "udp"
                "icmp"
              ];
              default = "tcp";
            };
            dport = lib.mkOption {
              type = lib.types.nullOr lib.types.port;
              default = null;
              description = "Destination port; null matches any (required for icmp).";
            };
            comment = lib.mkOption { type = lib.types.str; };
          };
        }
      );
      default = [ ];
      description = "Host-specific east-west flows to allow, on top of the fleet list.";
    };
    bridge = lib.mkOption {
      type = lib.types.enum [
        "off"
        "audit"
        "enforce"
      ];
      default = "audit";
      description = ''
        Same-bridge container traffic. `audit` logs unlisted flows as ZT-AUDIT
        and lets them through; `enforce` drops them. Broadcast/multicast
        discovery (NDP/MLD, mDNS, SSDP, Syncthing) always passes; routed
        traffic is always enforced. Switch a host to `enforce` only once its
        log stays empty.
      '';
    };
  };

  config = {
    # `ct state` in the bridge family, without br_netfilter's global side effects.
    boot.kernelModules = lib.mkIf (cfg.bridge != "off") [ "nf_conntrack_bridge" ];

    networking.nftables.tables = {
      # A container can send a peer's packets via the host gateway; those reach
      # only the inet forward hook.
      zero-trust-routed = {
        family = "inet";
        content = mkChain "" false;
      };
    }
    // lib.optionalAttrs (cfg.bridge != "off") {
      zero-trust-bridge = {
        family = "bridge";
        # Only the container bridge (VM and LAN bridges pass). IPv6 goes through the
        # verdict too: link-local fe80:: reaches any service bound to ::.
        content =
          let
            audit = cfg.bridge == "audit";
          in
          mkChain ''
            meta ibrname != "${config.my.network.bridge}" accept
            ether type arp accept
            # Discovery (NDP/MLD, mDNS, SSDP, Syncthing) was never filtered; dropping it
            # would break peers without a log line. Only those protocols, and only to an
            # IP broadcast/multicast destination: the sender picks the MAC, and ff02::1
            # or .255 reaches every wildcard listener. Other discovery is logged as usual.
            meta pkttype { broadcast, multicast } ip daddr { 255.255.255.255, ${subnetBroadcast}, 224.0.0.0/4 } udp dport { ${discoveryPorts} } accept comment "Zero Trust: IPv4 discovery"
            meta pkttype multicast ip6 daddr ff00::/8 icmpv6 type { nd-router-solicit, nd-router-advert, nd-neighbor-solicit, nd-neighbor-advert, mld-listener-query, mld-listener-report, mld-listener-done, mld2-listener-report } accept comment "Zero Trust: IPv6 NDP/MLD"
            meta pkttype multicast ip6 daddr ff00::/8 udp dport { ${discoveryPorts} } accept comment "Zero Trust: IPv6 discovery"
            ether type ip6 meter zt-log6 { ip6 saddr . ip6 daddr . meta l4proto limit rate 6/minute burst 3 packets } log prefix "${denyPrefix audit}IPv6 " comment "Zero Trust: log IPv6"
            ether type ip6 ${denyVerdict audit} comment "Zero Trust: IPv6 east-west"
            ether type != ip accept
          '' audit;
      };
    };
  };
}
