{
  inputs,
  config,
  lib,
  secretFile,
  myInventory,
  ...
}:
let
  mkPerContainerSecrets = import ../../lib/secrets.nix { inherit lib inputs; };

  # ntfy server auth (nix/per-host/core-pi.yaml): ntfy_auth_users,
  # ntfy_auth_access, ntfy_auth_tokens in ntfy's declarative formats (see
  # nix-presets containers/ntfy.nix secretsFile). All three gated on the
  # plaintext key names so eval works before the values exist; once they
  # do, the rendered env file flips the server to deny-all.
  hostSops = secretFile "nix/per-host/core-pi.yaml";
  hasKey =
    k: builtins.pathExists hostSops && lib.hasInfix "\n${k}:" ("\n" + builtins.readFile hostSops);
  hasNtfyAuth =
    config.my.containers.ntfy.enable
    && lib.all hasKey [
      "ntfy_auth_users"
      "ntfy_auth_access"
      "ntfy_auth_tokens"
    ];
  ntfyAuthSecret = lib.mkIf hasNtfyAuth { sopsFile = hostSops; };

  # Gatus's public fallback topic (ntfy.sh): a long random name, since anyone
  # who knows it can read and post. Gated like the auth keys above.
  hasFallbackTopic = hasKey "ntfy_fallback_topic";

  # GitHub notifications to ntfy (my.services.githubNotify): a classic token
  # with only the notifications scope, and the dev topic plus its write token.
  hasGithubNotify = hasKey "github_notifications_token" && hasKey "ntfy_dev_topic";
  githubNotifySecret = lib.mkIf hasGithubNotify { sopsFile = hostSops; };

  hasVaultwarden = config.my.containers.vaultwarden.enable;
  hasAttic = config.my.containers.attic.enable;
  hasCloudflared = config.services.cloudflared.enable || config.my.containers.cloudflared.enable;

  # Caddy's Cloudflare DNS-01 token for inventory nodes with
  # `publicCert = true` (minted + synced by nix/infra/r2-tokens); asserted
  # below so a missing token fails the eval, not Caddy.
  acmeDns = lib.any (n: n.publicCert or false) (lib.attrValues myInventory.network.nodes);
