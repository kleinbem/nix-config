"""Fleet facts the generic nix-surveyor parser doesn't know: which containers
each host runs, from `my.containers.<name>.enable`.

Used by generate-system-reference.py and generate-infra-yaml.py. Evaluates each
host's `my.containers` and falls back to a text scan when evaluation fails, so
an eval error never blocks the generators.
"""

from __future__ import annotations

import json
import os
import re
import shlex
import subprocess
import sys
from pathlib import Path

from nix_surveyor.config import find_config, load
from nix_surveyor.parse import strip_comments_and_strings


def _depth(text: str) -> int:
    return text.count("{") - text.count("}")


# nix-config (this checkout, a jj workspace included) and the fleet root.
CONFIG = load(find_config(Path(__file__).resolve().parent))
NIX_CONFIG = CONFIG.root
META_ROOT = CONFIG.workspace


def host_container_map(nix_config: Path) -> dict[str, dict[str, bool]]:
    """Grep-heuristic: which containers are enabled on which host.

    Walks nix-config/hosts/<host>/*.nix looking for lines like:
        my.containers.n8n.enable = true;
        n8n.enable = true;
        n8n = { enable = true; ... };
        n8n.enable = lib.mkForce true;
    (all but the first directly inside a `my.containers = {...}` or
    `containers = {...}` block).

    Only the block's direct children name a container, and only an `enable`
    directly inside such a child counts for it, so nested option blocks
    (`tls = { enable = true; }`) aren't credited as containers. Files are
    walked sorted so the result doesn't depend on filesystem order.

    Returns {host: {container: enabled_bool}}.
    """
    result: dict[str, dict[str, bool]] = {}
    hosts_dir = nix_config / "hosts"
    if not hosts_dir.is_dir():
        return result
    for host_dir in sorted(hosts_dir.iterdir()):
        if not host_dir.is_dir():
            continue
        host_state: dict[str, bool] = {}
        for nix_file in sorted(host_dir.rglob("*.nix")):
            try:
                # Stripped, so braces in comments or strings don't shift depth.
                lines = strip_comments_and_strings(
                    nix_file.read_text(encoding="utf-8", errors="replace")
                ).splitlines()
            except OSError:
                continue
            in_containers = False
            depth = 0  # brace depth inside the containers block; 1 = direct child
            current_container = None
            for raw in lines:
                line = raw.strip()
                # Track when we enter a my.containers or containers block
                if not in_containers:
                    # Fully qualified: my.containers.n8n.enable = true;
                    m = re.match(
                        r"(?:my\.)?containers\.([a-z][a-z0-9-]*)\.enable\s*=\s*"
                        r"(lib\.mkForce\s+)?(true|false)\b",
                        line,
                    )
                    if m:
                        host_state[m.group(1)] = m.group(3) == "true"
                        continue
                    opened = re.search(r"\b(my\.containers|containers)\s*=\s*\{", line)
                    if opened:
                        depth = line.count("{") - line.count("}")
                        in_containers = depth > 0
                        if not in_containers:
                            # Closed on the same line: read its direct children here.
                            body = line[opened.end() :]
                            for m in re.finditer(
                                r"(?<![\w.-])([a-z][a-z0-9-]*)(?:\.enable\s*=|\s*=\s*\{\s*enable\s*=)"
                                r"\s*(lib\.mkForce\s+)?(true|false)\b",
                                body,
                            ):
                                if _depth(body[: m.start()]) == 0:
                                    host_state[m.group(1)] = m.group(3) == "true"
                    continue
                depth_before = depth
                depth += line.count("{") - line.count("}")
                if depth <= 0:
                    in_containers = False
                    current_container = None
                    continue
                # Leaving the current container's own block
                if current_container and depth < 2:
                    current_container = None
                # name = { ... } sub-block: a container only as a direct child
                m = re.match(r"([a-z][a-z0-9-]*)\s*=\s*\{", line)
                if m:
                    if depth_before == 1:
                        current_container = m.group(1)
                        # `name = { enable = true; ... }`: enable as first attribute
                        inline = re.match(
                            r"[a-z][a-z0-9-]*\s*=\s*\{\s*enable\s*=\s*"
                            r"(lib\.mkForce\s+)?(true|false)\b",
                            line,
                        )
                        if inline:
                            host_state[current_container] = inline.group(2) == "true"
                        if depth < 2:  # block closed on the same line
                            current_container = None
                    continue
                # name.enable = true|false, as a direct child
                m = re.match(
                    r"([a-z][a-z0-9-]*)\.enable\s*=\s*(lib\.mkForce\s+)?(true|false)",
                    line,
                )
                if m and depth_before == 1:
                    host_state[m.group(1)] = m.group(3) == "true"
                    continue
                # enable = true|false directly inside the container's block
                m = re.match(r"enable\s*=\s*(lib\.mkForce\s+)?(true|false)", line)
                if m and current_container and depth_before == 2:
                    host_state[current_container] = m.group(2) == "true"
        if host_state:
            result[host_dir.name] = host_state
    return result


