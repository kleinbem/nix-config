#!/usr/bin/env bash
# persona-scaffold.sh — provision a single persona end-to-end.
#
# Idempotent: generates the signing key + mailbox password into
# kleinbem-secrets/personas/<name>.yaml, patches keys.nix, uploads the key to
# GitHub as a signing key and stores the mailbox hash and address for Stalwart.
#
# Before: the personas.nix entry, `gh auth status`, and a personas/<name>.yaml
# creation rule in kleinbem-secrets/.sops.yaml (its README "Adding a new scope").
# Without the rule it only warns and the file falls to the masters-only catch-all.
#
# Usage: just personas::add <name>   (or ./persona-scaffold.sh <name>)

set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 <persona-name>" >&2
  echo "Example: $0 michael" >&2
  exit 1
fi

NAME="$1"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" &>/dev/null && pwd)"
NIX_CONFIG="$(dirname "$SCRIPT_DIR")"
META_ROOT="$(dirname "$NIX_CONFIG")"
# From a jj workspace (nix-config.ws/<name>) the fleet root is one more up.
[[ $META_ROOT == *.ws ]] && META_ROOT="$(dirname "$META_ROOT")"
PERSONAS_NIX="$NIX_CONFIG/personas.nix"
KEYS_NIX="$NIX_CONFIG/modules/nixos/keys.nix"
# kleinbem-secrets holds the signing key + mailbox password, and the plain
# personas/contact.nix (identity data that goes public with the first commit).
SECRETS_REPO="$META_ROOT/kleinbem-secrets"
PERSONA_YAML="$SECRETS_REPO/personas/$NAME.yaml"

WORK="$(mktemp -d /dev/shm/persona-scaffold-XXXXXX)"
KEYS_TMP=""
cleanup() {
  find "$WORK" -type f -exec shred -u {} \; 2>/dev/null || true
  rm -rf "$WORK"
  [[ -z $KEYS_TMP ]] || rm -f "$KEYS_TMP"
}
trap cleanup EXIT

# --- 1. Validate persona exists in manifest ---
if ! nix eval --raw --file "$PERSONAS_NIX" --apply "p: if p ? \"$NAME\" then \"ok\" else builtins.throw \"persona $NAME not in personas.nix\"" >/dev/null 2>&1; then
  echo "❌ Persona '$NAME' not declared in $PERSONAS_NIX" >&2
  echo "   Add an attribute block first, then re-run." >&2
  exit 1
fi

if ! grep -q "&persona_${NAME}\b" "$SECRETS_REPO/.sops.yaml" 2>/dev/null; then
  echo "⚠️  No '&persona_${NAME}' anchor in kleinbem-secrets/.sops.yaml — this" >&2
  echo "   persona's content will encrypt to the generic personas/.+ catch-all" >&2
  echo "   (masters-only), NOT to nixos_nvme/mac_mini. See kleinbem-secrets/" >&2
  echo "   README.md's 'Adding a new scope' section to onboard it properly first." >&2
fi

# full-name/email live in kleinbem-secrets/personas/contact.nix (plain Nix,
# imported directly), joined in by lib/personas.nix.
persona_field() {
  nix eval --impure --raw --expr "
    let
      flake = builtins.getFlake (toString \"$NIX_CONFIG\");
      lib = flake.inputs.nixpkgs.lib;
      personas = import \"$NIX_CONFIG/lib/personas.nix\" {
        inherit lib;
        contact = import \"$SECRETS_REPO/personas/contact.nix\";
      };
    in personas.all.$NAME.$1
  "
}
PERSONA_EMAIL=$(persona_field email)
PERSONA_FULLNAME=$(persona_field '"full-name"')

if [[ -z $PERSONA_EMAIL || $PERSONA_EMAIL == "(private)" || -z $PERSONA_FULLNAME || $PERSONA_FULLNAME == "(private)" ]]; then
  echo "❌ Persona '$NAME' is missing contact details (full-name/email) in $SECRETS_REPO/personas/contact.nix." >&2
  echo "   Add the entry to contact.nix before scaffolding credentials." >&2
  exit 1
fi

echo "🎭 Scaffolding persona: $PERSONA_FULLNAME <$PERSONA_EMAIL>"

# Decrypt the persona's existing kleinbem-secrets content (if any) once, so
# steps 2/3 below can check what's already present and merge into the same
# plaintext staging file before a single re-encrypt at the end.
if [[ -f $PERSONA_YAML ]]; then
  sops -d "$PERSONA_YAML" >"$WORK/persona.yaml"
else
  echo "{}" >"$WORK/persona.yaml"
fi
CHANGED=0

# --- 2. Generate signing key (if missing) ---
if yq -e '.id_ed25519_pub' "$WORK/persona.yaml" >/dev/null 2>&1; then
  echo "  ✓ Signing key already present in $PERSONA_YAML"
  PUBKEY="$(yq '.id_ed25519_pub' "$WORK/persona.yaml")"
