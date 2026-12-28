#!/usr/bin/env bash
# scripts/heavy-drvs.sh for CI: also covers "don't know how to build". The
# dry-run says that (and still exits 0) when a cached path references one that
# no configured cache has (Attic evicted it, or skipped it as signed upstream).
# Such a path is classified by the drv that produces it in this closure; one
# without a drv here is an error.
# Usage: classify-dry-run.sh <installable> [nix eval args...] < dry-run output
set -euo pipefail

out=$(cat)
classified=$(scripts/heavy-drvs.sh <<<"$out")

mapfile -t unknown < <(awk '/know how to build these paths/ {f = 1; next}
  f && /^  \/nix\/store\// {print $1; next} {f = 0}' <<<"$out")
if [ "${#unknown[@]}" -eq 0 ]; then
  # Backstop for an output format the parser above doesn't know.
  if grep -qiE "do.?n.?t know how to build" <<<"$out"; then
    echo "::error::$1: the dry-run names unbuildable paths, but none could be parsed" >&2
    exit 1
  fi
  [ -z "$classified" ] || echo "$classified"
  exit 0
fi

# Plain assignments so set -e catches an eval or query failure.
drv=$(nix path-info --derivation "$@")
reqs=$(nix-store --query --requisites "$drv")
mapfile -t drvs < <(grep '\.drv$' <<<"$reqs")

producers=()
for p in "${unknown[@]}"; do
  name=${p#/nix/store/*-}
  found=
  for d in "${drvs[@]}"; do
    dname=${d#/nix/store/*-}
    dname=${dname%.drv}
    # Multi-output drvs name their outputs <name>-<output>.
    [ "$name" = "$dname" ] || [ "${name#"$dname"-}" != "$name" ] || continue
    # Not a pipe into grep -q: its early exit fails the pipe under pipefail.
    outs=$(nix-store --query --outputs "$d")
    if grep -qxF "$p" <<<"$outs"; then
      found=$d
      break
    fi
  done
  if [ -z "$found" ]; then
    echo "::error::$1: $p is neither cached nor buildable from this closure" >&2
    exit 1
  fi
  echo "::warning::$1: $p is referenced from the cache but missing there; its producer is $found" >&2
  producers+=("$found")
done
classified+=$'\n'$({
  echo "these derivations will be built:"
  printf '  %s\n' "${producers[@]}"
} | scripts/heavy-drvs.sh)
# Two outputs can share a drv, and the dry-run may already list it.
awk 'NF && !seen[$0]++' <<<"$classified"
