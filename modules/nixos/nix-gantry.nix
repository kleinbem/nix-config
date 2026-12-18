# What nix-gantry leaves to its consumer: the fleet's my.* view of a container
# host. Inert on hosts without nixosModules.host.
{
  config,
  lib,
  options,
  ...
}:
let
  # Decided from the declared options, so hosts without nixosModules.host
  # never look into config.services.
  hasGantryHost = options.services.nix-gantry.host or { } ? enable;
  gantryHost = config.services.nix-gantry.host;
in
{
  config = lib.mkMerge [
    (lib.optionalAttrs hasGantryHost (
      lib.mkIf gantryHost.enable {
        # A default, so a host can still set its own.
        my.network = {
          subnet = lib.mkDefault gantryHost.subnet;
          hostAddress = lib.mkDefault gantryHost.hostAddress;
        };
      }
    ))
    # The presets declare their options under my.containers. Guarded until
    # every host's nix-gantry has the option (v0.5.0).
    # tracking: kleinbem-dev/nix-gantry#78
    (lib.optionalAttrs (options.services.nix-gantry.host or { } ? containerOptions) {
      services.nix-gantry.host.containerOptions = config.my.containers or { };
    })
  ];
}
