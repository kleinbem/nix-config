# revue's settings, shared by nixos-nvme and the container factory, which
# builds the closure nixos-nvme runs (the container-parity checks compare them).
{ myInventory }:
{
  inherit (myInventory.network.nodes.revue) port;
  # Pinned: unset follows the subscription's default model.
  claudeModel = "claude-opus-5-5";
  # nix-config has the only .semgrep/ rules; revue runs them from its own mirror.
  trustedRepos = [ "kleinbem/nix-config" ];
  # revue has no login: only Caddy may reach it, and Caddy puts Authentik in
  # front (same sources as forward-auth-guard.nix). nixos-nvme's bridge
  # address keeps the local access the host service had over loopback.
  allowedClients = [
    myInventory.hosts.core-pi.ip
    myInventory.network.nodes.caddy.ip
    myInventory.hosts.nixos-nvme.ip
  ];
  settings = {
    # Only what runs on this host: the default cascade also tries
    # mesh-llm and Ollama on localhost in both passes of every review.
    providers.cascade = [
      "antigravity"
      "claude"
    ];
    review = {
      # A review section without `ignore` reviews lockfiles too.
      ignore = [
        "**/flake.lock"
        "**/Cargo.lock"
        "**/package-lock.json"
      ];
      rules = [
        {
          path = "**";
          instructions = "Every workaround or fix for someone else's bug needs an upstream issue link. Flag workarounds without one.";
        }
        {
          path = "**/*.nix";
          instructions = "Sops secrets are gated by their feature's enable option. Host /var is tmpfs: new state needs a persistence entry. No plaintext secrets.";
        }
        {
          path = "**/*.sh";
          instructions = "Scripts run under `set -euo pipefail`: flag unbound variables and unquoted expansions.";
        }
      ];
      # ~/.agents/skills is mostly contribution workflows; name the review guides.
      max_skills_chars = 24000;
      skills = [
        {
          name = "kleinbem-fleet";
          paths = [
            "**/*.nix"
            "**/justfile"
            "**/*.just"
          ];
        }
        {
          name = "rust-review";
          paths = [ "**/*.rs" ];
        }
        {
          name = "python-best-practices";
          paths = [ "**/*.py" ];
        }
        {
          name = "home-assistant-best-practices";
          paths = [
            "**/*hass*"
            "**/*home-assistant*"
          ];
        }
      ];
    };
  };
}
