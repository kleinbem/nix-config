# Architecture

High-level consumer flake architecture, module boundaries, and ground-truth generation pipeline for `nix-config`.

## System Overview

```mermaid
flowchart LR
  Inv["inventory.nix + personas.nix"] --> Hosts["hosts/{name}/ (Per-Machine Configurations)"]
  Modules["modules/nixos/ (Switchboard my.* Modules)"] --> Hosts
  HM["modules/home-manager/ + users/{name}/"] --> Hosts
  Flake["flake.nix + modules/flake/"] --> Hosts
  Inputs["Sibling Flakes (nix-presets, nix-packages, nix-hardware, nix-detour-fleet, nix-gantry)"] --> Flake
  Hosts --> Survey["just dev::sync-agent (nix-surveyor)"]
  Survey --> Docs["docs/{INFRASTRUCTURE.yaml,OPTIONS.md,IMPORTS.md,REVDEPS.md,SYSTEM_REFERENCE.md,surveyor-index.json}"]
  Hosts --> Timers["Autonomous Maintenance (fleet-housekeeping.nix, unattended-work.nix)"]
```

## Layout & Key Entry Points

| Path | Role | Key Entry Points |
|---|---|---|
| `flake.nix`, `modules/flake/` | Root `flake-parts` composition assembling all NixOS hosts, Home-Manager configs, checks, and dev tools. | `flake.nix`, `modules/flake/` |
| `inventory.nix` | Master host, network, and service inventory shared across NixOS and OpenWrt IaC. | `inventory.nix` |
| `hosts/` | Per-host declarations importing modules and opting into `my.*` options (`hosts/nixos-nvme/` also hosts fleet timers `fleet-housekeeping.nix` and `unattended-work.nix`). | `hosts/nixos-nvme/fleet-housekeeping.nix`, `hosts/nixos-nvme/unattended-work.nix` |
| `modules/nixos/`, `modules/home-manager/` | Switchboard system and user modules (root schema in `modules/nixos/options.nix`). | `modules/nixos/options.nix` |
| `users/` | Per-user Home-Manager and system-level user slices. | `users/` |
| `docs/` | Generated ground-truth fleet manifests (`docs/INFRASTRUCTURE.yaml`, `docs/OPTIONS.md`, `docs/IMPORTS.md`, `docs/REVDEPS.md`, `docs/SYSTEM_REFERENCE.md`, `docs/surveyor-index.json`). | `docs/INFRASTRUCTURE.yaml`, `docs/OPTIONS.md` |
| `pki/`, `tests/` | Fleet PKI assets and automated evaluation/integration tests. | `pki/`, `tests/` |

## Invariants

1. **Opt-out Switchboard:** Custom options live under `my.*` (NixOS) and `modules.*` (Home-Manager) and default to `enable = false`; hosts and users explicitly opt in.
2. **Generated ground truth:** `docs/INFRASTRUCTURE.yaml`, `docs/OPTIONS.md`, `docs/IMPORTS.md`, `docs/REVDEPS.md`, `docs/SYSTEM_REFERENCE.md`, and `docs/surveyor-index.json` are regenerated deterministically via `just dev::sync-agent`, never hand-edited.
3. **Preflight before push:** `just dev::preflight` verifies formatting, pre-commit checks, and host evaluations before pushing to `main` so CI cache builds stay green.
4. **Fleet-wide autonomous upkeep:** `hosts/nixos-nvme/fleet-housekeeping.nix` (read-only weekly scout) and `hosts/nixos-nvme/unattended-work.nix` (bounded issue worker) keep all active fleet repositories continuously audited.
