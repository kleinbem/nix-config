# Fleet Architecture Overview

High-level architecture and integration guide for the entire kleinbem infrastructure fleet.

---

## The Fleet at a Glance

```
                            kleinbem Fleet
                      ══════════════════════════════

CONDUCTOR REPOS (Meta-orchestrators)
├─ nix/                    (Nix/NixOS orchestrator)
├─ openwrt/                (Router orchestrator)
└─ kleinbem/               (Fleet hub, repos.nix, jj-fleet)

NIXOS REPOS (Real work happens here)
├─ nix-config              (NixOS configs: hosts, modules, users)
├─ nix-devshells           (Dev environments, pre-commit hooks)
├─ nix-presets             (Reusable service/desktop bundles)
├─ nix-hardware            (Hardware profiles, device quirks)
├─ nix-packages            (Custom package overlays)
├─ nix-templates           (Flake templates for new projects)
└─ kleinbem-secrets        (Encrypted fleet secrets: sops+age)

OPENWRT REPOS
├─ openwrt-builder         (OpenWrt firmware: BPI-R4 release)
└─ openwrt-config          (Runtime config: Ansible playbooks)

META REPOS
├─ github-config           (Terraform: org settings, rulesets)
└─ kleinbem-site           (SvelteKit site on Cloudflare Pages: www.kleinbem.dev)
```

---

## Device Deployment Matrix

```
Tier                Devices              Deployment     Config Repo
────────────────────────────────────────────────────────────────────
Workstation         nixos-nvme           comin (nightly) nix-config
                    mac-mini             comin           nix-config

Edge Hub            core-pi              comin           nix-config
                    (always online)

Edge Nodes          orin-nano            comin           nix-config
                    nasbook              comin           nix-config
                    hass-pi              comin           nix-config

Mobile              phone, tablet        Nix on Droid    nix-config
                    (local only)

Routers             core-gateway         Ansible         openwrt-config
                    ap-upstairs          Ansible         openwrt-config
```

---

## Repository Relationships

### Data Flow

```
                          git commit
                             ↓
                    GitHub (kleinbem org)
                             ↓
                    GitHub Actions (CI)
                             ↓
                    Attic cache (core-pi)
                             ↓
                Devices (pull + activate)
```

### Dependency Graph

```
nix-config (primary config)
    ├─ imports: nix-hardware (device quirks)
    ├─ imports: nix-presets (service bundles)
    ├─ imports: nix-devshells (home-manager)
    ├─ imports: nix-packages (overlays)
    └─ secrets: kleinbem-secrets (encrypted)

nix/ (conductor)
    └─ links to: nix-config, nix-devshells, nix-presets, etc.

openwrt-config (router config)
    ├─ imports: openwrt-builder (firmware)
    └─ secrets: kleinbem-secrets (encrypted)

github-config (GitHub org)
    └─ Terraform-manages: all kleinbem org repos
```

---

## Data Centers & Networking

### Physical Layout

```
LAN: 10.0.0.0/24 (wired infrastructure)
├─ 10.0.0.1    = core-gateway (BPI-R4, main router)
├─ 10.0.0.2    = ap-upstairs (BPI-R4, AP/extender)
├─ 10.0.0.5    = nixos-nvme (workstation, x86_64)
├─ 10.0.0.15   = orin-nano (NVIDIA Jetson, aarch64)
├─ 10.0.0.16   = mac-mini (x86_64, legacy hardware)
├─ 10.0.0.21   = hass-pi (Raspberry Pi 5, aarch64, Home Assistant)
├─ 10.0.0.22   = core-pi (Raspberry Pi 5, aarch64, hub)
└─ 10.0.0.30   = nasbook (QNAP NAS, x86_64)

Container Subnets (on each host):
├─ core-pi     → 10.85.48.0/24 (Caddy, ntfy, attic, etc.)
├─ mac-mini    → 10.85.50.0/24 (monitoring, persona runtime)
└─ nasbook     → 10.85.47.0/24 (paperless, backup, etc.)

Mesh Network (NetBird, WireGuard):
├─ All hosts have stable mesh IPs (100.117.X.X range)
├─ Provides: encrypted inter-host communication
└─ Fallback: when LAN routing is unavailable
```

