#!/usr/bin/env bash
# Rotate the Attic token signing key and re-issue every token, least privilege
# per consumer. Old tokens stop working once core-pi runs the new key.
# Values go into sops via stdin. The signing key also sits in atticadm's
# config in a private runtime-dir tmpdir (removed on exit), never in an env.
#
#   attic_server_token_rs256  nix/per-host/core-pi.yaml     new signing key
#   attic_pull_token          nix/shared.yaml               sub fleet-pull: pull system
#   attic_push_token          nix/per-host/orin-nano.yaml   sub orin-nano: pull+push system
#   attic_ci_push_token       infra/terraform.yaml          sub github-ci: pull+push system
#   attic_ci_pull_token       infra/terraform.yaml          sub github-ci-pull: pull system (PR builds)
#   attic_admin_token         nix/per-host/nixos-nvme.yaml  sub admin: everything; only via `just nixos::attic`
#
# Afterwards: commit kleinbem-secrets, bump it in nix-config, deploy core-pi
# first, then the other hosts, run nix's tools/tf-apply.sh (GitHub secret),
# then `just nixos::attic cache configure system --private`.
set -euo pipefail

if [ -z "${KLEINBEM_SECRETS:-}" ]; then
  _meta="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
  case "$_meta" in *.ws) _meta="$(dirname "$_meta")" ;; esac
  KLEINBEM_SECRETS="$_meta/kleinbem-secrets"
fi
S="$KLEINBEM_SECRETS"
for f in nix/per-host/core-pi.yaml nix/shared.yaml nix/per-host/orin-nano.yaml infra/terraform.yaml nix/per-host/nixos-nvme.yaml; do
  [ -f "$S/$f" ] || {
    echo "missing $S/$f" >&2
    exit 1
  }
done

tmp=$(mktemp -d -p "${XDG_RUNTIME_DIR:-/tmp}")
trap 'rm -rf "$tmp"' EXIT
# atticadm only needs a syntactically valid server config to sign tokens.
cat >"$tmp/server.toml" <<'TOML'
listen = "127.0.0.1:0"
[database]
url = "sqlite::memory:"
[storage]
type = "local"
path = "/nonexistent"
[chunking]
nar-size-threshold = 65536
min-size = 16384
avg-size = 65536
max-size = 262144
TOML

atticadm=$(nix build --no-link --print-out-paths nixpkgs#attic-server)/bin/atticadm
# Same format as the attic docs: PKCS#1 PEM, base64.
signing_key=$(openssl genrsa -traditional 4096 2>/dev/null | base64 -w0)
[ -n "$signing_key" ] || {
  echo "openssl produced no signing key" >&2
  exit 1
}
(
  umask 077
  printf '[jwt.signing]\ntoken-rs256-secret-base64 = "%s"\n' "$signing_key" >>"$tmp/server.toml"
)

mint() {
  local t
  t=$("$atticadm" -f "$tmp/server.toml" make-token --validity 1y "$@" | tr -d '\n') || return 1
  [ -n "$t" ] || {
    echo "atticadm returned no token for: $*" >&2
    return 1
  }
  printf '%s' "$t"
}
put() { # put <file> <key> <value>
  printf '%s' "$3" | jq -Rs . | sops set --value-stdin "$S/$1" "[\"$2\"]"
  echo "   ✓ $2 → $1"
}

# Mint everything before writing anything, so a failed mint leaves sops untouched.
echo "🔑 New signing key generated; minting tokens..."
pull=$(mint --sub fleet-pull --pull system)
orin=$(mint --sub orin-nano --pull system --push system)
nvme=$(mint --sub nixos-nvme --pull system --push system)
ci_push=$(mint --sub github-ci --pull system --push system)
ci_pull=$(mint --sub github-ci-pull --pull system)
admin=$(mint --sub admin --pull '*' --push '*' --delete '*' --create-cache '*' --configure-cache '*' \
  --configure-cache-retention '*' --destroy-cache '*')

# Write the tokens before the signing key so a YubiKey timeout midway doesn't
# commit a new server signing key while consumers still hold old tokens.
echo "📝 Writing tokens and signing key to sops (YubiKey prompts follow)..."
put nix/shared.yaml attic_pull_token "$pull"
put nix/per-host/orin-nano.yaml attic_push_token "$orin"
put nix/per-host/nixos-nvme.yaml attic_push_token "$nvme"
put infra/terraform.yaml attic_ci_push_token "$ci_push"
put infra/terraform.yaml attic_ci_pull_token "$ci_pull"
put nix/per-host/nixos-nvme.yaml attic_admin_token "$admin"
put nix/per-host/core-pi.yaml attic_server_token_rs256 "$signing_key"
unset pull orin nvme ci_push ci_pull admin
unset signing_key

cat <<'NEXT'

✅ Done. Old tokens die when core-pi restarts Attic with the new key. Next:
   1. Commit kleinbem-secrets; bump it in nix-config (nix flake update kleinbem-secrets).
   2. Deploy core-pi, then restart Attic on core-pi (`sudo systemctl restart container@attic.service`). Then deploy the other hosts (new pull token).
   3. nix: tools/tf-apply.sh  (ATTIC_PUSH_TOKEN and ATTIC_PULL_TOKEN for CI)
   4. just nixos::attic cache configure system --private
   5. rm ~/.config/attic/config.toml   (push-cache reads its token from sops now)
NEXT
