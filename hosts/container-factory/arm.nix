# aarch64 variant of the container factory: imports the full catalogue so
# any container can be moved to an ARM host and picked up from the same
# CI-published manifest (standalone-everywhere, ADR 002 in the meta repo).
{ ... }:
{
  imports = [ ./default.nix ];

  my.containers = { };
}