elif yq -e '.id_ed25519' "$WORK/persona.yaml" >/dev/null 2>&1; then
  echo "  🔑 Deriving missing public signing key from existing private key in $PERSONA_YAML..."
  (umask 077 && yq '.id_ed25519' "$WORK/persona.yaml" >"$WORK/id_ed25519")
  PUBKEY="$(ssh-keygen -y -f "$WORK/id_ed25519") $PERSONA_EMAIL"
  printf '%s\n' "$PUBKEY" >"$WORK/id_ed25519.pub"
  PUB_PATH="$WORK/id_ed25519.pub" \
    yq -i '.id_ed25519_pub = load_str(strenv(PUB_PATH))' "$WORK/persona.yaml"
  CHANGED=1
else
  echo "  🔑 Generating ed25519 signing key..."
  ssh-keygen -t ed25519 -C "$PERSONA_EMAIL" -N "" -f "$WORK/id_ed25519" -q
  PUBKEY="$(cat "$WORK/id_ed25519.pub")"
  ID_PATH="$WORK/id_ed25519" PUB_PATH="$WORK/id_ed25519.pub" \
    yq -i '.id_ed25519 = load_str(strenv(ID_PATH)) | .id_ed25519_pub = load_str(strenv(PUB_PATH))' \
    "$WORK/persona.yaml"
  CHANGED=1
fi

# --- 3. Generate mailbox password (if missing) ---
MB_NEW=0
if yq -e '.mailbox_password' "$WORK/persona.yaml" >/dev/null 2>&1; then
  echo "  ✓ Mailbox password already present in $PERSONA_YAML"
else
  echo "  🔐 Generating mailbox password..."
  openssl rand -base64 32 >"$WORK/mailbox-password"
  MB_PATH="$WORK/mailbox-password" \
    yq -i '.mailbox_password = load_str(strenv(MB_PATH))' "$WORK/persona.yaml"
  MB_NEW=1
  CHANGED=1
fi

if [[ $CHANGED -eq 1 ]]; then
  echo "  🔐 Encrypting $PERSONA_YAML..."
  mkdir -p "$(dirname "$PERSONA_YAML")"
  sops --config "$SECRETS_REPO/.sops.yaml" --filename-override "$PERSONA_YAML" \
    -e "$WORK/persona.yaml" >"$WORK/persona-enc.yaml"
  mv "$WORK/persona-enc.yaml" "$PERSONA_YAML"
fi

# --- 4. Patch keys.nix with the public key ---
# keys.nix holds `<name> = "ssh-…";` inside `personas = {`; a quoted name is
# the same attribute to Nix, so match it too or the insert duplicates it.
PUBKEY_BLOB=$(awk '{print $2}' <<<"$PUBKEY")
if existing_line=$(grep -Em1 "^[[:space:]]*\"?$NAME\"? = \"[^\"]+\";" "$KEYS_NIX"); then
  existing_val=$(sed -E 's/^[[:space:]]*"?[^"=]+"?[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/' <<<"$existing_line")
  existing_blob=$(awk '{print $2}' <<<"$existing_val")
  if [[ $existing_blob != "$PUBKEY_BLOB" ]]; then
    echo "❌ keys.nix ssh.personas.$NAME has a different key than $PERSONA_YAML — reconcile manually." >&2
    exit 1
  fi
  echo "  ✓ keys.nix ssh.personas.$NAME already matches provisioned key"
