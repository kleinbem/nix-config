#!/usr/bin/env bash
# Mark every cached path in the closures of the given installables as accessed,
# so Attic's retention doesn't evict paths that are still in use. Attic GC drops
# a path neither created nor downloaded within the window; re-pushing doesn't
# count, and hosts never re-download what they have. A HEAD on the NAR counts
# as a download (atticd records it before streaming) but transfers nothing.
# Usage: ATTIC_TOKEN=<pull token> attic-keepalive.sh <installable>... [-- nix args]
set -euo pipefail
: "${ATTIC_TOKEN:?ATTIC_TOKEN must be set}"
base=${ATTIC_CACHE_URL:-https://cache.kleinbem.dev/system}

targets=()
while [ $# -gt 0 ] && [ "$1" != -- ]; do
  targets+=("$1")
  shift
done
[ "${1:-}" != -- ] || shift
[ "${#targets[@]}" -gt 0 ] || {
  echo "usage: $0 <installable>... [-- nix args]" >&2
  exit 2
}

# Every output of every drv in the closures, built here or not: what isn't in
# Attic answers 404.
drvs=$(nix path-info --derivation "${targets[@]}" "$@")
reqs=$(xargs nix-store --query --requisites <<<"$drvs")
mapfile -t paths < <(grep '\.drv$' <<<"$reqs" | xargs nix-store --query --outputs | sort -u)
if [ "${#paths[@]}" -eq 0 ]; then
  echo "::error::no output paths found for ${targets[*]}"
  exit 1
fi

# The token goes through a private config file, never the command line.
cfg=$(mktemp)
trap 'rm -f "$cfg"' EXIT
chmod 600 "$cfg"
{
  printf 'header = "Authorization: Bearer %s"\n' "$ATTIC_TOKEN"
  for p in "${paths[@]}"; do
    h=${p#/nix/store/}
    printf 'url = "%s/nar/%s.nar"\noutput = "/dev/null"\n' "$base" "${h%%-*}"
  done
} >"$cfg"

codes=$(curl --parallel --parallel-max 8 --head --silent --show-error \
  --connect-timeout 10 --max-time 60 --retry 2 -w '%{http_code}\n' -K "$cfg" || true)
touched=$(grep -c '^200$' <<<"$codes" || true)
absent=$(grep -c '^404$' <<<"$codes" || true)
failed=$((${#paths[@]} - touched - absent))
echo "${#paths[@]} paths: $touched kept in Attic, $absent not there, $failed failed"
if [ "$failed" -gt 0 ]; then
  echo "::warning::attic-keepalive: $failed HEAD requests failed; those paths may expire"
  exit 1
fi