in
{
  # Without the token Caddy can't get the certificate, and an unset
  # {env.CLOUDFLARE_API_TOKEN} may keep it from loading the config at all,
  # taking every vhost down. Fail the eval instead: run `just apply` in
  # nix/infra/r2-tokens and bump kleinbem-secrets first.
  assertions = [
    # With auth on, ntfy denies anonymous posts: the poller would run but every
    # message would fail.
    {
      assertion = (hasNtfyAuth && hasGithubNotify) -> hasKey "ntfy_dev_token";
      message = "core-pi has ntfy auth and github-notify keys but no ntfy_dev_token in kleinbem-secrets/nix/per-host/core-pi.yaml: github-notify could not post.";
    }
    {
      assertion = acmeDns -> hasKey "caddy_acme_cloudflare_token";
      message = "inventory has a node with publicCert = true, but kleinbem-secrets/nix/per-host/core-pi.yaml has no caddy_acme_cloudflare_token (mint it: nix/infra/r2-tokens `just apply`).";
    }
  ];

  sops = {
    secrets =
      # defaultSopsFile/defaultSopsFormat/validateSopsFiles are set fleet-wide
      # in modules/nixos/base.nix.
      {
        # Vaultwarden — Argon2 PHC hash for the /admin page (ADMIN_TOKEN).
        # Generate: `nix run nixpkgs#vaultwarden -- hash --preset owasp`.
        # Add the value to kleinbem-secrets/nix/shared.yaml (defaultSopsFile).
        # validateSopsFiles = false here, so eval passes before the key exists;
        # activation (sops-install-secrets) needs it present.
        vaultwarden_admin_token = lib.mkIf hasVaultwarden { };
        # Gatus copies the topic into its env file at start (alerting.ntfy).
        ntfy_alert_topic.restartUnits = [ "container@gatus.service" ];
        ntfy_fallback_topic = lib.mkIf hasFallbackTopic {
          sopsFile = hostSops;
          restartUnits = [ "container@gatus.service" ];
        };
      }
      // (
        # Authentik, the shared IdP. Per-container file scoped to core_pi.
        # Social login sources are configured inside Authentik, not here.
        mkPerContainerSecrets {
          container = "authentik";
          keys = [
            "secret_key"
            "postgres_password"
            "bootstrap_admin_password"
            "bootstrap_api_token"
          ];
        }
      )
      // (
        # Ente Auth (auth.kleinbem.dev). Objects live in the in-container
        # Garage (MinIO is off). No postgres_password: ente uses native
        # Postgres with peer auth.
        mkPerContainerSecrets {
          container = "ente";
          keys = [
            "jwt_secret"
            "garage_rpc_secret"
            "s3_access_key_id"
            "s3_secret_access_key"
          ];
        }
      )
      // {
        # Same ente scope, separate file so adding them needed no YubiKey
        # re-encrypt of the main one. museum requires key.encryption and key.hash.
        ente_key_encryption = {
          sopsFile = secretFile "nix/per-container/ente-keys.yaml";
        };
        ente_key_hash = {
          sopsFile = secretFile "nix/per-container/ente-keys.yaml";
        };
      }
      // {
        # Attic Binary Cache
        attic_server_token_rs256 = lib.mkIf hasAttic {
          sopsFile = secretFile "nix/per-host/core-pi.yaml";
        };
        # Read-only pull token — activates modules/nixos/attic-pull.nix (netrc
        # Bearer auth + NetBird routing). Without it the host gets 401 from the
        # private cache and the nightly upgrade rebuilds the linux-rpi kernel
        # on-device until TimeoutStartSec kills it.
        attic_pull_token = { };

        # Included into nix.conf by modules/nixos/core.nix so the daemon can
        # fetch the private kleinbem-secrets repo during upgrades;
        # unauthenticated archive fetches of a private repo always 404.
        github_read_all_token = {
          mode = "0440";
          group = "wheel";
        };

        # Secret ntfy topic — arms the nixos-upgrade-listener (rpi5-node.nix
        # enables it; ConditionPathExists on this secret's path keeps it inert
        # until the key materialises at activation).
        ntfy_deploy_topic = { };

        # ntfy server: declarative users / ACLs / tokens (see hasNtfyAuth).
        ntfy_auth_users = ntfyAuthSecret;
        ntfy_auth_access = ntfyAuthSecret;
        ntfy_auth_tokens = ntfyAuthSecret;

        # GitHub notifications to ntfy (see hasGithubNotify).
        github_notifications_token = githubNotifySecret;
        ntfy_dev_topic = githubNotifySecret;
        ntfy_dev_token = lib.mkIf (hasGithubNotify && hasKey "ntfy_dev_token") { sopsFile = hostSops; };

        # Caddy DNS-01 (see acmeDns).
        caddy_acme_cloudflare_token = lib.mkIf acmeDns { sopsFile = hostSops; };

        # NetBird — consumed by modules/nixos/networking.nix → netbird-autojoin
        # oneshot (`netbird up --setup-key` when the daemon reports NeedsLogin).
        # Only helps fresh enrollments: a registered peer whose SSO login
        # expired refuses setup-key re-auth, so infra/netbird/peers.tf disables
        # login expiration for core-pi instead.
        netbird_setup_key = { };

        # Cloudflare Tunnel
        cloudflare_account_id = lib.mkIf hasCloudflared {
          sopsFile = secretFile "nix/per-host/core-pi.yaml";
        };
        cloudflare_tunnel_id = lib.mkIf hasCloudflared {
          sopsFile = secretFile "nix/per-host/core-pi.yaml";
        };
        cloudflare_tunnel_secret = lib.mkIf hasCloudflared {
          sopsFile = secretFile "nix/per-host/core-pi.yaml";
        };
      };

    # Default mode 0400: ntfy, caddy and atticd read their env file as root via
    # EnvironmentFile=; cloudflared gets its credentials through LoadCredential.
    templates = {
      # Bind-mounted into the ntfy container as /run/secrets/ntfy.env and
      # loaded as its EnvironmentFile (my.containers.ntfy.secretsFile).
      "ntfy.env" = lib.mkIf hasNtfyAuth {
        content = ''
          NTFY_AUTH_USERS=${config.sops.placeholder.ntfy_auth_users}
          NTFY_AUTH_ACCESS=${config.sops.placeholder.ntfy_auth_access}
          NTFY_AUTH_TOKENS=${config.sops.placeholder.ntfy_auth_tokens}
        '';
      };
      # Bind-mounted into the caddy container as /run/secrets/caddy.env
      # (my.containers.caddy.secretsFile).
      "caddy.env" = lib.mkIf acmeDns {
        content = ''
          CLOUDFLARE_API_TOKEN=${config.sops.placeholder.caddy_acme_cloudflare_token}
        '';
      };
      "attic.env" = lib.mkIf hasAttic {
        content = ''
          ATTIC_SERVER_TOKEN_RS256_SECRET_BASE64="${config.sops.placeholder.attic_server_token_rs256}"
        '';
      };
      "cloudflare-tunnel-credentials.json" = lib.mkIf hasCloudflared {
        # The container's bind mount keeps the old file after a rotation.
        restartUnits = lib.optional config.my.containers.cloudflared.enable "container@cloudflared.service";
        content = ''
          {
            "AccountTag": "${config.sops.placeholder.cloudflare_account_id}",
            "TunnelID": "${config.sops.placeholder.cloudflare_tunnel_id}",
            "TunnelName": "core-pi",
            "TunnelSecret": "${config.sops.placeholder.cloudflare_tunnel_secret}"
          }
        '';
      };
    };
  };
}
