# nixos-nvme core host secrets. Secrets under lib.optionalAttrs <feature>.enable
# need no provisioned key while that feature is off; the rest always do.
{
  pkgs,
  config,
  lib,
  myInventory,
  secretFile,
  ...
}:

let
  hostSops = secretFile "nix/per-host/nixos-nvme.yaml";
  # Gated on the key so eval works before it exists (sops-nix fails
  # activation on a missing key).
  hasKey =
    key: builtins.pathExists hostSops && lib.hasInfix "\n${key}:" ("\n" + builtins.readFile hostSops);
  hasHassCliToken = hasKey "hass_cli_token";
  hindsightSops = secretFile "nix/per-container/hindsight.yaml";
  hasHindsightKey =
    builtins.pathExists hindsightSops
    && lib.hasInfix "\nhindsight_api_key:" ("\n" + builtins.readFile hindsightSops);
  hasSkillsRefreshToken = hasKey "skills_refresh_token";
  hasLoginPin = config.my.security.loginNeedsPasswordAndKey && hasKey "martin_login_pin_hash";
  hasRevueWebhookSecret = config.my.containers.revue.enable && hasKey "revue_webhook_secret";
  hasRevueApiKey = config.my.containers.revue.enable && hasKey "revue_api_key";
  # `claude setup-token` output: the daemon's Claude provider then no longer
  # depends on the interactive login, which expires.
  hasRevueClaudeToken = config.my.containers.revue.enable && hasKey "revue_claude_oauth_token";
  hasRevueSecrets = hasRevueWebhookSecret || hasRevueApiKey || hasRevueClaudeToken;
  # Plus the opencode module that reads it.
  opencodeGemini =
    config.home-manager.users.martin.modules.opencode.enable && hasKey "gemini_api_key";
