"""Shared parser for `my.*` option declarations and opt-ins.

Used by:
  - generate-options-index.py (builds nix-config/docs/OPTIONS.md)
  - generate-system-reference.py, generate-infra-yaml.py (host → container map)
  - impact.py                  (blast-radius lookup for a changed file)
  - lint-conventions.py        (enforces my.* namespace + declaration locations)

Static analysis, except `container_map`, which evaluates each host's
`my.containers` and falls back to the text heuristic when evaluation fails, so
an eval error never blocks the generators.
"""

from __future__ import annotations

import json
import os
import re
import shlex
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path

# Resolve the nix-config repository root and the fleet meta root
_script_dir = Path(__file__).resolve().parent
_nix_config_root = _script_dir.parent

if _nix_config_root.parent.name.endswith(".ws"):
    META_ROOT = _nix_config_root.parent.parent
else:
    META_ROOT = _nix_config_root.parent

REPO = META_ROOT
NIX_CONFIG = _nix_config_root

MODULE_DIRS = [
    NIX_CONFIG / "modules/nixos",
    NIX_CONFIG / "modules/home-manager",
    REPO / "nix-presets",
]

CONSUMER_DIRS = [
    NIX_CONFIG / "hosts",
    NIX_CONFIG / "users",
    REPO / "nix-presets",
]

# `options.my.<path> = {` — namespace declaration on a my.* path
OPT_DECL_RE = re.compile(
    r"^[ \t]*options\.(my(?:\.[a-zA-Z0-9_-]+)+)\s*=\s*\{", re.MULTILINE
)

# Any `options.<path> = …` declaration, block or `mkOption` (used by the lint)
ANY_OPT_DECL_RE = re.compile(
    r"^[ \t]*options\.([a-zA-Z_][a-zA-Z0-9_.-]*)\s*=(?!=)", re.MULTILINE
)

# Explicit assignment: `my.X.Y[.Z…] = …` (not a `==` comparison)
MY_DOT_RE = re.compile(r"\bmy((?:\.[a-zA-Z0-9_-]+)+)\s*=(?!=)")

# Start of a `my = { … }` group
MY_BLOCK_RE = re.compile(r"\bmy\s*=\s*\{")

# Any `options.<path>` declaration — used for stripping before consumer scan
OPT_DECL_BLOCK_RE = re.compile(r"\boptions\.[a-zA-Z_][a-zA-Z0-9_.-]*\s*=\s*\{")

# Top-level `key.path = …` inside an attrset
ATTR_LINE_RE = re.compile(
    r"([a-zA-Z_][a-zA-Z0-9_-]*(?:\.[a-zA-Z_][a-zA-Z0-9_-]*)*)\s*="
)


@dataclass
class Declaration:
    namespace: str
    file: Path
    line: int
    sub_options: list[str] = field(default_factory=list)
    default_enabled: bool = (
        False  # True if `enable` defaults to true (rare; foundational services)
    )


# Detects `enable = mkOption { … default = true … }` — used to flag options that
# are active by default whenever the declaring module is imported.
_ENABLE_OPTION_RE = re.compile(r"(?<![.\w-])enable\s*=\s*(?:lib\.)?mkOption\s*\{")
_DEFAULT_TRUE_RE = re.compile(r"(?<![.\w-])default\s*=\s*true\b")


def _depth(text: str) -> int:
    return text.count("{") - text.count("}")


def _top_level_enable_defaults_true(body: str) -> bool:
    """Only the namespace's own `enable` (not `minio.enable` or
    `minio = { enable = …; }`), and only its own `default`, not one inside
    `example = { … }`."""
    for m in _ENABLE_OPTION_RE.finditer(body):
        if _depth(body[: m.start()]) != 0:
            continue
        close = find_matching_brace(body, m.end())
        if close < 0:
            continue
        option = body[m.end() : close]
        if any(
            _depth(option[: d.start()]) == 0 for d in _DEFAULT_TRUE_RE.finditer(option)
        ):
            return True
    return False


