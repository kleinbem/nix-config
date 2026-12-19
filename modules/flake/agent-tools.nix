{ inputs, ... }:
{
  perSystem =
    { pkgs, ... }:
    let
      nix-surveyor = pkgs.python3Packages.callPackage "${inputs.nix-surveyor}/package.nix" { };
    in
    {
      # legacyPackages, not packages: images.nix's container-factory eval
      # forces `packages`, which would make these slow.
      legacyPackages = {
        # `just dev::impact` / `dev::lint-conventions`; config in nix-surveyor.toml.
        inherit nix-surveyor;
        # Pinned python for scripts/sync-agent-context.sh, independent of PATH:
        # pyyaml for generate-infra-yaml.py, nix-surveyor (library and
        # bin/nix-surveyor) for the indexes and the fleet scripts' parser,
        # pytest for `just dev::test-python`.
        agent-python = pkgs.python3.withPackages (p: [
          p.pyyaml
          p.pytest
          nix-surveyor
        ]);
      };
    };
}
