#!/usr/bin/env bash
# Push new/changed Obsidian notes into AnythingLLM's REST API. A re-upload
# always makes a duplicate (random suffix), so an mtime-keyed state file picks
# the changed notes, and each is deleted before it's uploaded again.
set -euo pipefail

VAULT_PATH="$HOME/Documents/Notes"
STATE_FILE="$HOME/.local/state/anythingllm-vault-sync/state.json"
BASE_URL="${ANYTHINGLLM_BASE_URL:?ANYTHINGLLM_BASE_URL not set}"
API_KEY_FILE="${ANYTHINGLLM_API_KEY_FILE:-/run/secrets/anythingllm_api_key}"
WORKSPACE_SLUG="${ANYTHINGLLM_WORKSPACE_SLUG:-vault}"
FOLDER="obsidian-vault"

if [ ! -d "$VAULT_PATH" ]; then
  echo "anythingllm-vault-sync: no vault at $VAULT_PATH, skipping" >&2
  exit 0
fi

if [ ! -f "$API_KEY_FILE" ]; then
  echo "anythingllm-vault-sync: no API key at $API_KEY_FILE yet (bootstrap not done) — skipping" >&2
  exit 0
fi

# Header from a 0600 file, so the token isn't in curl's argv.
hdr=$(umask 077 && mktemp -p "${XDG_RUNTIME_DIR:-/tmp}")
trap 'rm -f "$hdr"' EXIT
if ! api_key=$(cat "$API_KEY_FILE"); then
  echo "anythingllm-vault-sync: cannot read API key at $API_KEY_FILE" >&2
  exit 1
fi
printf 'Authorization: Bearer %s\n' "$api_key" >"$hdr"
auth=(-H "@$hdr")

mkdir -p "$(dirname "$STATE_FILE")"
[ -f "$STATE_FILE" ] || echo '{}' >"$STATE_FILE"
state=$(cat "$STATE_FILE")
new_state="$state"

# Saved after every change and atomically: an interrupted run would otherwise
# forget its uploads and duplicate them next time.
save_state() {
  printf '%s\n' "$new_state" >"$STATE_FILE.tmp"
  mv "$STATE_FILE.tmp" "$STATE_FILE"
}

# Fails unless the server confirms; a 404 counts as already gone.
remove_document() {
  local location="$1" code
  code=$(curl -sS -o /dev/null -w '%{http_code}' "${auth[@]}" \
    -H "Content-Type: application/json" \
    -X DELETE "${BASE_URL}/api/v1/system/remove-documents" \
    -d "$(jq -nc --arg n "$location" '{names: [$n]}')") || return 1
  [[ $code == 2?? || $code == 404 ]]
}

added=0
updated=0
removed=0
declare -A seen

while IFS= read -r -d '' f; do
  rel="${f#"$VAULT_PATH"/}"
  seen["$rel"]=1
  mtime=$(stat -c %Y "$f")
  prev_mtime=$(jq -r --arg k "$rel" '.[$k].mtime // empty' <<<"$state")
  prev_loc=$(jq -r --arg k "$rel" '.[$k].location // empty' <<<"$state")

  [ "$prev_mtime" = "$mtime" ] && continue

  # Keep the old entry on failure, so the next run retries instead of
  # orphaning the old copy.
  if [ -n "$prev_loc" ] && ! remove_document "$prev_loc"; then
    echo "anythingllm-vault-sync: removing old copy failed for $rel" >&2
    continue
  fi

  upload=(-F "file=@${f}" -F "addToWorkspaces=${WORKSPACE_SLUG}")
  if ! resp=$(curl -fsS "${auth[@]}" "${upload[@]}" "${BASE_URL}/api/v1/document/upload/${FOLDER}"); then
    echo "anythingllm-vault-sync: upload request failed for $rel" >&2
    continue
  fi

  loc=$(jq -r '.documents[0].location // empty' <<<"$resp")
  if [ -z "$loc" ]; then
    echo "anythingllm-vault-sync: upload failed for $rel: $resp" >&2
    continue
  fi

  if [ -n "$prev_loc" ]; then
    updated=$((updated + 1))
  else
    added=$((added + 1))
  fi
  new_state=$(jq --arg k "$rel" --arg loc "$loc" --arg mt "$mtime" \
    '.[$k] = {location: $loc, mtime: ($mt | tonumber)}' <<<"$new_state")
  save_state
done < <(find "$VAULT_PATH" -type f -name '*.md' \
  ! -path '*/.obsidian/*' ! -path '*/.trash/*' ! -name '*sync-conflict*' \
  -print0)

while IFS= read -r rel; do
  [ -n "$rel" ] || continue
  if [ -z "${seen[$rel]:-}" ]; then
    loc=$(jq -r --arg k "$rel" '.[$k].location' <<<"$state")
    if ! remove_document "$loc"; then
      echo "anythingllm-vault-sync: remove failed for $rel, retrying next run" >&2
      continue
    fi
    new_state=$(jq --arg k "$rel" 'del(.[$k])' <<<"$new_state")
    save_state
    removed=$((removed + 1))
  fi
done < <(jq -r 'keys[]' <<<"$state")

echo "anythingllm-vault-sync: +${added} ~${updated} -${removed}"