# Per container: whether it's enabled (false for values that aren't container
# submodules), or null when its `enable` throws.
_ENABLED_APPLY = (
    "cs: builtins.mapAttrs (_: c: let r = builtins.tryEval "
    "(builtins.isAttrs c && (c.enable or false) == true); "
    "in if r.success then r.value else null) cs"
)


def evaluated_containers(
    nix_config: Path, host: str, timeout: int = 900
) -> dict[str, bool | None] | None:
    """`my.containers.<name>.enable` of one host, or None if it doesn't evaluate.

    A container whose `enable` throws maps to None (unknown).

    NIX_OVERRIDES (e.g. CI's dummy kleinbem-secrets) is passed through.
    """
    try:
        overrides = shlex.split(os.environ.get("NIX_OVERRIDES", ""))
    except ValueError:
        return None
    cmd = [
        "nix",
        "eval",
        "--json",
        "--impure",
        f".#nixosConfigurations.{host}.config.my.containers",
        "--apply",
        _ENABLED_APPLY,
        *overrides,
    ]
    try:
        res = subprocess.run(
            cmd,
            cwd=nix_config,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
    except (subprocess.SubprocessError, OSError):
        return None
    if res.returncode != 0:
        return None
    try:
        data = json.loads(res.stdout)
    except json.JSONDecodeError:
        return None
    if not isinstance(data, dict):
        return None
    return {k: None if v is None else bool(v) for k, v in data.items()}


def container_map(nix_config: Path) -> dict[str, dict[str, bool]]:
    """Which containers each host enables, from evaluation where it works.

    Hosts that don't evaluate (nix-on-droid, a broken eval) keep the
    `host_container_map` heuristic. The factories keep it too: they enable what
    other hosts deploy and run nothing. A container whose `enable` throws keeps
    its heuristic value, with a warning. DOCS_NO_EVAL=1 skips evaluation.

    CONTAINER_MAP_CACHE names a JSON file holding the result, so the
    generators of one sync run share one answer (sync-agent-context.sh).
    """
    cache = os.environ.get("CONTAINER_MAP_CACHE")
    if cache:
        try:
            cached = json.loads(Path(cache).read_text(encoding="utf-8"))
            if isinstance(cached, dict) and cached:
                return cached
        except (OSError, json.JSONDecodeError):
            pass
    result = _resolve_container_map(nix_config)
    if cache:
        try:
            Path(cache).write_text(json.dumps(result), encoding="utf-8")
        except OSError:
            pass
    return result


def _resolve_container_map(nix_config: Path) -> dict[str, dict[str, bool]]:
    result = host_container_map(nix_config)
    if os.environ.get("DOCS_NO_EVAL") == "1":
        return result
    hosts_dir = nix_config / "hosts"
    hosts = (
        sorted(d.name for d in hosts_dir.iterdir() if d.is_dir())
        if hosts_dir.is_dir()
        else []
    )
    for host in hosts:
        if host.startswith("container-factory"):
            continue
        evaluated = evaluated_containers(nix_config, host)
        if evaluated is None:
            continue
        heuristic = result.get(host, {})
        merged: dict[str, bool] = {}
        for name, on in evaluated.items():
            if on is None:
                print(
                    f"warning: {host}: my.containers.{name}.enable doesn't evaluate; "
                    "using the text scan",
                    file=sys.stderr,
                )
                on = heuristic.get(name, False)
            merged[name] = on
        if host in result or any(merged.values()):
            result[host] = merged
    return result


def preset_container_names(presets: Path) -> set[str]:
    """Names declared as `options.my.containers.<name>` under nix-presets/containers."""
    pat = re.compile(r"options\.my\.containers\.([a-z][a-z0-9-]*)")
    names: set[str] = set()
    for f in sorted((presets / "containers").rglob("*.nix")):
        try:
            names.update(pat.findall(f.read_text(encoding="utf-8", errors="replace")))
        except OSError:
            continue
    return names
