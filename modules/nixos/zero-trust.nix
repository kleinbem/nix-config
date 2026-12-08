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

  # ─── Allowed East-West Traffic Flows ────────────────────────
  # Each rule = { src, dst, dport, comment }
  # Only these container-to-container flows are permitted.
  allowedFlows = [
    # ─── Caddy → Proxied Services (ingress, uses service ports) ───
    {
      src = inv.nodes.caddy.ip;
      dst = inv.nodes.dashboard.ip;
      dport = inv.nodes.dashboard.port;
      comment = "Caddy -> Dashboard";
    }
    {
      src = inv.nodes.caddy.ip;
      dst = inv.nodes.n8n.ip;
      dport = 443;
      comment = "Caddy -> n8n (mTLS)";
    }
    {
      src = inv.nodes.caddy.ip;
      dst = inv.nodes.open-webui.ip;
      dport = 443;
      comment = "Caddy -> Open WebUI (mTLS)";
    }
    {
      src = inv.nodes.caddy.ip;
      dst = inv.nodes.code-server.ip;
      dport = 4444;
      comment = "Caddy -> Code Server";
    }
    {
      src = inv.nodes.caddy.ip;
      dst = inv.nodes.qdrant.ip;
      dport = 443;
      comment = "Caddy -> Qdrant (mTLS)";
    }
    {
      src = inv.nodes.caddy.ip;
      dst = inv.nodes.comfyui.ip;
      dport = 8188;
      comment = "Caddy -> ComfyUI";
    }
    {
      src = inv.nodes.caddy.ip;
      dst = inv.nodes.langflow.ip;
      dport = 7860;
      comment = "Caddy -> Langflow";
    }
    {
      src = inv.nodes.caddy.ip;
      dst = inv.nodes.langfuse.ip;
      dport = 3000;
      comment = "Caddy -> Langfuse";
    }
    {
      src = inv.nodes.caddy.ip;
      dst = inv.nodes.langgraph.ip;
      dport = 8123;
      comment = "Caddy -> LangGraph";
    }
    {
      src = inv.nodes.caddy.ip;
      dst = inv.nodes.litellm.ip;
      dport = 443;
      comment = "Caddy -> LiteLLM (mTLS)";
    }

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
    # ─── Security & Identity ────────────────────────────────
    # Caddy -> Authentik's embedded outpost for forward-auth
    # (authentik_provider_proxy.fleet in nix/infra/authentik.tf).
    {
      src = inv.nodes.caddy.ip;
      dst = inv.nodes.authentik.ip;
      dport = 9000;
      comment = "Caddy -> Authentik (forward-auth subrequests)";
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

  # Generate nftables rules from the flow list
  mkAllowRule =
    flow:
    "    ip saddr ${flow.src} ip daddr ${flow.dst} tcp dport ${toString flow.dport} accept comment \"${flow.comment}\"";

  allowRules = lib.concatMapStringsSep "\n" mkAllowRule allowedFlows;

  mkChain = prelude: ''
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
        ip saddr ${subnet} ip daddr ${subnet} log prefix "ZT-DENY: " drop comment "Zero Trust: deny unlisted flows"
      }
  '';

in
{
  # ─── Host-level nftables bridge filtering ───────────────────
  # These rules run ON THE HOST and filter traffic forwarded between
  # container veth interfaces on the bridge. Containers themselves
  # don't need any configuration changes.
  # Native nftables bridge filtering (requires nf_conntrack_bridge for `ct state`
  # without the global br_netfilter sysctl side effects).
  boot.kernelModules = [ "nf_conntrack_bridge" ];

  # Same rules for routed traffic: a container can send a peer's packets via
  # the host gateway, and those reach only the inet forward hook.
  networking.nftables.tables = {
    zero-trust-bridge = {
      family = "bridge";
      content = mkChain "ether type != ip accept";
    };
    zero-trust-routed = {
      family = "inet";
      content = mkChain "";
    };
  };
}
