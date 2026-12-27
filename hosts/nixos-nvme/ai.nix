{
  myInventory,
  pkgs,
  ...
}:

{
  my = {
    # MeshLLM on the iGPU (Vulkan): a MoE coder with 3B active params per token,
    # started by hand (`sudo systemctl start mesh-llm`) so ~25 GB idle memory
    # stays out of swap during builds. `web` serves cadre.kleinbem.dev.
    services.cadre = {
      enable = true;
      autoStart = false;
      # MeshLLM 0.80 bundles one runtime and is CPU-only by default; the `or`
      # covers a lock from before nix-packages had the Vulkan build.
      package = pkgs.mesh-llm-vulkan or pkgs.mesh-llm;
      models = [ "Qwen3-Coder-30B-A3B-Instruct-Q4_K_M" ];
      web = {
        enable = true;
        inherit (myInventory.network.nodes.cadre) port;
      };
    };
  };

  # Only dirs no preset owns. Don't add blanket rules for other containers'
  # data dirs: their presets set the right owner, and a rule here conflicts.
  systemd.tmpfiles.rules = [
    "d /var/lib/images/podman/tmp 1777 root root - -"
  ];
}
