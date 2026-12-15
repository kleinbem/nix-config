# What nix-detour's update action checks on the daily lock update
# (maintain.yml), per system: each host's installed packages (home-manager
# users' too) and its toplevel, whose error trace names everything else.
# A package that fails after the update gets held in kleinbem/nix-detour-fleet.
{
  inputs,
  self,
  lib,
  ...
}:
let
  hosts = lib.filterAttrs (
    name: _: !(lib.hasPrefix "container-factory" name)
  ) self.nixosConfigurations;
in
{
  flake = {
    inherit (inputs.nix-detour-fleet.inputs.nix-detour.lib.watch.hosts hosts)
      nixDetourWatch
      nixDetourTargets
      ;
  };
}