### Internet Boundary

```
Public Internet
        ↓
Cloudflare (DDoS protection, DNS)
        ↓
Cloudflare Tunnel (core-pi)
        ↓
Caddy (reverse proxy)
        ↓
Container Network
        ↓
Internal Services
```

---

## Configuration Hierarchy

### By Device Type (Tiers)

```
All Devices
    ↓
Tier-Specific Base
├─ Workstation (workstation.nix + modules/nixos/default.nix → workstation-bundle.nix)
├─ Edge Hub (rpi5-node.nix → base.nix + headless.nix)
├─ Edge Node (base.nix + headless.nix + role-specific)
└─ Mobile (minimal: nix + ca-certs)
    ↓
Device-Specific Customization
```

### By Function

```
Shared Modules
├─ base.nix               (users, ssh, security)
├─ networking.nix        (interfaces, firewall)
├─ security/            (hardening, sudo, ssh, usbguard, clamav, airlock)
├─ audit.nix             (audit rules)
├─ persistence.nix       (impermanence setup)
├─ clevis-initrd.nix     (encrypted boot)
├─ nix-gantry host.nix   (container networking, auto-update; separate flake)
├─ desktop.nix           (GNOME, GUI apps)
├─ audio.nix             (pipewire, ALSA)
└─ + 20+ more specialized modules

Home-Manager Modules
├─ git configuration
├─ terminal setup
├─ VSCode configuration
├─ security tools
└─ + 15+ user-specific modules
```

---

## Secrets Management

### Encryption Strategy

```
Plaintext Secret (in memory, never on disk)
    ↓
age encryption (lightweight, modern)
    ↓
sops YAML file (human-readable encrypted format)
    ↓
Git commit (encrypted file safe to push)
    ↓
NixOS activation (sops-install-secrets decrypts with the host's age key)
    ↓
/run/secrets/* (ephemeral, cleaned on reboot)
    ↓
Service/container access (environment variable or file path)
```

### Key Distribution

```
YubiKey (SSH FIDO2)
    ├─ Used for: git signing
    └─ Location: with user (personal device)

YubiKey age identities (primary + backup, age-plugin-yubikey)
    ├─ Used for: editing secrets with sops
    └─ The master keys: no software copy exists

SSH host keys
    ├─ Used for: decrypt at activation time
    └─ Location: /etc/ssh/ssh_host_*_key
```

---

## Deployment Pipeline

### Local Development

```
Edit config (in a jj workspace)
    ↓
`just dev::preflight` (format, pre-commit-check, nixos-nvme eval)
    ↓
`just dev::check-hosts` (evaluate every host)
    ↓
`jj describe` (create commit, signs via YubiKey)
```

### Land on main

```
`jj git push` + PR (auto-merge)
    ↓
main (signed commits, required checks)
    ↓
build-all builds the hosts and pushes to Attic
(nixos-nvme in build-nvme)
    ↓
promote-production moves `production` once the closures are cached
```

### Device Deployment

- Every host runs **comin**: it polls `production`, checks the signature and switches.
- **nixos-nvme** holds the switch until its nightly `deployAt` window (from 04:00), or switches by hand with `just dev::apply`.
- **Canary:** a signed `testing-<host>` branch on top of `production` deploys to that host only (comin rejects unsigned heads). On nixos-nvme test with `just dev::apply`.
- **Rollback:** revert in a PR, or pick the previous generation on the host.

core-gateway and the APs run OpenWrt and deploy through openwrt-config. Details: DEPLOYMENT-STRATEGY.md.

---

## Service Distribution

### By Device

