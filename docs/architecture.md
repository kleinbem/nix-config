# Architecture — nix-config

```mermaid
flowchart LR
  Inv["inventory.nix + personas.nix + lib/known-hosts.nix"] --> Hosts["hosts/* (NixOS, RPi5, Orin)"]
  Schema["modules/nixos/options.nix (my.* Switchboard)"] --> SysMods["modules/nixos/*"]
  SysMods --> Hosts
  HmMods["modules/home-manager/*"] --> Users["users/*"]
  Users --> Hosts
  Hosts --> Checks["modules/flake/checks.nix (pre-commit-check, script-tests, VM tests)"]
  Scanners["scripts/_infra_scanners.py + scripts/_fleet.py"] --> Gen["scripts/generate-infra-yaml.py + scripts/generate-system-reference.py"]
  Gen --> Docs["docs/INFRASTRUCTURE.yaml + docs/SYSTEM_REFERENCE.md"]
```

## Components

| Component | Purpose | Key Files |
|---|---|---|
| Fleet Inventory & Trust | Single source of truth for host IPs, subnets, container ports/domains, Tang servers, personas, and SSH host keys. | `inventory.nix`, `personas.nix`, `lib/known-hosts.nix` |
| Switchboard Modules | Opt-in (`enable = false` by default) NixOS (`my.*`) and Home-Manager (`modules.*`) feature modules. | `modules/nixos/options.nix`, `modules/nixos/core.nix`, `modules/nixos/desktop.nix`, `modules/home-manager/dev.nix` |
| Hosts & Users | Per-machine NixOS configurations (including central `container-factory`) and per-user Home-Manager slices. | `hosts/`, `users/` |
| Ground-Truth Doc Pipeline | Pure source-tree scanners + Nix evaluators generating AI/human fleet references (`just dev::sync-agent`). | `scripts/_infra_scanners.py`, `scripts/_fleet.py`, `scripts/generate-infra-yaml.py`, `scripts/generate-system-reference.py`, `docs/INFRASTRUCTURE.yaml`, `docs/OPTIONS.md`, `docs/IMPORTS.md`, `docs/REVDEPS.md`, `docs/SYSTEM_REFERENCE.md`, `docs/surveyor-index.json` |
| Verification & Checks | Flake-parts checks running `pre-commit-check`, Python/Go `script-tests`, `nix-surveyor lint`, and NixOS VM tests. | `modules/flake/checks.nix`, `scripts/tests/test_fleet.py`, `scripts/tests/test_infra_scanners.py`, `tests/` |

## Invariants

1. **Opt-out by default:** Every `my.*` and `modules.*` feature defaults to `enable = false`; hosts opt in explicitly.
2. **Central container builds (ADR-002):** Target hosts normally consume container closures built centrally by `hosts/container-factory/` via `nix-gantry`; the opt-in `github-runner` on `nixos-nvme` (`hosts/nixos-nvme/containers.nix`) is the explicit exception built on-host and excluded from `hosts/container-factory/default.nix`.
3. **Evaluated ground truth:** Regenerate `docs/INFRASTRUCTURE.yaml`, `docs/OPTIONS.md`, `docs/IMPORTS.md`, `docs/REVDEPS.md`, `docs/SYSTEM_REFERENCE.md`, and `docs/surveyor-index.json` via `just dev::sync-agent` after module or inventory changes.
