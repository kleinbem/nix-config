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

# Header, scan list, and upload snapshot in 0600 temp files, so the token isn't in curl's argv.
hdr=$(umask 077 && mktemp -p "${XDG_RUNTIME_DIR:-/tmp}")
scan_list=$(umask 077 && mktemp -p "${XDG_RUNTIME_DIR:-/tmp}")
snap=$(umask 077 && mktemp -p "${XDG_RUNTIME_DIR:-/tmp}")
trap 'rm -f "$hdr" "$scan_list" "$snap"' EXIT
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

# Build a recoverable upload identity from the vault-relative path and index
# existing remote documents in $FOLDER so any upload accepted before a crash
# (prior to save_state) can be reconciled and cleaned up before retrying.
note_tag() {
  local rel="$1" hash base
  hash=$(printf '%s' "$rel" | sha256sum | cut -c1-12)
  base=$(basename "$rel")
  printf '%s-%s' "$hash" "$base"
}

if ! remote_docs_json=$(curl -fsS "${auth[@]}" "${BASE_URL}/api/v1/documents"); then
  echo "anythingllm-vault-sync: failed to list remote documents; aborting to avoid duplicates" >&2
  exit 1
fi
declare -A remote_by_hash
while IFS=$'\t' read -r doc_title doc_loc; do
  [ -n "$doc_title" ] && [ -n "$doc_loc" ] || continue
  # Key by the 12-hex prefix (strictly [0-9a-f]) so filenames with brackets or
  # special characters never break bash associative array subscripts.
  if [[ $doc_title =~ ^([0-9a-f]{12})- ]]; then
    remote_by_hash["${BASH_REMATCH[1]}"]+="${doc_loc}"$'\n'
  fi
done < <(
  jq -r --arg folder "$FOLDER" '
    (.localFiles.items // [])[]
    | select(.name == $folder and .type == "folder")
    | (.items // [])[]
    | select(.type == "file" and (.title != null) and (.name != null))
    | "\(.title)\t\($folder)/\(.name)"
  ' <<<"$remote_docs_json" 2>/dev/null || true
)

added=0
updated=0
removed=0
declare -A seen

# Complete the vault scan before processing or deleting any remote document,
# so a failed/partial find never deletes unscanned notes from AnythingLLM.
if ! find "$VAULT_PATH" -type f -name '*.md' \
  ! -path '*/.obsidian/*' ! -path '*/.trash/*' ! -name '*sync-conflict*' \
  -print0 >"$scan_list"; then
  echo "anythingllm-vault-sync: vault scan failed; leaving remote documents and state unchanged" >&2
  exit 1
fi

while IFS= read -r -d '' f; do
  rel="${f#"$VAULT_PATH"/}"
  # Copy to a private snapshot so the hashed bytes and uploaded bytes are identical;
  # skip vanished files without aborting the sync so the deletion loop cleans them up.
  if ! cp "$f" "$snap" 2>/dev/null || ! mtime=$(stat -c '%.Y' "$f" 2>/dev/null); then
    if [ -e "$f" ]; then
      echo "anythingllm-vault-sync: failed to snapshot $rel; keeping remote copy" >&2
      seen["$rel"]=1
    fi
    continue
  fi
  seen["$rel"]=1
  sha=$(sha256sum "$snap" | awk '{print $1}')
  prev_sha=$(jq -r --arg k "$rel" '.[$k].sha256 // empty' <<<"$state")
  prev_loc=$(jq -r --arg k "$rel" '.[$k].location // empty' <<<"$state")
  tag=$(note_tag "$rel")
  tag_hash="${tag%%-*}"

  [ -n "$prev_sha" ] && [ "$prev_sha" = "$sha" ] && continue

  # Reconcile any untracked remote copies for this note left by an interrupted
  # upload (server accepted the note before save_state ran).
  reconcile_failed=0
  if [ -n "${remote_by_hash[$tag_hash]:-}" ]; then
    while IFS= read -r orphan_loc; do
      [ -n "$orphan_loc" ] || continue
      [ "$orphan_loc" = "$prev_loc" ] && continue
      if ! remove_document "$orphan_loc"; then
        echo "anythingllm-vault-sync: removing orphaned copy $orphan_loc failed for $rel" >&2
        reconcile_failed=1
      fi
    done <<<"${remote_by_hash[$tag_hash]}"
  fi
  [ "$reconcile_failed" -eq 0 ] || continue

  # Invalidate the saved fingerprint before deleting the remote copy, keeping
  # prev_loc so a failed upload retries (and remove_document accepts 404).
  if [ -n "$prev_loc" ]; then
    new_state=$(jq --arg k "$rel" --arg loc "$prev_loc" \
      '.[$k] = ((.[$k] // {}) + {location: $loc, sha256: null})' <<<"$new_state")
    save_state
    if ! remove_document "$prev_loc"; then
      echo "anythingllm-vault-sync: removing old copy failed for $rel" >&2
      continue
    fi
  fi

  tag_esc=${tag//\\/\\\\}
  tag_esc=${tag_esc//\"/\\\"}
  upload=(-F "file=@${snap};filename=\"${tag_esc}\"" -F "addToWorkspaces=${WORKSPACE_SLUG}")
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
  new_state=$(jq --arg k "$rel" --arg loc "$loc" --arg mt "$mtime" --arg sha "$sha" \
    '.[$k] = {location: $loc, mtime: $mt, sha256: $sha}' <<<"$new_state")
  save_state
done <"$scan_list"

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
