#!/usr/bin/env bash
# Build a host's packages but not its system: the assembly steps
# (scripts/heavy-drvs.sh) are left to the host, so CI never downloads the
# whole closure just to assemble it.
# Usage: build-host-packages.sh <host> [--push] [nix args for the eval...]
set -euo pipefail
host=$1
shift
push=false
if [ "${1:-}" = --push ]; then
  push=true
  shift
fi

attr=".#nixosConfigurations.$host.config.system.build.toplevel"
# always-allow-substitutes: as on the host, so cached allowSubstitutes = false
# drvs don't count as missing.
if ! out=$(nix build --no-link --dry-run --option always-allow-substitutes true "$attr" "$@" 2>&1); then
  echo "$out"
  exit 1
fi
classified=$(scripts/heavy-drvs.sh <<<"$out")
mapfile -t heavy < <(sed -n 's/^heavy //p' <<<"$classified")

# "don't know how to build" (the dry-run still exits 0): a cached path references
# one that Attic's per-path retention evicted. Build it from its drv in this
# closure so the push puts it back; fail only when no drv here produces it.
mapfile -t unknown < <(awk '/know how to build these paths/ {f = 1; next}
  f && /^  \/nix\/store\// {print $1; next} {f = 0}' <<<"$out")
# Backstop for an output format the parser above doesn't know.
if [ "${#unknown[@]}" -eq 0 ] && grep -qE "do.?n.?t know how to build" <<<"$out"; then
  echo "$out"
  echo "::error::$host: the dry-run names unbuildable paths, but none could be parsed"
  exit 1
fi
drv=
if [ "${#unknown[@]}" -gt 0 ]; then
  # Plain assignments so set -e catches an eval or query failure.
  drv=$(nix path-info --derivation "$attr" "$@")
  reqs=$(nix-store --query --requisites "$drv")
  mapfile -t drvs < <(grep '\.drv$' <<<"$reqs")
  if [ "${#drvs[@]}" -eq 0 ]; then
    echo "::error::$host: could not list the drvs in this closure"
    exit 1
  fi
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
      echo "$out"
      echo "::error::$host: $p is neither cached nor buildable from this closure"
      exit 1
    fi
    # Same split as the dry-run: assembly steps stay with the host.
    kind=$(scripts/heavy-drvs.sh <<<"$(printf 'these derivations will be built:\n  %s\n' "$found")")
    if [[ $kind == small\ * ]]; then
      echo "::warning::$host: $p is missing from the cache; its producer $found is an assembly step, left to the host"
      continue
    fi
    echo "::warning::$host: $p is referenced from the cache but missing there; rebuilding $found"
    heavy+=("$found")
  done
fi
echo "$host: ${#heavy[@]} packages to build, $(grep -c '^small ' <<<"$classified" || true) assembly steps left to the host"
# Two retries, as nix-fast-build had: fetches and the Attic push ride NetBird.
retry() {
  local i
  for i in 1 2 3; do
    "$@" && return 0
    if [ "$i" -lt 3 ]; then
      echo "attempt $i failed: $1; retrying in $((i * 5))s" >&2
      sleep $((i * 5))
    fi
  done
  return 1
}

rc=0
if [ "${#heavy[@]}" -gt 0 ]; then
  # Every heavy drv is a target: a cached intermediate can hide a requisite.
  retry nix build --no-link --keep-going -L "${heavy[@]/%/^*}" || rc=1
fi

if $push; then
  # Push every output of the host's closure present here, not only what this
  # script built: an earlier step may have built one of its packages without
  # pushing it, and the dry-run counts that as present. Attic skips what it
  # already has; assembly outputs are never built here, so never pushed.
  [ -n "$drv" ] || drv=$(nix path-info --derivation "$attr" "$@")
  reqs=$(nix-store --query --requisites "$drv")
  drv_list=$(grep '\.drv$' <<<"$reqs" || true)
  paths=()
  if [ -n "$drv_list" ]; then
    outs=$(xargs nix-store --query --outputs <<<"$drv_list")
    while IFS= read -r p; do
      [ -n "$p" ] && [ -e "$p" ] && paths+=("$p")
    done <<<"$outs"
  fi
  [ "${#paths[@]}" -eq 0 ] || retry attic push system "${paths[@]}"
fi
exit $rc
