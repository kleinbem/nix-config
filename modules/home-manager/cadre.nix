# Per-user opt-in to the Cadre stack (goose, Block tools, Buzz) with fleet
# defaults. Cadre apps belong here, never in systemPackages: users who don't
# opt in get none of it, and opted-in users share the same store paths.
{
  lib,
  config,
  osConfig ? null,
  ...
}:
let
  cfg = config.modules.cadre;
  host = if osConfig == null then { } else osConfig.my.services.cadre or { };
  hostNode = host.enable or false;
in
{
  options.modules.cadre = {
    enable = lib.mkEnableOption "the Cadre stack (goose, Block builder tools, Buzz CLI) for this user";

    desktop = lib.mkEnableOption "the Cadre desktop apps (Berd, Buzz)";

    model = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = lib.findFirst (_: true) null (host.models or [ ]);
      defaultText = lib.literalExpression "the first of osConfig.my.services.cadre.models, if any";
      example = "Qwen3-Coder-30B-A3B-Instruct-Q4_K_M";
      description = "Model goose's `cadre` and `openai` providers ask the local node for.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.cadre = {
      enable = true;
      desktop.enable = cfg.desktop;
      tools.enable = lib.mkDefault true;
      backend = lib.mkDefault (if hostNode then host.backend or "mesh" else "mesh");
      autoStart = lib.mkDefault false;
      # Where the host runs the node (my.services.cadre), use it and its GPU
      # build instead of a second, CPU-only node on the same port.
      node.enable = lib.mkDefault (!hostNode);
      package = lib.mkIf hostNode host.package;
      models = lib.mkDefault (host.models or [ ]);

      goose.settings = lib.mkIf (cfg.model != null) {
        providers = {
          cadre = {
            enabled = true;
            configured = true;
            inherit (cfg) model;
          };
          # The same local node through goose's OpenAI provider.
          openai = {
            enabled = true;
            configured = true;
            inherit (cfg) model;
          };
        };
        OPENAI_HOST = lib.mkDefault (
          if config.services.cadre.backend == "ollama" then
            "http://127.0.0.1:11434"
          else
            "http://127.0.0.1:9337"
        );
      };
    };
  };
}
