#!/usr/bin/env bash
# Generates the ground-truth docs for AI assistants in docs/: OPTIONS.md,
# IMPORTS.md, REVDEPS.md and surveyor-index.json (nix-surveyor, configured in
# nix-surveyor.toml),
# SYSTEM_REFERENCE.md and INFRASTRUCTURE.yaml (generate-*.py here).
# Paths resolve from the script's location. --no-ci skips the gh calls
# (faster, but no CI Status section). Exits 3 when a generator failed and its
# document is stale.

set -euo pipefail

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
NIX_CONFIG_ROOT="$(dirname "$SCRIPT_DIR")"
META_ROOT="$(dirname "$NIX_CONFIG_ROOT")"
# A jj workspace lives in nix-config.ws/<name>; the fleet root is one more up.
[[ $META_ROOT == *.ws ]] && META_ROOT="$(dirname "$META_ROOT")"

# Pinned interpreter (nix-config#legacyPackages.<system>.agent-python) with
# pyyaml and nix-surveyor, so nothing hinges on whichever python3 is on PATH.
SYSTEM="$(nix eval --raw --impure --expr builtins.currentSystem 2>/dev/null || echo x86_64-linux)"
# NIX_OVERRIDES: extra flags, e.g. CI's --override-input kleinbem-secrets <dummy>.
# shellcheck disable=SC2086
if ! PY_ENV="$(nix build --no-link --print-out-paths "$NIX_CONFIG_ROOT#legacyPackages.$SYSTEM.agent-python" ${NIX_OVERRIDES:-})"; then
  echo "❌ Couldn't build agent-python (nix-config#legacyPackages.$SYSTEM.agent-python)" >&2
  exit 1
fi
PYTHON="$PY_ENV/bin/python3"

# One evaluated host -> container map for both generators that use it.
CONTAINER_MAP_CACHE="$(mktemp)"
export CONTAINER_MAP_CACHE
trap 'rm -f "$CONTAINER_MAP_CACHE"' EXIT

echo "🔍 Generating System Reference for AI assistants…"
"$PYTHON" "$SCRIPT_DIR/generate-system-reference.py" \
  --nix-config "$NIX_CONFIG_ROOT" \
  --meta "$META_ROOT" \
  "$@"

# A failing document keeps its old file and the others are still written.
# Exit 3 then: a stale doc reads like a current one, but the rest can be used.
failed=0
"$PY_ENV/bin/nix-surveyor" -C "$NIX_CONFIG_ROOT" docs || {
  echo "❌ nix-surveyor docs failed" >&2
  failed=3
}
"$PYTHON" "$SCRIPT_DIR/generate-infra-yaml.py" || {
  echo "❌ Infrastructure YAML generation failed" >&2
  failed=3
}
exit "$failed"
