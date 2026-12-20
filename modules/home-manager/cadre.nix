# Per-user opt-in to the Cadre stack (goose, Block tools, Buzz) with fleet
# defaults. Cadre apps belong here, never in systemPackages: users who don't
# opt in get none of it, and opted-in users share the same store paths.
# services.cadre follows the host's node (my.services.cadre) itself: its
# backend, GPU build and models, goose's model, and no second node.
{
  lib,
  config,
  ...
}:
let
  cfg = config.modules.cadre;
  cadre = config.services.cadre;
in
{
  options.modules.cadre = {
    enable = lib.mkEnableOption "the Cadre stack (goose, Block builder tools, Buzz CLI) for this user";

    desktop = lib.mkEnableOption "the Cadre desktop apps (Berd, Buzz, goose desktop)";
  };

  config = lib.mkIf cfg.enable {
    services.cadre = {
      enable = true;
      desktop.enable = cfg.desktop;
      tools.enable = lib.mkDefault true;
      autoStart = lib.mkDefault false;

      # The same local node through goose's OpenAI provider.
      goose.settings = lib.mkIf (cadre.goose.model != null) {
        providers.openai = {
          enabled = true;
          configured = true;
          inherit (cadre.goose) model;
        };
        OPENAI_HOST = lib.mkDefault (
          if cadre.backend == "ollama" then "http://127.0.0.1:11434" else "http://127.0.0.1:9337"
        );
      };
    };
  };
}
