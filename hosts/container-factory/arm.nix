# aarch64 variant of the container factory: imports the full catalogue so
# any container can be moved to an ARM host and picked up from the same
# CI-published manifest (standalone-everywhere, ADR 002 in the meta repo).
{ lib, myInventory, ... }:
{
  imports = [ ./default.nix ];

  # orin-nano is the only aarch64 host running syncthing, and localAddress is
  # baked into the closure; match its IP here so container-parity-orin-nano passes.
  my.containers.syncthing.ip = lib.mkForce "${myInventory.network.nodes.syncthing-orin.ip}/24";
}
