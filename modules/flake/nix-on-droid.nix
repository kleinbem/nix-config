{ inputs, self, ... }:
let
  myInventory = import ../../inventory.nix;
  mkDroidPkgs = import inputs.nixpkgs {
    system = "aarch64-linux";
    config.allowUnfree = true;
    overlays = [ inputs.nix-on-droid.overlays.default ];
  };
in
{
  flake.nixOnDroidConfigurations = {
    phone = inputs.nix-on-droid.lib.nixOnDroidConfiguration {
      pkgs = mkDroidPkgs;
      extraSpecialArgs = { inherit inputs self myInventory; };
      modules = [ ../../hosts/phone/default.nix ];
    };

    tablet = inputs.nix-on-droid.lib.nixOnDroidConfiguration {
      pkgs = mkDroidPkgs;
      extraSpecialArgs = { inherit inputs self myInventory; };
      modules = [ ../../hosts/tablet/default.nix ];
    };
  };
}