```
nixos-nvme (Workstation)
├─ Desktop (GNOME)
├─ Development tools (nixvim, VSCode)
├─ Containers (various experimental)
├─ GitHub runner (CI builds)
└─ Home-Manager (full setup)

core-pi (Edge Hub)
├─ Caddy (reverse proxy, edge entry point)
├─ Attic (binary cache, critical infrastructure)
├─ ntfy (push notifications, deploy signal)
├─ crowdsec (intrusion detection)
├─ authentik (SSO gateway)
├─ dashboard (landing page)
└─ + 5-10 more containers

mac-mini (Desktop + Monitoring)
├─ GNOME Remote Desktop (GUI access)
├─ monitoring (VictoriaMetrics + Grafana)
├─ persona-runtime (AI agents, multi-user)
├─ Open WebUI (LLM chat interface)
└─ + containers for monitoring/obs

nasbook (NAS + Data)
├─ Paperless (document management)
├─ agent-team (team collaboration tools)
├─ syncthing (file sync)
├─ backup (restic, rclone)
├─ qdrant (vector database)
└─ loki (log aggregation)

orin-nano (AI Edge)
├─ AI inference workloads
├─ Jetson-specific optimizations
├─ Low-power optimization
└─ Experimental containers

core-gateway (Router)
├─ OpenWrt (BPI-R4 firmware)
├─ WireGuard (VPN, mesh)
├─ DHCP/DNS
├─ Firewall (nftables)
└─ VLAN management

ap-upstairs (Wireless AP)
├─ 5GHz/2.4GHz Wi-Fi
├─ VLAN bridges
└─ Mesh coordination (WireGuard)
```

---

## Build & Cache System

### Local Builds

```
Developer
    ↓
`nixos-rebuild build` (local machine)
    ↓
Derivations evaluated (flake.nix + inputs)
    ↓
Store paths (/nix/store/...)
    ↓
Ready to deploy
```

### Cache Workflow (Attic)

```
CI (GitHub Actions)
    ↓
Build all device configs
    ↓
Push to Attic cache (core-pi)
    ↓
Devices pull from cache (faster than rebuilding)
    ↓
promote-production publishes the container manifest;
container hosts' nix-gantry `update-containers` timer pulls it nightly
```

### Fallback Chain

```
Try: Attic cache (fast)
    ↓
Fall back to: substituters in nix.conf
    ↓
Fall back to: build locally (slow, CPU intensive)
```

---

## Home-Manager Integration

### User Provisioning

```
Users defined in:
├─ users/martin/   (primary)
├─ users/dhirujaan/ (secondary)
├─ users/juan/
├─ users/michael/
└─ + others (stubs)

Each has:
├─ nixos.nix (NixOS-level config)
└─ home.nix (Home-Manager config)

Applied when:
├─ Device includes: `${self}/users/martin/nixos.nix`
└─ Device sets: `home-manager.users.martin = { imports = [...]; };`
```

### Home-Manager Modules

```
home-manager/default.nix (aggregator, like nixos/default.nix)
├─ dev.nix (development environment)
├─ vscode.nix (VSCode setup)
├─ nixvim.nix (Neovim config)
├─ security.nix (security tools)
├─ syncthing.nix (file sync)
└─ + from nix-presets (git, terminal, desktop, etc.)
```

---

## Monitoring & Observability

### Current Setup

```
Monitoring Container (mac-mini, 10.85.50.2)
    ├─ VictoriaMetrics (metrics collection)
    ├─ Grafana (visualization)
    └─ Scrapes node exporters: `nodeTargets` in hosts/mac-mini/default.nix

Logging Stack (nasbook)
    ├─ Loki (log aggregation)
    └─ Scrapes: all device logs
```

---

## Cross-Repo Coordination

### repos.nix (Single Source of Truth)

Located: `kleinbem/repos.nix`

Defines:
```nix
{
  "nix-config" = {
    url = "github:kleinbem/nix-config";
    branch = "main";
  };
  "openwrt-config" = { ... };
  # ... every repo in the fleet
}
```

Used by:
- `jj-fleet.sh` (fleet-wide commands)
- `just status-all` (see all repos)
- CI/CD (orchestrate across repos)
- Bootstrapping (`just bootstrap`)

### Fleet Commands

```bash
# From any repo in workspace:
just status-all              # See all repos + uncommitted changes
just diff-all                # See diffs across fleet
just remote-ci               # Check CI status GitHub-wide
just push-all                # Push all repos
just sign-unsigned           # Sign all unsigned commits
just ship-all "msg"          # Save + sign + push all at once
```

---

## Integration Patterns

### Inputs (Dependencies on Other Repos)

