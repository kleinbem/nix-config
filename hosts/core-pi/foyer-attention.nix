# Foyer's "Needs attention" feed: Foyer's own generator writes attention.json
# from public GitHub data (no token), and the dashboard container serves the
# directory under /feed/ (my.containers.dashboard.feedDir).
{ config, inputs, ... }:
{
  imports = [ inputs.nix-presets.inputs.foyer.nixosModules.attention-github ];

  services.foyer.attention.github = {
    enable = true;
    user = "kleinbem";
    # Their default branch gates every deploy.
    watchRepos = [
      "kleinbem/nix-config"
      "kleinbem/nix-presets"
    ];
  };

  my.containers.dashboard.feedDir = config.services.foyer.attention.github.feedDir;
}
