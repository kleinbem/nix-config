#!/usr/bin/env bash
# stalwart-passwd.sh — set a new password for a Stalwart login, end to end.
#
# 1. Asks for the new password twice and stores its sha-512 hash as
#    stalwart_mailbox_<login>_hash in kleinbem-secrets (own jj workspace, PR,
#    auto-merge, waits for the merge).
# 2. Bumps kleinbem-secrets in nix-config's flake.lock (PR, auto-merge, waits).
# 3. Prints the nasbook step: Stalwart reads the hash only at start, so it needs
#    a restart once comin has deployed the bump.
#
# Needs the YubiKey (sops, signed commits) and `gh auth status`.
# Usage: just personas::mailbox-passwd [login]   (default martin)

set -euo pipefail

LOGIN="${1:-martin}"
[[ $LOGIN =~ ^[a-z0-9._-]+$ ]] || {
  echo "❌ login must match [a-z0-9._-]+" >&2
  exit 1
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" &>/dev/null && pwd)"
NIX_CONFIG="$(dirname "$SCRIPT_DIR")"
META_ROOT="$(dirname "$NIX_CONFIG")"
# From a jj workspace (nix-config.ws/<name>) the fleet root is one more up.
[[ $META_ROOT == *.ws ]] && META_ROOT="$(dirname "$META_ROOT")"
CONDUCTOR="$META_ROOT/nix"
KEY="stalwart_mailbox_${LOGIN}_hash"
YAML="nix/per-container/stalwart.yaml"
WS="stalwart-passwd-${LOGIN}-$(date +%Y%m%d%H%M%S)"
BRANCH="chore/$WS"

# The gh credential helper stops `jj git push` hanging on the oauth helper.
push() {
  GIT_TERMINAL_PROMPT=0 GIT_ASKPASS=/bin/false SSH_ASKPASS=/bin/false \
    GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=credential.helper GIT_CONFIG_VALUE_0='' \
    GIT_CONFIG_KEY_1=credential.helper GIT_CONFIG_VALUE_1='!gh auth git-credential' \
    timeout 120 jj git push -b "$1"
}

wait_merged() { # <repo> <pr>
  local state
  echo "⏳ waiting for $1#$2 to merge (Ctrl-C is safe; auto-merge stays armed)"
  for _ in $(seq 1 120); do
    # A transient API error retries on the next round instead of aborting.
    state="$(gh pr view -R "$1" "$2" --json state -q .state)" || {
      sleep 30
      continue
    }
    case $state in
    MERGED) echo "✅ $1#$2 merged" && return 0 ;;
    CLOSED) echo "❌ $1#$2 was closed" >&2 && return 1 ;;
    esac
    sleep 30
  done
  echo "❌ $1#$2 not merged after 60 min: check its checks and review threads" >&2
  return 1
}

new_ws() { # <repo>
  (cd "$CONDUCTOR" && just jj::ws-new "$1" "$WS" >/dev/null)
  echo "$META_ROOT/$1.ws/$WS"
}

gh auth status >/dev/null 2>&1 || {
  echo "❌ gh is not logged in" >&2
  exit 1
}

# --- password -----------------------------------------------------------------
read -rsp "New password for '$LOGIN': " pw1 && echo
read -rsp "Again: " pw2 && echo
[[ -n ${pw1:-} && ${pw1:-} == "${pw2:-}" ]] || {
  echo "❌ empty or not matching" >&2
  exit 1
}
# printf is a builtin, so the password never shows up in the process list.
HASH="$(printf '%s' "$pw1" | mkpasswd -m sha-512 --stdin)"
unset pw1 pw2
echo "💡 Store the password in Bitwarden now if you haven't."

# --- kleinbem-secrets ---------------------------------------------------------
SEC="$(new_ws kleinbem-secrets)"
cd "$SEC"
sops -d --extract "[\"$KEY\"]" "$YAML" >/dev/null || {
  echo "❌ $KEY not in $YAML: a new login goes through docs/STALWART.md, not this script" >&2
  exit 1
}
printf '%s' "$HASH" | jq -Rs . | sops set --value-stdin "$YAML" "[\"$KEY\"]"
jj describe -m "chore(stalwart): rotate the $LOGIN mailbox password" >/dev/null
jj bookmark create "$BRANCH" -r @ >/dev/null
push "$BRANCH"
jj new >/dev/null
SEC_PR="$(gh pr create -R kleinbem/kleinbem-secrets --head "$BRANCH" \
  --title "chore(stalwart): rotate the $LOGIN mailbox password" \
  --body "New sha-512 hash for \`$KEY\`." | grep -oE '[0-9]+$')"
gh pr merge -R kleinbem/kleinbem-secrets --auto --squash "$SEC_PR"
wait_merged kleinbem/kleinbem-secrets "$SEC_PR"

# --- nix-config lock bump -----------------------------------------------------
CFG="$(new_ws nix-config)"
cd "$CFG"
NIX_CONFIG="access-tokens = github.com=$(gh auth token)" nix flake update kleinbem-secrets --refresh
jj diff --stat | grep -q flake.lock || {
  echo "❌ flake.lock unchanged; is kleinbem-secrets main updated?" >&2
  exit 1
}
jj describe -m "chore: bump kleinbem-secrets for the $LOGIN mailbox password" >/dev/null
jj bookmark create "$BRANCH" -r @ >/dev/null
push "$BRANCH"
jj new >/dev/null
CFG_PR="$(gh pr create -R kleinbem/nix-config --head "$BRANCH" \
  --title "chore: bump kleinbem-secrets for the $LOGIN mailbox password" \
  --body "Picks up kleinbem/kleinbem-secrets#$SEC_PR." | grep -oE '[0-9]+$')"
gh pr merge -R kleinbem/nix-config --auto --squash "$CFG_PR"
wait_merged kleinbem/nix-config "$CFG_PR"

cat <<EOF

✅ Both merged. Next, once CI promotes main to production and comin deploys
   nasbook (or switch nasbook yourself), restart Stalwart there:

     sudo systemctl restart container@stalwart

   Then sign in as '$LOGIN' with the new password.
   Workspaces to reap later: just jj::ws-gc --name $WS
EOF
