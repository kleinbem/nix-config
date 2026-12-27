"""Pure filesystem scanners for nix-config's INFRASTRUCTURE.yaml generator.

These helpers inspect Nix source trees (host secrets, Disko storage profiles,
container opt-ins, system/home-manager module catalogs) without invoking
`nix eval`, keeping them fast and deterministically unit-testable.
"""

from __future__ import annotations

import re
from collections.abc import Callable, Sequence
from pathlib import Path
from typing import Any, Protocol


class _Declaration(Protocol):
    namespace: str


_ATTR_NAME = re.compile(r'^\s*"?([A-Za-z0-9_-][A-Za-z0-9_.-]*?)"?\s*(?:=|\.[A-Za-z])')


def scan_host_containers(
    nix_config: Path, *, presets_dir: Path | None = None
) -> dict[str, list[str]]:
    """Containers enabled per host, limited to names nix-presets declares when
    it is checked out (keeps option blocks like `oidc`/`tls` out)."""
    from _fleet import META_ROOT, container_map, preset_container_names

    known = preset_container_names(
        presets_dir if presets_dir is not None else META_ROOT / "nix-presets"
    )
    result: dict[str, list[str]] = {}
    for host, state in container_map(nix_config).items():
        enabled = sorted(
            c for c, on in state.items() if on and (not known or c in known)
        )
        if enabled:
            result[host] = enabled
    return result


def _scan_set(lines: list[str], i: int, depth: int, names: set[str] | None) -> int:
    """Walk an attrset opened before line i; add its depth-1 names to `names`."""
    while i < len(lines) and depth > 0:
        line = lines[i].split("#", 1)[0]
        if names is not None and depth == 1:
            m = _ATTR_NAME.match(line)
            if m and not line.lstrip().startswith("//"):
                names.add(m.group(1).split(".", 1)[0])
        depth += line.count("{") - line.count("}")
        i += 1
    return i


def _secret_block_names(txt: str) -> set[str]:
    """Top-level names in each `secrets = { ... }` block.

    Tracks brace depth, so a secret's own fields (`owner`, `mode`, the body of
    `name = lib.mkIf cond { ... }`) aren't taken for secrets. Follows the
    `// { ... }` and `// lib.optionalAttrs cond { ... }` merges after the
    block, past comments and one-line merges; other multi-line merges (a
    `lib.mapAttrs` template) are stepped over.
    """
    names: set[str] = set()
    lines = txt.splitlines()
    i = 0
    while i < len(lines):
        if not re.search(r"\bsecrets\s*=\s*\{\s*$", lines[i].split("#", 1)[0]):
            i += 1
            continue
        i = _scan_set(lines, i + 1, 1, names)
        while i < len(lines):
            line = lines[i].split("#", 1)[0].strip()
            if not line:
                i += 1
                continue
            if not line.startswith("//"):
                break
            opens = line.count("{") - line.count("}")
            if opens <= 0:  # `// openWebUiOidc.secrets`
                i += 1
                continue
            same_level = re.match(r"^//\s*(lib\.optionalAttrs\b.*)?\{$", line)
            i = _scan_set(lines, i + 1, opens, names if same_level else None)
    return names


def scan_host_secrets(nix_config: Path) -> dict[str, list[str]]:
    """Scan each host for sops.secrets references."""
    hosts_dir = nix_config / "hosts"
    result: dict[str, list[str]] = {}
    if not hosts_dir.is_dir():
        return result

    for host_dir in sorted(hosts_dir.iterdir()):
        if not host_dir.is_dir():
            continue
        secrets = set()
        for nix_file in host_dir.glob("*.nix"):
            try:
                txt = nix_file.read_text(encoding="utf-8", errors="ignore")
            except OSError:
                continue
            for m in re.finditer(r"sops\.secrets\.([a-zA-Z0-9_-]+)", txt):
                secrets.add(m.group(1))
            secrets.update(_secret_block_names(txt))
        if secrets:
            result[host_dir.name] = sorted(secrets)
    return result


def scan_host_disko(nix_config: Path) -> dict[str, dict[str, Any]]:
    """Inspect storage & disko configs per host."""
    hosts_dir = nix_config / "hosts"
    storage_info: dict[str, dict[str, Any]] = {}
    if not hosts_dir.is_dir():
        return storage_info
    for host_dir in sorted(hosts_dir.iterdir()):
        if not host_dir.is_dir():
            continue
        h_name = host_dir.name
        info: dict[str, Any] = {
            "framework": "Disko",
            "root_filesystem": "tmpfs (impermanence, wiped on boot)",
            "persist_paths": ["/nix/persist"],
            "bootloader": "systemd-boot (UEFI)",
            "encryption": "LUKS with Clevis initrd NBDE Tang unlock",
        }
        if h_name in ("core-gateway", "ap-upstairs"):
            info = {
                "framework": "OpenWrt MTD / SquashFS + overlayfs",
                "bootloader": "U-Boot",
                "storage_type": "eMMC / SPI NAND",
            }
        elif h_name in ("core-pi", "hass-pi"):
            info = {
                "framework": "Disko (rpi5-disko.nix)",
                "root_filesystem": "tmpfs (impermanence)",
                "persist_paths": ["/nix/persist"],
                "bootloader": "RPi EEPROM + UEFI Direct Boot",
                "encryption": "LUKS with Clevis initrd NBDE Tang unlock",
            }
        elif h_name in ("phone", "tablet"):
            info = {
                "framework": "Nix-on-Droid (proot userland)",
                "storage_type": "Android internal storage (/data/data/com.termux.nix)",
                "bootloader": "Android bootloader",
            }
        elif h_name == "orin-nano":
            info = {
                "framework": "Disko",
                "root_filesystem": "tmpfs (impermanence)",
                "persist_paths": ["/nix/persist"],
                "bootloader": "NVIDIA Tegra U-Boot / UEFI",
                "encryption": "LUKS with Tang unlock",
            }
        storage_info[h_name] = info
    return storage_info