def strip_comments_and_strings(src: str) -> str:
    """Replace line comments, block comments, and string literals with spaces.
    Preserves offsets and line numbers so positions stay meaningful.
    """
    out = []
    i, n = 0, len(src)
    while i < n:
        c = src[i]
        if c == "#":
            while i < n and src[i] != "\n":
                out.append(" ")
                i += 1
            continue
        if c == "/" and i + 1 < n and src[i + 1] == "*":
            out.append("  ")
            i += 2
            while i < n - 1 and not (src[i] == "*" and src[i + 1] == "/"):
                out.append("\n" if src[i] == "\n" else " ")
                i += 1
            if i < n:
                out.append("  ")
                i += 2
            continue
        if c == "'" and i + 1 < n and src[i + 1] == "'":
            out.append("  ")
            i += 2
            while i < n - 1:
                if src[i] == "'" and src[i + 1] == "'":
                    if i + 2 < n:
                        if src[i + 2] in ("$", "'"):
                            out.append("   ")
                            i += 3
                            continue
                        if src[i + 2] == "\\":
                            # ''\ escapes the following character in Nix
                            if i + 3 < n:
                                out.append("   \n" if src[i + 3] == "\n" else "    ")
                                i += 4
                            else:
                                out.append("   ")
                                i += 3
                            continue
                    out.append("  ")
                    i += 2
                    break
                out.append("\n" if src[i] == "\n" else " ")
                i += 1
            continue
        if c == '"':
            out.append(" ")
            i += 1
            while i < n and src[i] != '"':
                if src[i] == "\\" and i + 1 < n:
                    out.append("  ")
                    i += 2
                    continue
                out.append("\n" if src[i] == "\n" else " ")
                i += 1
            if i < n:
                out.append(" ")
                i += 1
            continue
        out.append(c)
        i += 1
    return "".join(out)


def find_matching_brace(src: str, open_pos: int) -> int:
    """Position is just past an opening `{`. Returns position of the matching
    `}` (the character itself), or -1 on mismatch. Input should be stripped.
    """
    depth = 1
    i = open_pos
    n = len(src)
    while i < n:
        c = src[i]
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return -1


def blank_declaration_blocks(src: str) -> str:
    """Whitespace out every `options.<…> = { … }` so the consumer scanner
    doesn't mistake a module's own declarations for self-consumption.
    """
    out = list(src)
    for m in OPT_DECL_BLOCK_RE.finditer(src):
        open_brace = src.find("{", m.start())
        if open_brace < 0:
            continue
        close = find_matching_brace(src, open_brace + 1)
        if close < 0:
            continue
        for i in range(m.start(), close + 1):
            if out[i] != "\n":
                out[i] = " "
    return "".join(out)


def extract_paths_from_block(block: str, prefix: str) -> set[str]:
    """Walk attrset body, return dotted paths under `prefix`.
    Recurses into nested attrsets. Block must already be stripped.
    """
    paths: set[str] = set()
    i, n = 0, len(block)
    while i < n:
        c = block[i]
        if c.isspace() or c in ";,":
            i += 1
            continue
        m = ATTR_LINE_RE.match(block, i)
        if not m:
            i += 1
            continue
        key = m.group(1)
        rhs_start = m.end()
        while rhs_start < n and block[rhs_start].isspace():
            rhs_start += 1
        full_path = f"{prefix}.{key}"
        if rhs_start < n and block[rhs_start] == "{":
            close = find_matching_brace(block, rhs_start + 1)
            if close < 0:
                break
            inner = block[rhs_start + 1 : close]
            paths.add(full_path)
            paths |= extract_paths_from_block(inner, full_path)
            i = close + 1
        else:
            paths.add(full_path)
            depth = 0
            j = rhs_start
            while j < n:
                ch = block[j]
                if ch == "{":
                    depth += 1
                elif ch == "}":
                    if depth == 0:
                        break
                    depth -= 1
                elif ch == ";" and depth == 0:
                    j += 1
                    break
                j += 1
            i = j
    return paths


