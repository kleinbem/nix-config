# nix-config

Primary consumer flake. Owns hosts, users, system modules, the inventory, and ground-truth docs.

## Before editing

1. **`docs/INFRASTRUCTURE.yaml`** (or `~/Develop/github.com/kleinbem/INFRASTRUCTURE.yaml`) — **Primary Ground Truth**. The complete, evaluated, cross-repo AI manifest containing hosts, Disko storage, network subnets, container services, system modules, personas, and secrets. **Read this first** to get the full picture of the fleet.
2. **`docs/OPTIONS.md`** — evaluated index of every `my.*` (NixOS) and `modules.*` (home-manager) option by feature: declaration site, which files set it, and where it is enabled. Grep this to see blast radius. **`docs/surveyor-index.json`** has the same per option and per file, for `jq` and scripts.
3. **`docs/IMPORTS.md`** — auto-generated per-host import map (modules, presets, hardware, users) plus reverse index. Use when editing a module that has no `my.*` options.
   **`docs/REVDEPS.md`** — evaluated module graph: every file each host and home-manager user loads, transitive imports included. Grep a path to see who a change reaches.
4. **`docs/SYSTEM_REFERENCE.md`** — high-level human overview of nixpkgs revisions, managed hosts, active services.
5. **`inventory.nix`** — master source for NixOS *and* OpenWrt infrastructure. Hosts referenced here.

All ground-truth docs regenerate via `just dev::sync-agent` (run from repo root).

## Layout

| Path | What lives here |
|---|---|
| `hosts/<name>/` | Per-machine config. Imports modules, opts into `my.*` options. |
| `users/<name>/` | Home-Manager config per user. `nixos.nix` is the system-level slice. |
| `modules/nixos/` | System modules (Switchboard pattern — see local AGENTS.md). |
| `modules/home-manager/` | User-level modules (same pattern). |
| `modules/flake/` | flake-parts modules. |
| `pki/`, `tests/` | Supporting material. |

## Conventions

- Every option lives under `my.*` (see `modules/nixos/options.nix` for the root schema).
- Hosts default to opt-out (`enable = false`); they must explicitly opt in.
- Group attribute sets: never repeat `my.x.y` prefixes — use `my = { x.y = …; };`.
- After changing modules, regenerate the options index: `just dev::sync-agent`.
- Before pushing to `main`, run `just dev::preflight` (formatting, CI's `pre-commit-check`, host evaluation). A red check stops CI from building and caching, so every device then builds locally.
- Before opening a PR, run the `fleet-housekeeping` 9-question short pass over your diff (shortest solution, dead code/deps, cheap perf wins, design, docs sync, attacker-view security).
- Prefix external issue/PR references with `upstream:` or `tracking:` (`upstream: Owner/repo#N`). Never put `fix`/`closes`/`resolves` (with or without a colon, including noun phrases like `"Upstream fix:"`) right before an external link in comments, commit messages, or PR bodies: squash-merge uses `PR_BODY` and GitHub auto-closes the upstream issue or PR.
- Commit in your own jj workspace (`just jj::ws-new nix-config <name>` from a conductor), not in the primary checkout another session may be using.

## Protected paths (human review required)

Unattended runs must open `--draft` PRs without auto-merge for changes touching:
- `inventory.nix`, `lib/known-hosts.nix`, `personas.nix`
- `modules/nixos/clevis-initrd.nix`, `modules/nixos/zero-trust.nix`, `modules/nixos/persistence.nix`, `modules/nixos/security/`
- `hosts/*/secrets.nix`, `hosts/*/disko.nix`
- `hosts/nixos-nvme/unattended-work.nix`, `hosts/nixos-nvme/fleet-housekeeping.nix`, `hosts/nixos-nvme/pr-shepherd.nix`, `hosts/nixos-nvme/steward-findings.nix`
- `.github/workflows/` and `AGENTS.md`
