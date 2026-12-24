#!/usr/bin/env bash
# Evaluate every check and devShell drvPath of the updated lock (maintain.yml).
# Run from the nix-config checkout, after setup-dummy-secrets.sh.
set -euo pipefail
log=${RUNNER_TEMP:?RUNNER_TEMP must be set}/eval.log
# On a failure, evaluate once more with --show-trace into the log the
# report step below reads (the derivation chain down to the error).
eval_drv() {
  echo "eval $1"
  if ! nix eval "$1" --override-input kleinbem-secrets /tmp/dummy-secrets >/dev/null; then
    echo "FAILED $1" >"$log"
    nix eval "$1" --show-trace --override-input kleinbem-secrets /tmp/dummy-secrets \
      >>"$log" 2>&1 || true
    return 1
  fi
}
attr_names() {
  nix eval "$1" --apply builtins.attrNames --json \
    --override-input kleinbem-secrets /tmp/dummy-secrets | jq -r '.[]'
}
# Names go into a variable first: a failing command substitution in
# a loop doesn't trip -e and would leave nothing to validate.
for system in x86_64-linux aarch64-linux; do
  checks=$(attr_names ".#checks.$system")
  [ -n "$checks" ] || {
    echo "::error::no checks found for $system"
    exit 1
  }
  while IFS= read -r check; do
    # host-phone (nix-on-droid) can never eval purely: upstream pins
    # its cross-compiled proot-static as a raw /nix/store string,
    # which types.package coerces via builtins.storePath — rejected
    # in pure eval (nix-on-droid requires --impure + its cachix).
    [ "$check" = "host-phone" ] && continue
    eval_drv ".#checks.$system.\"$check\".drvPath"
  done <<<"$checks"
done
shells=$(attr_names ".#devShells.x86_64-linux")
[ -n "$shells" ] || {
  echo "::error::no devShells found"
  exit 1
}
while IFS= read -r shell; do
  eval_drv ".#devShells.x86_64-linux.\"$shell\".drvPath"
done <<<"$shells"
