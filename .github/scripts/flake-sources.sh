#!/usr/bin/env bash
# Print the store paths of every flake input source, one per line, fetching
# them into the local store. Two locks: the committed one (what devices fetch)
# and the one with NIX_OVERRIDES, i.e. each sibling main's own lock (what
# `just switch` with local sibling checkouts fetches before nix-config bumps).
# The private secrets input stays on the dummy, so it is never uploaded.
# Usage: flake-sources.sh <output file>
set -euo pipefail
out=${1:?usage: $0 <output file>}

list() { jq -r '.. | objects | .path? // empty'; }

nix flake archive --json --override-input kleinbem-secrets /tmp/dummy-secrets . | list >"$out.tmp"
# Best-effort: the committed lock's sources matter most and must still be pushed.
read -ra overrides <<<"${NIX_OVERRIDES:-}"
if [ "${#overrides[@]}" -gt 0 ] &&
  ! nix flake archive --json "${overrides[@]}" --override-input kleinbem-secrets /tmp/dummy-secrets . | list >>"$out.tmp"; then
  echo "::warning::flake archive with sibling main overrides failed; pushing the committed lock's sources only"
fi
sort -u "$out.tmp" >"$out"
rm -f "$out.tmp"
echo "flake input sources: $(wc -l <"$out")"
