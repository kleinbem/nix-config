"""Unit tests for pure filesystem scanners in _infra_scanners.py."""

from __future__ import annotations

from pathlib import Path
from types import SimpleNamespace

from _infra_scanners import (
    _secret_block_names,
    build_home_manager_catalog,
    build_system_modules,
    scan_host_disko,
    scan_host_secrets,
)


def test_secret_block_names_tracks_depth_and_optional_merges() -> None:
    nix = """
    {
      sops.secrets = {
        primary_key = {
          owner = "root";
          mode = "0400";
        };
        "quoted-token".mode = "0440";
      }
      // extraSecrets
      // lib.optionalAttrs cfg.enable {
        optional_secret = {
          owner = "svc";
        };
      }
      // lib.mapAttrs (_: _: {
        ignored_template = true;
      }) items;
    }
    """
    assert _secret_block_names(nix) == {
        "primary_key",
        "quoted-token",
        "optional_secret",
    }


def test_scan_host_secrets_combines_inline_and_block_refs(tmp_path: Path) -> None:
    host = tmp_path / "hosts" / "alpha"
    host.mkdir(parents=True)
    (host / "default.nix").write_text(
        "{\n"
        "  env = config.sops.secrets.inline_ref.path;\n"
        "  sops.secrets = {\n"
        '    block_ref = { mode = "0400"; };\n'
        "  };\n"
        "}\n",
        encoding="utf-8",
    )
    assert scan_host_secrets(tmp_path) == {"alpha": ["block_ref", "inline_ref"]}


def test_scan_host_disko_classifies_special_and_standard_hosts(tmp_path: Path) -> None:
    for name in ("core-gateway", "core-pi", "phone", "orin-nano", "nixos-nvme"):
        (tmp_path / "hosts" / name).mkdir(parents=True)

    disko = scan_host_disko(tmp_path)
    assert disko["core-gateway"]["bootloader"] == "U-Boot"
    assert disko["core-pi"]["framework"] == "Disko (rpi5-disko.nix)"
    assert disko["phone"]["framework"] == "Nix-on-Droid (proot userland)"
    assert disko["orin-nano"]["bootloader"] == "NVIDIA Tegra U-Boot / UEFI"
    assert disko["nixos-nvme"]["bootloader"] == "systemd-boot (UEFI)"


def test_build_system_modules_and_home_manager_catalog(tmp_path: Path) -> None:
    (tmp_path / "modules" / "nixos").mkdir(parents=True)
    (tmp_path / "modules" / "nixos" / "core.nix").write_text("{}\n", encoding="utf-8")
    (tmp_path / "modules" / "home-manager").mkdir(parents=True)
    (tmp_path / "modules" / "home-manager" / "dev.nix").write_text(
        "{}\n", encoding="utf-8"
    )
    (tmp_path / "users" / "martin").mkdir(parents=True)
    (tmp_path / "users" / "bot").mkdir(parents=True)

    sys_mods = build_system_modules(
        tmp_path,
        declarations_fn=lambda _p: [SimpleNamespace(namespace="my.core")],
    )
    assert sys_mods["core.nix"]["declared_options"] == ["my.core"]

    hm = build_home_manager_catalog(tmp_path)
    assert "dev.nix" in hm["modules"]
    assert hm["users"]["martin"]["type"] == "Primary Operator"
    assert hm["users"]["bot"]["type"] == "Collaborator / Persona"
