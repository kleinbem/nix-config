# Shared NixOS base modules for both nixosConfigurations (modules/flake/hosts.nix)
# and Colmena nodes (modules/flake/colmena.nix) so `colmena apply` evaluates the
# exact same closure that CI builds and pushes to Attic.
{ inputs, myInventory }:
{
  system,
  extraArgs ? { },
}:
[
  {
    _module.args = {
      inherit myInventory;
      secretFile = import ./secret-file.nix { inherit inputs; };
    }
    // extraArgs;
  }
  inputs.nix-flatpak.nixosModules.nix-flatpak
  {
    nixpkgs = {
      hostPlatform = system;
      config = {
        allowUnfree = true;
        allowUnfreePredicate = _: true;
        android_sdk.accept_license = true;
        # No insecure-package acks here: they sit next to what needs them
        # (openclaw's in nix-presets flake.nix, the container's own
        # nixpkgs), so a stray host-level reference still fails to eval.
      };
    };
  }
]