def consumer_paths_in_file(path: Path) -> set[str]:
    """Return every `my.X.Y…` path this file appears to set."""
    try:
        raw = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return set()
    src = strip_comments_and_strings(raw)
    src = blank_declaration_blocks(src)
    paths: set[str] = set()
    # Form 1: `my.X.Y = …` — explicit dotted form. Also recurse if RHS is `{ … }`,
    # to catch `my.services = { tang.enable = …; timesync.enable = …; }`.
    for m in MY_DOT_RE.finditer(src):
        prefix = "my" + m.group(1)
        paths.add(prefix)
        rhs = m.end()
        while rhs < len(src) and src[rhs].isspace():
            rhs += 1
        if rhs < len(src) and src[rhs] == "{":
            close = find_matching_brace(src, rhs + 1)
            if close > 0:
                paths |= extract_paths_from_block(src[rhs + 1 : close], prefix)
    # Form 2: `my = { … }` — grouped form.
    for m in MY_BLOCK_RE.finditer(src):
        close = find_matching_brace(src, m.end())
        if close < 0:
            continue
        inner = src[m.end() : close]
        paths |= extract_paths_from_block(inner, "my")
    return paths


def declarations_in_file(path: Path) -> list[Declaration]:
    """Find every `options.my.X = { … }` declaration in this file."""
    try:
        raw = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return []
    src = strip_comments_and_strings(raw)
    decls: list[Declaration] = []
    for m in OPT_DECL_RE.finditer(src):
        namespace = m.group(1)
        line = src.count("\n", 0, m.start()) + 1
        open_paren = src.find("{", m.start())
        if open_paren < 0:
            continue
        close = find_matching_brace(src, open_paren + 1)
        if close < 0:
            continue
        body = src[open_paren + 1 : close]
        all_sub = {s.lstrip(".") for s in extract_paths_from_block(body, "") if s}
        leaves = sorted(
            s
            for s in all_sub
            if not any(other != s and other.startswith(s + ".") for other in all_sub)
        )
        default_enabled = _top_level_enable_defaults_true(body)
        decls.append(
            Declaration(
                namespace=namespace,
                file=path,
                line=line,
                sub_options=leaves,
                default_enabled=default_enabled,
            )
        )
    return decls


def any_options_decls_in_file(path: Path) -> list[tuple[str, int]]:
    """Every `options.<path>` declaration site (returns the dotted path and line).
    Includes non-my.* declarations — used by the convention lint.
    """
    try:
        raw = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return []
    src = strip_comments_and_strings(raw)
    out = []
    for m in ANY_OPT_DECL_RE.finditer(src):
        line = src.count("\n", 0, m.start()) + 1
        out.append((m.group(1), line))
    return out


@dataclass
class ImportEntry:
    kind: str  # "module" | "preset" | "hardware" | "user" | "local" | "other"
    label: str  # e.g. "modules/nixos/common.nix", "nix-presets:attic", "user:martin"
    raw: str  # original text from the source file


# Find an `imports = [ … ];` block. Anchor at start-of-line to avoid matching
# nested `imports = …` inside an attrset value.
IMPORTS_BLOCK_RE = re.compile(r"^[ \t]*imports\s*=\s*\[", re.MULTILINE)


def _classify_import(token: str) -> ImportEntry | None:
    """Categorize a single entry from an imports list."""
    t = token.strip().rstrip(";").rstrip(",").strip()
    if not t:
        return None
    # Pure path string: "${self}/...something..."
    if t.startswith('"') and t.endswith('"'):
        inner = t[1:-1]
        # Strip `${self}/` prefix
        inner = inner.removeprefix("${self}/")
        if inner.startswith("users/"):
            parts = inner.split("/")
            if len(parts) >= 2:
                return ImportEntry("user", f"user:{parts[1]}", t)
            return ImportEntry("user", f"user:{inner}", t)
        if inner.startswith("modules/"):
            return ImportEntry("module", inner, t)
        return ImportEntry("other", inner, t)
    # Relative path: ./something.nix
    if t.startswith(("./", "../")):
        return ImportEntry("local", t, t)
    # Attribute path: inputs.<flake>.nixosModules.<name> etc
    m = re.match(
        r"^inputs\.([a-zA-Z0-9_-]+)\.(?:nixosModules|homeManagerModules|nixOnDroidModules)\.([a-zA-Z0-9_-]+)$",
        t,
    )
    if m:
        flake, name = m.group(1), m.group(2)
        kind = {
            "nix-presets": "preset",
            "nix-hardware": "hardware",
        }.get(flake, "other")
        return ImportEntry(kind, f"{flake}:{name}", t)
    # Other attribute paths (disko, sops-nix, etc.)
    if t.startswith("inputs."):
        return ImportEntry("other", t, t)
    return ImportEntry("other", t, t)