in
{
  # ==========================================
  # SOPS — Secrets Management
  # ==========================================
  sops = {
    # Use host SSH keys for automated decryption (avoids YubiKey prompts for background tasks)
    age.sshKeyPaths = [ "/nix/persist/etc/ssh/ssh_host_ed25519_key" ];
    gnupg.sshKeyPaths = [ ]; # No GPG keys used
    useSystemdActivation = true;
    age.plugins = [
      pkgs.age-plugin-yubikey
      pkgs.age-plugin-tpm
    ];

    # --- Secret Declarations ---
    # Secrets below with an explicit sopsFile live in nix/per-host/nixos-nvme.yaml
    # (only this host + masters can decrypt); everything else falls through to
    # defaultSopsFile (nix/shared.yaml, every NixOS host can decrypt).
    secrets = {
      # Bearer token for the Hindsight memory server (mac-mini), read by
      # nix-presets' modules.mcp.hindsight wrapper.
      hindsight_api_key = lib.mkIf hasHindsightKey {
        sopsFile = hindsightSops;
        owner = "martin";
        group = "users";
        mode = "0400";
      };
      # Long-lived token of HA's `cli` user, read by the hass-cli wrapper in
      # nix-devshells #workspace (never exported into shell environments).
      hass_cli_token = lib.mkIf hasHassCliToken {
        sopsFile = hostSops;
        owner = "martin";
        mode = "0400";
      };
      # API bearer token read by the cr-steward wrapper in nix-devshells #workspace.
      cr_steward_cli_token = {
        sopsFile = secretFile "nix/per-container/coderabbit-steward.yaml";
        key = "coderabbit_steward_api_token";
        owner = "martin";
        mode = "0400";
      };
      # Fine-grained PAT for kleinbem/skills only (contents + pull requests
      # write), read by skills' `just refresh-skills` instead of the gh login.
      skills_refresh_token = lib.mkIf hasSkillsRefreshToken {
        sopsFile = hostSops;
        owner = "martin";
        mode = "0400";
      };
      # Short login PIN next to the fleet password (security/smartcard.nix).
      martin_login_pin_hash = lib.mkIf hasLoginPin { sopsFile = hostSops; };
      # Webhook HMAC secret and non-loopback API key for the Revue PR review daemon.
      revue_webhook_secret = lib.mkIf hasRevueWebhookSecret {
        sopsFile = hostSops;
        mode = "0400";
      };
      revue_api_key = lib.mkIf hasRevueApiKey {
        sopsFile = hostSops;
        mode = "0400";
      };
      revue_claude_oauth_token = lib.mkIf hasRevueClaudeToken {
        sopsFile = hostSops;
        mode = "0400";
      };
      # Gemini API key (aistudio.google.com) for opencode's Google provider:
      # `sops nix/per-host/nixos-nvme.yaml`, add `gemini_api_key: <key>`.
      gemini_api_key = lib.mkIf opencodeGemini {
        sopsFile = hostSops;
        owner = "martin";
        mode = "0400";
      };
      netbird_setup_key = { };
      # Read-only Attic pull token; activates modules/nixos/attic-pull.nix so
      # the daemon substitutes from the private cache.
      attic_pull_token = { };
      rclone_config = {
        owner = "martin";
        group = "wheel";
        mode = "0440";
      };
      github_read_all_token = {
        mode = "0440";
        # The nix-daemon needs to be able to read this file
        group = "wheel";
      };
      # Public U2F key handles only; root-owned so users cannot tamper with
      # sudo/login keys, wheel-readable so Quickshell's user-context lock PAM
      # (omarchy-lock-password) can verify YubiKey touches.
      u2f_keys = {
        owner = "root";
        group = "wheel";
        mode = "0440";
      };
      # Buzz user key for the CLI; the relay's own secrets are gated below.
      buzz_user_private_key = {
        sopsFile = secretFile "nix/per-host/nixos-nvme.yaml";
        owner = "martin";
        group = "users";
        mode = "0400";
      };
      # HA-MCP "Secret URL" (the URL is the credential), read by nix-presets'
      # modules.mcp.homeAssistant wrapper. Create the HA-MCP Server integration
      # in HA, then `sops --set '["ha_mcp_url"] "<url>"' nix/per-host/nixos-nvme.yaml`.
      ha_mcp_url = {
        sopsFile = secretFile "nix/per-host/nixos-nvme.yaml";
        owner = "martin";
        group = "users";
        mode = "0400";
      };

      # Attic push token for `just deployment::push-cache` (the push after a
      # switch). Decrypted by the host key at activation, so the push needs no
      # YubiKey; the recipe falls back to decrypting it with Martin's key
      # where this file is absent.
      attic_push_token = {
        sopsFile = secretFile "nix/per-host/nixos-nvme.yaml";
        owner = "martin";
        group = "users";
        mode = "0400";
      };

      # API Keys
      github_pat = {
        owner = "martin";
        group = "wheel";
        mode = "0440";
      };
      brave_api_key = {
        owner = "martin";
      };
      github_app_id = {
        owner = "martin";
      };
      github_app_installation_id = {
        owner = "martin";
      };

      github_app_private_key = {
        owner = "martin";
      };
      # The same key for revue's container, readable by its uid; martin's copy
      # stays (atlas reads it).
      revue_github_app_private_key = lib.mkIf config.my.containers.revue.enable {
        key = "github_app_private_key";
        uid = 8383;
        gid = 8383;
        mode = "0400";
        restartUnits = [ "container@revue.service" ];
      };

      # Backup Secrets
      restic_password = {
        owner = "martin";
      }; # User backup
      restic_system_password = { }; # Root backup

      # Syncthing
      # syncthing_gui_password = { };
    }
    # Secrets below are gated on their feature: activation fails if a declared
    # key is missing from sops. To enable one, add the key first (e.g.
    # `openssl rand -hex 32` into nix/per-host/nixos-nvme.yaml), then flip the flag.
    # Buzz (Nostr relay). The S3 keys come from the one-time init at the
    # bottom of nix-presets/containers/buzz.nix.
    // lib.optionalAttrs config.my.containers.buzz.enable {
      buzz_relay_private_key.sopsFile = hostSops;
      buzz_garage_rpc_secret.sopsFile = hostSops; # `openssl rand -hex 32`
      buzz_garage_admin_token.sopsFile = hostSops; # `openssl rand -base64 32`
      # 0444: services.typesense reads apiKeyFile as the unprivileged
      # `typesense` user.
      buzz_typesense_api_key = {
        sopsFile = hostSops;
        mode = "0444";
      };
      buzz_s3_access_key.sopsFile = hostSops;
      buzz_s3_secret_key.sopsFile = hostSops;
    }
    # LiteLLM master key: mints virtual keys, teams, budgets.
    // lib.optionalAttrs config.my.containers.litellm.enable {
      litellm_master_key = {
        sopsFile = secretFile "nix/per-host/nixos-nvme.yaml";
      };
    }
    # langfuse_db_password is the password of its least-privilege Postgres role.
    // lib.optionalAttrs config.my.containers.langfuse.enable {
      langfuse_db_password = {
        sopsFile = hostSops;
      };
      langfuse_nextauth_secret = {
        sopsFile = hostSops;
      };
      langfuse_salt = {
        sopsFile = hostSops;
      };
    }
    // lib.optionalAttrs config.my.containers.n8n.enable {
      n8n_encryption_key = {
        sopsFile = hostSops;
      };
      n8n_basic_auth_password = {
        sopsFile = hostSops;
      };
      n8n_jwt_secret = {
        sopsFile = hostSops;
      };
      n8n_user_management_main_user_email = {
        sopsFile = hostSops;
      };
      n8n_user_management_main_user_password = {
        sopsFile = hostSops;
      };
    }
    // lib.optionalAttrs config.my.containers.open-webui.enable {
      openwebui_secret_key = {
        sopsFile = hostSops;
      };
    }
    // lib.optionalAttrs config.my.containers.agent-team.enable {
      langfuse_public_key = {
        sopsFile = hostSops;
      };
      langfuse_secret_key = {
        sopsFile = hostSops;
      };
    }
    # GitHub runner registration token.
    // lib.optionalAttrs config.my.containers.github-runner.enable {
      github_runner_pat = {
        sopsFile = secretFile "nix/per-host/nixos-nvme.yaml";
      };
    }
    // lib.optionalAttrs config.my.containers.paperless.enable {
      paperless_password = {
        neededForUsers = true;
      };
    }
    # AnythingLLM API key (created in its UI, Settings → API Keys) for the
    # vault sync, which runs as a home-manager user service.
    // lib.optionalAttrs config.my.anythingllmVaultSync.enable {
      anythingllm_api_key = {
        owner = "martin";
        sopsFile = secretFile "nix/per-host/nixos-nvme.yaml";
      };
    };
    # (Stalwart's admin secret lives with the container, on mac-mini —
    # hosts/mac-mini/secrets.nix, keyed to nix/per-container/stalwart.yaml.)

    # --- Templated Env Files ---
    # Default mode 0400: each env file is read as root by systemd's
    # EnvironmentFile= inside a privateUsers = "no" container.
    templates =
      lib.optionalAttrs config.my.containers.buzz.enable {
        "buzz.env" = {
          content = ''
            BUZZ_RELAY_PRIVATE_KEY=${config.sops.placeholder.buzz_relay_private_key}
            GARAGE_RPC_SECRET=${config.sops.placeholder.buzz_garage_rpc_secret}
            GARAGE_ADMIN_TOKEN=${config.sops.placeholder.buzz_garage_admin_token}
            # Created via the one-time init at the bottom of
            # nix-presets/containers/buzz.nix (garage bucket create buzz-media
            # + garage key create buzz-relay-key), 2026-08-09.
            BUZZ_S3_ACCESS_KEY=${config.sops.placeholder.buzz_s3_access_key}
            BUZZ_S3_SECRET_KEY=${config.sops.placeholder.buzz_s3_secret_key}
            TYPESENSE_API_KEY=${config.sops.placeholder.buzz_typesense_api_key}
          '';
        };
        # "syncthing.env".content = ''
        #   SYNCTHING_GUI_PASSWORD=${config.sops.placeholder.syncthing_gui_password}
        # '';
      }
      // lib.optionalAttrs config.my.containers.open-webui.enable {
        "openwebui.env".content = ''
          WEBUI_SECRET_KEY=${config.sops.placeholder.openwebui_secret_key}
        '';
      }
      // lib.optionalAttrs config.my.containers.agent-team.enable {
        "agent-team.env".content = ''
          LANGFUSE_PUBLIC_KEY=${config.sops.placeholder.langfuse_public_key}
          LANGFUSE_SECRET_KEY=${config.sops.placeholder.langfuse_secret_key}
        '';
      }
      // lib.optionalAttrs config.my.containers.n8n.enable {
        "n8n.env".content = ''
          N8N_ENCRYPTION_KEY=${config.sops.placeholder.n8n_encryption_key}
          N8N_BASIC_AUTH_PASSWORD=${config.sops.placeholder.n8n_basic_auth_password}
          N8N_USER_MANAGEMENT_JWT_SECRET=${config.sops.placeholder.n8n_jwt_secret}
          N8N_USER_MANAGEMENT_MAIN_USER_EMAIL=${config.sops.placeholder.n8n_user_management_main_user_email}
          N8N_USER_MANAGEMENT_MAIN_USER_PASSWORD=${config.sops.placeholder.n8n_user_management_main_user_password}
        '';
      }
      # json-exporter config for the GitHub Actions dashboard. The token
      # (github_pat, repo scope) has to sit inside the config. 0444 because
      # json-exporter runs as a DynamicUser in the monitoring container.
      //
        lib.optionalAttrs
          (config.my.containers.monitoring.enable && config.my.containers.monitoring.githubMetrics.enable)
          {
            "json-exporter.yml" = {
              mode = "0444";
              content = ''
                modules:
                  runners:
                    headers:
                      Authorization: "Bearer ${config.sops.placeholder.github_pat}"
                      Accept: "application/vnd.github+json"
                      X-GitHub-Api-Version: "2022-11-28"
                    metrics:
                      - name: github_runner
                        type: object
                        help: "Self-hosted runner (value=busy 1/0; label status=online/offline)"
                        path: '{.runners[*]}'
                        labels:
                          name: '{.name}'
                          status: '{.status}'
                        values:
                          busy: '{.busy}'
                  runs_count:
                    headers:
                      Authorization: "Bearer ${config.sops.placeholder.github_pat}"
                      Accept: "application/vnd.github+json"
                      X-GitHub-Api-Version: "2022-11-28"
                    metrics:
                      - name: github_workflow_runs
                        type: value
                        help: "Workflow runs in the queried status"
                        path: '{.total_count}'
              '';
            };
          }
      // lib.optionalAttrs config.my.containers.langfuse.enable {
        # 0400: carries the DB password; root reads it inside the container.
        "langfuse.env" = {
          mode = "0400";
          content = ''
            DATABASE_URL=postgresql://langfuse:${config.sops.placeholder.langfuse_db_password}@10.85.46.124:5432/langfuse
            NEXTAUTH_SECRET=${config.sops.placeholder.langfuse_nextauth_secret}
            SALT=${config.sops.placeholder.langfuse_salt}
            NEXTAUTH_URL=http://${myInventory.network.nodes.langfuse.ip}:3000
          '';
        };
      }
      // lib.optionalAttrs config.my.containers.litellm.enable {
        "litellm.env" = {
          content = ''
            LITELLM_MASTER_KEY=${config.sops.placeholder.litellm_master_key}
            # Per-backend API keys go here as they're added — each backend's
            # apiKeyEnvVar (my.containers.litellm.backends[].apiKeyEnvVar)
            # must name a var defined in this file. Current backends
            # (qwen-32b-ollama, gemma-2b-orin) are unauthenticated local
            # servers, apiKeyEnvVar = null, nothing needed here for them yet.
          '';
        };
      }
      // lib.optionalAttrs hasRevueSecrets {
        # Read by systemd in the container as root.
        "revue.env" = {
          mode = "0400";
          restartUnits = [ "container@revue.service" ];
          content =
            lib.optionalString hasRevueWebhookSecret ''
              REVUE_WEBHOOK_SECRET=${config.sops.placeholder.revue_webhook_secret}
            ''
            + lib.optionalString hasRevueApiKey ''
              REVUE_API_KEY=${config.sops.placeholder.revue_api_key}
            ''
            + lib.optionalString hasRevueClaudeToken ''
              CLAUDE_CODE_OAUTH_TOKEN=${config.sops.placeholder.revue_claude_oauth_token}
            ''
            + ''
              GITHUB_APP_ID=${config.sops.placeholder.github_app_id}
              GITHUB_APP_PRIVATE_KEY_FILE=/run/secrets/github-app.pem
            '';
        };
      };
  };

  my.security.loginPinHashFile = lib.mkIf hasLoginPin config.sops.secrets.martin_login_pin_hash.path;

  home-manager.users.martin.modules.opencode.googleApiKeyFile =
    lib.mkIf opencodeGemini config.sops.secrets.gemini_api_key.path;
}