def build_system_modules(
    nix_config: Path,
    *,
    declarations_fn: Callable[[Path], Sequence[_Declaration]] | None = None,
) -> dict[str, Any]:
    """Catalog top-level NixOS system modules and their declared option namespaces."""
    if declarations_fn is None:
        from nix_surveyor.parse import declarations_in_file

        declarations_fn = declarations_in_file

    modules_dir = nix_config / "modules" / "nixos"
    catalog: dict[str, Any] = {}

    module_descriptions = {
        "core.nix": "Base NixOS settings, locale, nix-daemon, nixpkgs flakes, zsh, sudo.",
        "base.nix": "Foundational system layer, experimental-features, default sops settings.",
        "options.nix": "Root Switchboard schema declaration for options.my.",
        "security/": "Core security settings, kernel hardening, sudo rules, auditd.",
        "ai-hardening.nix": "Airlock container network egress filtering (nftables/firewall rules to restrict AI agent egress).",
        "persistence.nix": "Impermanence engine: binds state from the /nix/persist Btrfs subvolume into the tmpfs root /.",
        "clevis-initrd.nix": "Clevis NBDE network-bound disk encryption unlock during initrd stage via Tang servers.",
        "audio.nix": "PipeWire sound server, low-latency pro-audio, Jabra USB headset smart button integration.",
        "desktop.nix": "Desktop environments (GNOME, Wayland/Hyprland), display manager.",
        "virtualisation.nix": "systemd-nspawn container engine, libvirtd/KVM, bridge cbr0.",
        "backup.nix": "Host-side restic backup engine integration.",
        "zero-trust.nix": "Zero-trust network policy (SSH only from personal-devices, drop raw LAN).",
        "rpi5-node.nix": "Raspberry Pi 5 kernel, firmware, EEPROM, and DTB configuration.",
        "rpi5-disko.nix": "Disko layout for Raspberry Pi 5 NVMe.",
        "data-disk.nix": "Dedicated persistent storage disk mounts (/data).",
        "workstation.nix": "Complete workstation bundle (imports desktop, audio, virtualisation, dev tools).",
    }

    if modules_dir.is_dir():
        for f in sorted(modules_dir.glob("*.nix")):
            desc = module_descriptions.get(f.name, "NixOS system module.")
            decls = declarations_fn(f)
            catalog[f.name] = {
                "file": f"nix-config/modules/nixos/{f.name}",
                "purpose": desc,
                "declared_options": [d.namespace for d in decls],
            }

    return catalog


def build_home_manager_catalog(nix_config: Path) -> dict[str, Any]:
    """Catalog Home-Manager modules and configured users."""
    hm_dir = nix_config / "modules" / "home-manager"
    users_dir = nix_config / "users"
    catalog: dict[str, Any] = {"modules": {}, "users": {}}

    hm_descriptions = {
        "gnome.nix": "GNOME desktop settings, extensions, keybindings, dconf.",
        "vscode.nix": "VS Code editor extensions and workspace settings.",
        "nixvim.nix": "Declarative Neovim configuration.",
        "ai-agents.nix": "Local AI agent CLI tools (Claude Code, Antigravity, Aider, OpenClaw).",
        "dev.nix": "Developer tools, Git, compilers, direnv, shells.",
        "syncthing.nix": "User-level Syncthing tray / synchronization daemon.",
        "security.nix": "GPG / SSH agent configuration.",
    }

    if hm_dir.is_dir():
        for f in sorted(hm_dir.glob("*.nix")):
            catalog["modules"][f.name] = {
                "file": f"nix-config/modules/home-manager/{f.name}",
                "purpose": hm_descriptions.get(f.name, "Home-Manager user module."),
            }

    if users_dir.is_dir():
        for u in sorted(users_dir.iterdir()):
            if u.is_dir():
                catalog["users"][u.name] = {
                    "path": f"nix-config/users/{u.name}/",
                    "type": "Primary Operator"
                    if u.name == "martin"
                    else "Collaborator / Persona",
                }

    return catalog
