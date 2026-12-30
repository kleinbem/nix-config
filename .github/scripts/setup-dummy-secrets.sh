#!/usr/bin/env bash
# Build the dummy kleinbem-secrets tree CI substitutes for the private repo
# (--override-input kleinbem-secrets). It must hold every path nix-config
# dereferences at eval/build time, or the build fails with "failed to get
# symlink metadata" even when eval-only checks pass:
#   nix/shared.yaml                  defaultSopsFile on every host
#   nix/per-host/<host>.yaml         per-host sopsFile overrides
#   initrd/cryptroot_<host>.jwe      my.boot.clevis-initrd secretFile
#   personas/contact.nix             plain Nix, imported by hosts/mac-mini/default.nix
# personas/*.yaml can stay missing (validateSopsFiles = false), but contact.nix
# is a plain import. Persona names must match personas.nix.
set -euo pipefail

out="${1:-/tmp/dummy-secrets}"
mkdir -p "$out/initrd" "$out/nix/per-host" "$out/personas"
# Marker read by policy checks so real secrets trees fail on missing sopsFile paths
# while CI's synthetic dummy tree is allowed to omit unreferenced files.
touch "$out/.ci-dummy"
echo "{}" >"$out/nix/shared.yaml"

for host in nixos-nvme core-pi hass-pi orin-nano mac-mini nasbook; do
  echo "{}" >"$out/nix/per-host/${host}.yaml"
done
# core-pi asserts that the Caddy DNS-01 token exists whenever an inventory
# node has publicCert = true (hosts/core-pi/secrets.nix reads the key name
# from this file), and gates Gatus's fallback alerting route on
# ntfy_fallback_topic (provisioned in core-pi.yaml); carry both so CI matches
# container-factory and container-parity-core-pi passes.
cat >"$out/nix/per-host/core-pi.yaml" <<'EOF'
caddy_acme_cloudflare_token: dummy
ntfy_fallback_topic: dummy
EOF
# hass-pi gates ESPHome dashboard auth and device keys on these keys.
cat >"$out/nix/per-host/hass-pi.yaml" <<'EOF'
esphome_api_key_hmi_8in_1: dummy
esphome_dashboard_password: dummy
esphome_ota_password: dummy
EOF
# mac-mini gates cloudflare-dyndns on its token; carry it so CI evaluates the
# service and policy-state-persisted sees its StateDirectory.
echo "cloudflare_dyndns_token: dummy" >"$out/nix/per-host/mac-mini.yaml"
# mac-mini's hindsight container asserts its API key, and nixos-nvme's MCP
# client key is a policy clientSecret that must match a host.
# nixos-nvme gates loginPinHashFile, hass-cli, skills-refresh, revue and
# brand-routine on their provisioned keys; mirror them so CI evaluates the deployed branches.
cat >"$out/nix/per-host/nixos-nvme.yaml" <<'EOF'
hass_cli_token: dummy
kleinbem_site_studio_agent_token: dummy
martin_login_pin_hash: dummy
revue_api_key: dummy
revue_webhook_secret: dummy
skills_refresh_token: dummy
EOF
mkdir -p "$out/nix/per-container"
echo "hindsight_api_key: dummy" >"$out/nix/per-container/hindsight.yaml"
# mac-mini gates openwebui.env (open-webui.secretsFile) and grafana.env
# (monitoring.grafanaEnvFile) on these keys; carry them so CI matches
# container-factory and container-parity-mac-mini passes.
echo "open_webui_oauth_client_secret: dummy" >"$out/nix/per-container/open-webui.yaml"
echo "grafana_secret_key: dummy" >"$out/nix/per-container/monitoring.yaml"

# Every host that enables my.boot.clevis-initrd: mac-mini and nasbook gate it
# on their JWE existing, so without one CI would evaluate them without it.
for host in nixos-nvme core-pi hass-pi orin-nano mac-mini nasbook; do
  echo "ci-dummy-jwe-placeholder" >"$out/initrd/cryptroot_${host}.jwe"
done

{
  echo "{"
  for name in martin michael-gruber thomas-schmidt daniel-meier rahul-kumar juan-gonzalez; do
    cat <<EOF
  "${name}" = {
    full-name = "CI Dummy (${name})";
    email = "${name}@ci-dummy.invalid";
    matrix-id = "@${name}:ci-dummy.invalid";
    github-account = null;
    discord-id = "0";
    oidc-subject = "${name}@ci-dummy.invalid";
    origin = "CI";
    timezone = "UTC";
    bio = "CI dummy contact — see setup-dummy-secrets.sh.";
  };
EOF
  done
  echo "}"
} >"$out/personas/contact.nix"
