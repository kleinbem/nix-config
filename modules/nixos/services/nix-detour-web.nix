{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.my.services.nixDetourWeb;
  inherit (inputs.nix-detour-fleet.inputs) nix-detour;
in
{
  options.my.services.nixDetourWeb = {
    enable = lib.mkEnableOption "the nix-detour web dashboard as a user service behind Caddy";

    user = lib.mkOption {
      type = lib.types.str;
      default = "martin";
      description = "User whose session runs the dashboard; it edits that user's checkouts and uses their gh login.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8385;
      description = "Port the dashboard listens on.";
    };

    listenAddress = lib.mkOption {
      type = lib.types.str;
      default = "0.0.0.0";
      description = "Address the dashboard listens on (the host firewall limits who reaches it).";
    };

    allowedHosts = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "detour.kleinbem.dev" ];
      description = "Host names the reverse proxy forwards the dashboard as.";
    };

    holdsFile = lib.mkOption {
      type = lib.types.str;
      description = "held-packages.json the dashboard reads and edits.";
    };

    prsFile = lib.mkOption {
      type = lib.types.str;
      description = "nixpkgs-prs.json the dashboard reads and edits.";
    };
  };

  config = lib.mkIf cfg.enable {
    # A user service, so gh finds the login in the user's keyring.
    systemd.user.services.nix-detour-web = {
      description = "nix-detour web dashboard";
      wantedBy = [ "default.target" ];
      unitConfig.ConditionUser = cfg.user;
      path = [
        pkgs.gh
        pkgs.git
        config.nix.package
      ];
      serviceConfig = {
        ExecStart = lib.escapeShellArgs (
          [
            (lib.getExe nix-detour.packages.${pkgs.stdenv.hostPlatform.system}.nix-detour)
            "web"
            "--port"
            (toString cfg.port)
            "--bind"
            cfg.listenAddress
            "--holds"
            cfg.holdsFile
            "--prs"
            cfg.prsFile
          ]
          ++ lib.concatMap (h: [
            "--allowed-host"
            h
          ]) cfg.allowedHosts
        );
        Restart = "on-failure";
        RestartSec = 10;
      };
    };
  };
}
