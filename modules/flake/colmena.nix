{ inputs, self, ... }:
let
  myInventory = import ../../inventory.nix;
  hostMeta = myInventory.hosts;
  mkBaseModules = import ../../lib/host-base-modules.nix { inherit inputs myInventory; };

  mkNode = name: deployment: {
    inherit deployment;
    imports = mkBaseModules { system = hostMeta.${name}.system; } ++ [
      ../../hosts/${name}/default.nix
      ../nixos/colmena-version-metadata.nix
    ];
  };
in
{
  # Direct flake evaluation: the getFlake evaluator breaks Attic substitution
  # with mismatched version labels (nix-community/colmena#162).
  flake.colmenaHive = inputs.colmena.lib.makeHive self.colmena;

  flake.colmena = {
    meta = {
      nixpkgs = import inputs.nixpkgs { system = "x86_64-linux"; };
      specialArgs = {
        inherit inputs self;
      };
    };

    # Main workstation (deploy locally)
    nixos-nvme = mkNode "nixos-nvme" {
      allowLocalDeployment = true;
      targetHost = null; # Local deployment
    };

    # NVIDIA Jetson Orin Nano
    orin-nano = mkNode "orin-nano" {
      targetHost = hostMeta.orin-nano.ip;
      targetUser = "martin";
      buildOnTarget = true; # Build natively on the Orin Nano itself to avoid slow QEMU cross-compilation on the workstation
      inherit (hostMeta.orin-nano) tags;
    };

    # Raspberry Pi 5 nodes
    core-pi = mkNode "core-pi" {
      targetHost = hostMeta.core-pi.ip;
      targetUser = "martin";
      buildOnTarget = false; # Evaluates on workstation, fetches from Attic, pushes via SSH
      inherit (hostMeta.core-pi) tags;
    };
    hass-pi = mkNode "hass-pi" {
      targetHost = hostMeta.hass-pi.ip;
      targetUser = "martin";
      buildOnTarget = false;
      inherit (hostMeta.hass-pi) tags;
    };
    nasbook = mkNode "nasbook" {
      targetHost = hostMeta.nasbook.ip;
      targetUser = "martin";
      inherit (hostMeta.nasbook) tags;
    };

    mac-mini = mkNode "mac-mini" {
      targetHost = hostMeta.mac-mini.ip;
      targetUser = "martin";
      buildOnTarget = false; # same x86_64 arch as nixos-nvme — fast native build, push via SSH
      inherit (hostMeta.mac-mini) tags;
    };
  };
}