def extract_imports_in_file(path: Path) -> list[ImportEntry]:
    """Return entries from the first top-level `imports = [ … ]` block."""
    try:
        raw = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return []
    src = strip_comments_and_strings(raw)
    m = IMPORTS_BLOCK_RE.search(src)
    if not m:
        return []
    # Bracket-match the `[`
    open_pos = src.find("[", m.start())
    if open_pos < 0:
        return []
    depth = 1
    i = open_pos + 1
    while i < len(src) and depth > 0:
        c = src[i]
        if c == "[":
            depth += 1
        elif c == "]":
            depth -= 1
            if depth == 0:
                break
        i += 1
    if depth != 0:
        return []
    # Now extract the ORIGINAL (unstripped) text for the same span so we keep
    # the string literals intact. Re-read the file.
    inner_raw = raw[open_pos + 1 : i]
    # Tokenize: split on whitespace at depth 0 (no brackets/braces/parens open),
    # respecting string literals.
    tokens: list[str] = []
    buf: list[str] = []
    j, n = 0, len(inner_raw)
    bracket_depth = brace_depth = paren_depth = 0
    in_string = False
    in_indented = False
    while j < n:
        c = inner_raw[j]
        if in_string:
            buf.append(c)
            if c == "\\" and j + 1 < n:
                buf.append(inner_raw[j + 1])
                j += 2
                continue
            if c == '"':
                in_string = False
            j += 1
            continue
        if in_indented:
            buf.append(c)
            if c == "'" and j + 1 < n and inner_raw[j + 1] == "'":
                buf.append(inner_raw[j + 1])
                in_indented = False
                j += 2
                continue
            j += 1
            continue
        if c == '"':
            in_string = True
            buf.append(c)
            j += 1
            continue
        if c == "'" and j + 1 < n and inner_raw[j + 1] == "'":
            in_indented = True
            buf.append(c)
            buf.append(inner_raw[j + 1])
            j += 2
            continue
        if c == "#":
            # Skip to newline; comment is a separator
            while j < n and inner_raw[j] != "\n":
                j += 1
            if buf and bracket_depth == brace_depth == paren_depth == 0:
                tokens.append("".join(buf).strip())
                buf = []
            continue
        if c in "[":
            bracket_depth += 1
        elif c == "]":
            bracket_depth -= 1
        elif c == "{":
            brace_depth += 1
        elif c == "}":
            brace_depth -= 1
        elif c == "(":
            paren_depth += 1
        elif c == ")":
            paren_depth -= 1
        if c.isspace() and bracket_depth == brace_depth == paren_depth == 0:
            if buf:
                tokens.append("".join(buf).strip())
                buf = []
        else:
            buf.append(c)
        j += 1
    if buf:
        tokens.append("".join(buf).strip())

    entries: list[ImportEntry] = []
    for tok in tokens:
        e = _classify_import(tok)
        if e is not None:
            entries.append(e)
    return entries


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
                    if re.search(r"\b(my\.containers|containers)\s*=\s*\{", line):
                        in_containers = True
                        depth = line.count("{") - line.count("}")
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


def iter_nix_files(root: Path):
    if not root.exists():
        return
    for p in root.rglob("*.nix"):
        parts = set(p.parts)
        if parts & {".direnv", ".devenv", "result", ".git"}:
            continue
        yield p


def _normalize_rel(path: Path) -> Path:
    try:
        return Path("nix-config") / path.relative_to(NIX_CONFIG)
    except ValueError:
        try:
            return path.relative_to(REPO)
        except ValueError:
            return path


def consumer_label(path: Path) -> str:
    """Human label for a consumer file."""
    rel = _normalize_rel(path)
    parts = rel.parts
    if parts[:2] == ("nix-config", "hosts") and len(parts) >= 3:
        return f"host:{parts[2]}"
    if parts[:2] == ("nix-config", "users") and len(parts) >= 3:
        return f"user:{parts[2]}"
    if parts[0] == "nix-presets":
        return f"preset:{rel.as_posix()}"
    return rel.as_posix()


def relpath(p: Path) -> str:
    return _normalize_rel(p).as_posix()