else
  echo "  📝 Updating keys.nix ssh.personas.$NAME..."
  KEYS_TMP="$(mktemp "$KEYS_NIX.XXXXXX")"
  if grep -Eq "^[[:space:]]*\"?$NAME\"? = \"\";" "$KEYS_NIX"; then
    NAME="$NAME" PUBKEY="$PUBKEY" awk '
      !done && $0 ~ "^[[:space:]]*\"?" ENVIRON["NAME"] "\"? = \"\";" {
        match($0, /^[[:space:]]*("?[A-Za-z0-9_.-]+"?)/)
        prefix = substr($0, RSTART, RLENGTH)
        printf "%s = \"%s\";\n", prefix, ENVIRON["PUBKEY"]
        done = 1
        next
      }
      { print }
    ' "$KEYS_NIX" >"$KEYS_TMP"
  else
    NAME="$NAME" PUBKEY="$PUBKEY" awk '
      { print }
      /^[[:space:]]*personas = \{/ && !done {
        match($0, /^[[:space:]]*/)
        printf "%s  %s = \"%s\";\n", substr($0, 1, RLENGTH), ENVIRON["NAME"], ENVIRON["PUBKEY"]
        done = 1
      }
    ' "$KEYS_NIX" >"$KEYS_TMP"
  fi
  chmod --reference="$KEYS_NIX" "$KEYS_TMP"
  mv "$KEYS_TMP" "$KEYS_NIX"
  if ! grep -Fq -e "$NAME = \"$PUBKEY\";" -e "\"$NAME\" = \"$PUBKEY\";" "$KEYS_NIX"; then
    echo "❌ couldn't add $NAME to $KEYS_NIX — add it by hand" >&2
    exit 1
  fi
fi

# --- 5. Upload pubkey to GitHub as a Signing key ---
if command -v gh &>/dev/null && gh auth status &>/dev/null; then
  # Match on key material, not the title: the title embeds the email, so a
  # rename would upload a duplicate. GitHub can't edit a key's title, so a
  # stale one stays (harmless).
  EXISTING=$(gh api /user/ssh_signing_keys --jq ".[] | select((.key | split(\" \")[1]) == \"$PUBKEY_BLOB\") | .id" 2>/dev/null || true)
  if [[ -n $EXISTING ]]; then
    echo "  ✓ GitHub already has this signing key (id $EXISTING)"
  else
    echo "  📤 Uploading pubkey to GitHub as signing key..."
    gh api -X POST /user/ssh_signing_keys \
      --field "title=$PERSONA_EMAIL signing" \
      --field "key=$PUBKEY" >/dev/null
  fi
else
  echo "  ⚠️  gh not authenticated — skipping GitHub upload. Run later:"
  echo "     gh api -X POST /user/ssh_signing_keys --field title=\"$PERSONA_EMAIL signing\" --field key=\"$PUBKEY\""
fi

# --- 6. Mailbox password hash and address for Stalwart ---
# Accounts are declared in lib/stalwart-accounts.nix; nasbook reads only these
# keys, since persona files aren't encrypted to host keys. The address stays in
# sops so it doesn't land in the public image.
STALWART_YAML="$SECRETS_REPO/nix/per-container/stalwart.yaml"
HASH_KEY="stalwart_mailbox_${NAME}_hash"
EMAIL_KEY="stalwart_mailbox_${NAME}_email"
# A new password (step 3) or missing hash gets a new hash. If an existing hash
# disagrees with mailbox_password, refuse to overwrite it silently (it may have
# been rotated via `just personas::mailbox-passwd`).
existing_hash="$(sops -d --extract "[\"$HASH_KEY\"]" "$STALWART_YAML" 2>/dev/null || true)"
if [[ $MB_NEW -eq 0 && -n $existing_hash ]]; then
  hash_matches=0
  if [[ $existing_hash == \$6\$* ]]; then
    salt="${existing_hash#\$6\$}"
    salt="${salt%%\$*}"
    if [[ -n $salt ]]; then
      computed_hash="$(yq '.mailbox_password' "$WORK/persona.yaml" | tr -d '\n' | openssl passwd -6 -salt "$salt" -stdin 2>/dev/null | tr -d '\n' || true)"
      [[ $computed_hash == "$existing_hash" ]] && hash_matches=1
    fi
  fi
  if [[ $hash_matches -eq 1 ]]; then
    echo "  ✓ $HASH_KEY already in stalwart.yaml and matches saved password"
  else
    echo "❌ $HASH_KEY in $STALWART_YAML does not match mailbox_password in $PERSONA_YAML" >&2
    echo "   (it may have been rotated via 'just personas::mailbox-passwd') — reconcile manually." >&2
    exit 1
  fi
else
  echo "  📬 Storing mailbox password hash in stalwart.yaml..."
  # No trailing newline: Stalwart reads the file verbatim.
  yq '.mailbox_password' "$WORK/persona.yaml" | tr -d '\n' | openssl passwd -6 -stdin |
    tr -d '\n' | jq -Rs . | sops set --value-stdin "$STALWART_YAML" "[\"$HASH_KEY\"]"
fi
# sops set re-encrypts even an unchanged value, so write only on a change.
if [[ "$(sops -d --extract "[\"$EMAIL_KEY\"]" "$STALWART_YAML" 2>/dev/null || true)" == "$PERSONA_EMAIL" ]]; then
  echo "  ✓ $EMAIL_KEY already in stalwart.yaml"
else
  echo "  📬 Storing mailbox address in stalwart.yaml..."
  printf '%s' "$PERSONA_EMAIL" | jq -Rs . | sops set --value-stdin "$STALWART_YAML" "[\"$EMAIL_KEY\"]"
fi
if ! grep -q "\"${NAME}\"" "$NIX_CONFIG/lib/stalwart-accounts.nix"; then
  echo "  ⚠️  Once this kleinbem-secrets change merges, add \"$NAME\" to logins in"
  echo '     lib/stalwart-accounts.nix in the same PR as the kleinbem-secrets lock bump'
  echo '     (docs/STALWART.md "Add a mailbox").'
fi

# --- Summary ---
echo
echo "✅ Persona $NAME scaffolded."
echo
echo "Verify with a test commit:"
echo "  just as $NAME save-all \"feat: smoke test as $PERSONA_FULLNAME\""
echo
echo "Remember to commit + push the keys.nix update and kleinbem-secrets:"
echo "  just jj::save-all \"chore(keys): register signing key for $PERSONA_FULLNAME\" nix-config kleinbem-secrets"
