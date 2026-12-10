#!/usr/bin/env bash
# Mark every cached path in the closures of the given installables as accessed,
# so Attic's retention doesn't evict paths that are still in use. Attic GC drops
# a path neither created nor downloaded within the window; re-pushing doesn't
# count, and hosts never re-download what they have. A HEAD on the NAR counts
# as a download (atticd records it before streaming) but transfers nothing.
# Usage: ATTIC_TOKEN=<pull token> attic-keepalive.sh <installable>... [-- nix args]
#        ATTIC_TOKEN=<pull token> attic-keepalive.sh --paths-from <file>
set -euo pipefail
: "${ATTIC_TOKEN:?ATTIC_TOKEN must be set}"
base=${ATTIC_CACHE_URL:-https://cache.kleinbem.dev/system}

if [ "${1:-}" = --paths-from ]; then
  # Plain store paths, one per line (e.g. flake input sources).
  mapfile -t paths < <(grep '^/nix/store/' "${2:?--paths-from needs a file}" | sort -u)
  what=$2
else
  targets=()
  while [ $# -gt 0 ] && [ "$1" != -- ]; do
    targets+=("$1")
    shift
  done
  [ "${1:-}" != -- ] || shift
  [ "${#targets[@]}" -gt 0 ] || {
    echo "usage: $0 <installable>... [-- nix args] | --paths-from <file>" >&2
    exit 2
  }
  what=${targets[*]}
  # Every output of every drv in the closures, built here or not, plus the
  # plain sources (patches, -source trees): what isn't in Attic answers 404.
  drvs=$(nix path-info --derivation "${targets[@]}" "$@")
  reqs=$(xargs nix-store --query --requisites <<<"$drvs")
  mapfile -t paths < <({
    grep -v '\.drv$' <<<"$reqs" || true
    grep '\.drv$' <<<"$reqs" | xargs nix-store --query --outputs
  } | sort -u)
fi
if [ "${#paths[@]}" -eq 0 ]; then
  echo "::error::no store paths found for $what"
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
  --connect-timeout 10 --max-time 60 --retry 2 -w '%{http_code} %{content_type}\n' -K "$cfg" || true)
# Only atticd's NAR type counts: the web UI in front answers unknown paths
# with 200 and its own page.
touched=$(grep -c '^200 application/x-nix-nar' <<<"$codes" || true)
absent=$(grep -c '^404 ' <<<"$codes" || true)
failed=$((${#paths[@]} - touched - absent))
echo "${#paths[@]} paths: $touched kept in Attic, $absent not there, $failed failed"
# Every target has cached paths, so none answering 200 means a wrong URL or a
# token atticd doesn't accept (it answers 404 for caches the caller can't see).
if [ "$touched" -eq 0 ]; then
  echo "::warning::attic-keepalive: no path answered 200; check ATTIC_CACHE_URL and the pull token"
  exit 1
fi
if [ "$failed" -gt 0 ]; then
  echo "::warning::attic-keepalive: $failed HEAD requests failed; those paths may expire"
  exit 1
fi
