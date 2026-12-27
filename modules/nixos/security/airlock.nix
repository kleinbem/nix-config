{ myInventory, ... }:
{
  # AI agent-team airlock: the container may only reach its approved
  # upstreams; everything else is rejected.
  networking.nftables.tables.ai-airlock = {
    family = "inet";
    content = ''
      chain forward {
        type filter hook forward priority filter; policy accept;

        # AI Agent Team -> LiteLLM, Langfuse & LangGraph
        ip saddr ${myInventory.network.nodes.agent-team.ip} ip daddr { ${myInventory.network.nodes.litellm.ip}, ${myInventory.network.nodes.langfuse.ip}, ${myInventory.network.nodes.langgraph.ip} } tcp dport { 4000, 3000, 8123 } accept

        # Block Agent Team from reaching the broader Internet or local network
        ip saddr ${myInventory.network.nodes.agent-team.ip} reject with icmpx type admin-prohibited
      }
    '';
  };
}