```nix
# nix-config flake.nix
inputs.nix-hardware = {
  url = "github:kleinbem/nix-hardware";
  inputs.nixpkgs.follows = "nixpkgs";
};

inputs.nix-presets = {
  url = "github:kleinbem/nix-presets";
  inputs.nixpkgs.follows = "nixpkgs";
};

# nix-presets flake.nix
inputs.nix-devshells = {
  url = "github:kleinbem/nix-devshells";
  inputs.nixpkgs.follows = "nixpkgs";
};
```

### Version Coordination

```
nixpkgs version pinned in: nix-devshells/flake.nix (source of truth)
↓
All other repos follow via: inputs.nixpkgs.follows = "nixpkgs"
↓
Synchronized across fleet
↓
CI audit-versions detects drift
```

---

## Safe Change Patterns

### Adding a New Device

```
1. Add to inventory.nix (this repo)
2. Create hosts/<device>/ directory
3. Follow DEVICE-TIERS.md template
4. Install from USB (just deployment::*-install-usb, see BACKUP-RECOVERY.md), then comin takes over
5. Update device roster (DEVICE-TIERS.md status matrix)
```

### Adding a New Service

```
1. Create in nix-presets (if reusable) or nix-config (if one-off)
2. Define sops.secrets (if needed)
3. Check: just dev::check-hosts
4. Optional canary: a signed testing-<host> branch on one host
5. Land it; hosts deploy it from production (DEPLOYMENT-STRATEGY.md)
```

### Rotating Secrets

```
1. In kleinbem-secrets: sops nix/per-host/<host>.yaml (or shared.yaml, per-container/<name>.yaml)
2. Land the change in kleinbem-secrets
3. In nix-config: nix flake update kleinbem-secrets, land it in a PR
4. Hosts deploy it from production
5. Restart or reload any service whose sops secret/template has no `restartUnits` (e.g. `garage.service`)
6. Verify in logs that new credentials work
```

---

## Disaster Recovery

### If Core-Pi Down (Cache Lost)

```
1. Devices with requireCache (comin max-jobs = 0) cannot pull or build automatically
2. For emergency updates, deploy manually (e.g. `just deployment::deploy <host>` or on-host
   `sudo nixos-rebuild switch --option substituters "https://cache.nixos.org" --option max-jobs auto`)
3. Recover core-pi from backup
```

### If Gateway Down (No Internet)

```
1. Mesh network still works (NetBird)
2. Internal communication unaffected
3. External services unreachable (until recovered)
4. Boot to recovery/serial console
5. Restore from OpenWrt backup
```

### If NixOS Config Broken

```
1. Manually roll back on the host: pick the previous generation in the boot menu,
   or run `sudo nixos-rebuild switch --rollback` (rollback is not automatic)
2. Land a revert PR (`jj revert -r <bad> -o @`); hosts deploy it from production
3. Rollback procedure documented in DEPLOYMENT-STRATEGY.md
```

---

## Documentation Map

| Document | Purpose | Audience |
|----------|---------|----------|
| DEVICE-TIERS.md | Tier definitions & setup | New maintainers |
| MODULE-ORGANIZATION.md | Module patterns | Developers |
| CONTAINER-HOST-SETUP.md | Container hosting | Ops, developers |
| TROUBLESHOOTING.md | Diagnostics | Operators |
| SECRETS-MANAGEMENT.md | Secure secrets | Security-conscious maintainers |
| DEPLOYMENT-STRATEGY.md | Safe rollout | Release engineers |
| FLEET-ARCHITECTURE.md | System overview | All (this doc) |

---

## Key Design Principles

1. **Jj-first VCS** — All commits signed, auditable history
2. **Declarative infrastructure** — NixOS + Terraform for all config
3. **Pull deployment** — hosts deploy signed `production` heads after CI caches them
4. **Secrets encrypted at rest** — sops + age, decrypted only at activation
5. **Cache-first builds** — Attic for fast deployments
6. **Manual generation rollback** — Previous generations stay available in the boot menu and via `nixos-rebuild switch --rollback`
7. **Cross-repo coordination** — repos.nix as single source of truth
8. **Documented operations** — Procedures for all common tasks

