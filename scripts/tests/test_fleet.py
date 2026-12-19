"""Tests for the fleet container map in _fleet.py."""

from pathlib import Path

import pytest

# The shared pre-commit hook runs a bare pytest; `just dev::test-python` has it.
pytest.importorskip("nix_surveyor")

from _fleet import container_map, host_container_map


def test_host_container_map_skips_nested_option_blocks(tmp_path: Path):
    host = tmp_path / "hosts" / "h1"
    host.mkdir(parents=True)
    (host / "containers.nix").write_text(
        "{\n"
        "  my.containers = {\n"
        "    forgejo = {\n"
        "      enable = true;\n"
        "      oidc = {\n"
        "        enable = true;\n"
        "      };\n"
        "    };\n"
        "    monitoring.enable = false;\n"
        "  };\n"
        "}\n"
    )
    assert host_container_map(tmp_path) == {
        "h1": {"forgejo": True, "monitoring": False}
    }


def test_host_container_map_reads_one_line_form(tmp_path: Path):
    host = tmp_path / "hosts" / "h1"
    host.mkdir(parents=True)
    (host / "containers.nix").write_text(
        "{\n"
        "  my.containers = {\n"
        "    n8n = { enable = true; port = 1; };\n"
        "    ente = { tls = { enable = true; }; };\n"
        "    attic = { enable = lib.mkForce false;\n"
        "      tls = { enable = true; };\n"
        "    };\n"
        "  };\n"
        "}\n"
    )
    assert host_container_map(tmp_path) == {"h1": {"n8n": True, "attic": False}}


def test_host_container_map_ignores_braces_in_comments_and_strings(tmp_path: Path):
    host = tmp_path / "hosts" / "h1"
    host.mkdir(parents=True)
    (host / "containers.nix").write_text(
        "{\n"
        "  my.containers = {\n"
        "    # closes early: }\n"
        '    forgejo = { enable = true; motd = "}"; };\n'
        "    n8n.enable = true;\n"
        "  };\n"
        "}\n"
    )
    assert host_container_map(tmp_path) == {"h1": {"forgejo": True, "n8n": True}}


def test_host_container_map_reads_fully_qualified_enable(tmp_path: Path):
    host = tmp_path / "hosts" / "h1"
    host.mkdir(parents=True)
    (host / "default.nix").write_text(
        "{\n"
        "  my.containers.n8n.enable = true;\n"
        "  my.containers.ente.enable = lib.mkForce false;\n"
        "  services.foo.enable = true;\n"
        "}\n"
    )
    assert host_container_map(tmp_path) == {"h1": {"n8n": True, "ente": False}}


def test_container_map_falls_back_to_heuristic(tmp_path: Path, monkeypatch):
    host = tmp_path / "hosts" / "h1"
    host.mkdir(parents=True)
    (host / "default.nix").write_text("{\n  my.containers.n8n.enable = true;\n}\n")
    monkeypatch.delenv("DOCS_NO_EVAL", raising=False)
    monkeypatch.delenv("CONTAINER_MAP_CACHE", raising=False)
    # A host that doesn't evaluate keeps the heuristic.
    monkeypatch.setattr("_fleet.evaluated_containers", lambda *_: None)
    assert container_map(tmp_path) == {"h1": {"n8n": True}}
    monkeypatch.setattr(
        "_fleet.evaluated_containers", lambda *_: {"n8n": False, "ente": True}
    )
    assert container_map(tmp_path) == {"h1": {"n8n": False, "ente": True}}
    # A container whose enable throws keeps its heuristic value.
    monkeypatch.setattr(
        "_fleet.evaluated_containers", lambda *_: {"n8n": None, "ente": True}
    )
    assert container_map(tmp_path) == {"h1": {"n8n": True, "ente": True}}
    monkeypatch.setenv("DOCS_NO_EVAL", "1")
    assert container_map(tmp_path) == {"h1": {"n8n": True}}


def test_host_container_map_one_line_block(tmp_path: Path):
    """A block closed on its own line is read inline and doesn't swallow the
    next line."""
    host = tmp_path / "hosts" / "h1"
    host.mkdir(parents=True)
    (host / "default.nix").write_text(
        "{\n"
        "  my.containers = { n8n.enable = true; ente = { enable = false; tls = { enable = true; }; }; };\n"
        "  my.containers.attic.enable = true;\n"
        "}\n"
    )
    assert host_container_map(tmp_path) == {
        "h1": {"n8n": True, "ente": False, "attic": True}
    }


def test_host_container_map_empty_block_keeps_next_line(tmp_path: Path):
    host = tmp_path / "hosts" / "h1"
    host.mkdir(parents=True)
    (host / "default.nix").write_text(
        "{\n  my.containers = { };\n  my.containers.n8n.enable = true;\n}\n"
    )
    assert host_container_map(tmp_path) == {"h1": {"n8n": True}}
