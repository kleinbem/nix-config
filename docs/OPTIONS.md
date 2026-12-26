# `modules.*`, `my.*` Options Index

> **Auto-generated** by `nix-surveyor docs options`. Do not edit by hand.
>
> Regenerate with `just dev::sync-agent`.

Use this index to find (1) where an option is declared, (2) which files set it (any value, `enable = false` included) and (3) where it is enabled. Before editing a module, grep this file for the namespace to see the blast radius. Read from the evaluated hosts; `nix-config/docs/surveyor-index.json` has the same per option. An option that only a module no host loads declares is not listed.

**Options indexed:** 1159 in 116 groups  
**Hosts evaluated:** 9

---

## `modules.ai-agents`

### `modules.ai-agents`

- **Declared:** `nix-config/modules/home-manager/ai-agents.nix:341`
- **Sub-options:** `claude.settings`, `crashHandler.enable`, `defaultAgent`, `enable`, `goose.extraPackages`, `goose.mcpExtensions`, `goose.ntfy.minSeconds`, `goose.ntfy.tokenFile`, `goose.ntfy.topicFile`, `goose.ntfy.url`, `installAgents`, `skills.enable`
- **Configured in:** `user:martin`
- **Enabled on:** hm: martin@nixos-nvme

## `modules.android`

### `modules.android`

- **Declared:** `nix-config/modules/home-manager/android.nix:498`
- **Sub-options:** `enable`
- **Configured in:** `user:martin`
- **Enabled on:** hm: martin@nixos-nvme

## `modules.cadre`

### `modules.cadre`

- **Declared:** `nix-config/modules/home-manager/cadre.nix:17`
- **Sub-options:** `desktop`, `enable`
- **Configured in:** `user:martin`
- **Enabled on:** hm: martin@nixos-nvme

## `modules.devshell-launchers`

### `modules.devshell-launchers`

- **Declared:** `nix-devshells/modules/home-manager.nix:14`
- **Sub-options:** `enable`, `flakePath`
- **Configured in:** `user:martin`
- **Enabled on:** hm: martin@nixos-nvme

## `modules.gnome`

### `modules.gnome`

- **Declared:** `nix-config/modules/home-manager/gnome.nix:9`
- **Sub-options:** `enable`
- **Configured in:** `host:mac-mini`, `user:martin`
- **Enabled on:** hm: martin@mac-mini, martin@nixos-nvme

## `modules.herdr`

### `modules.herdr`

- **Declared:** `nix-presets/herdr.nix:268`
- **Sub-options:** `enable`, `fleetRoot`, `ntfy.tokenFile`, `ntfy.topicFile`, `ntfy.url`
- **Configured in:** `user:martin`
- **Enabled on:** hm: martin@nixos-nvme

## `modules.mcp`

### `modules.mcp`

- **Declared:** `nix-presets/mcp.nix:10`
- **Sub-options:** `agentTaskQueue.enable`, `bambu.accessCodeFile`, `bambu.enable`, `bambu.printerIp`, `bambu.serialNumber`, `blender.enable`, `buzz.enable`, `enable`, `filesystem.enable`, `freecad.enable`, `gimp.enable`, `github.enable`, `hindsight.bank`, `hindsight.enable`, `hindsight.tokenFile`, `hindsight.url`, `homeAssistant.enable`, `homeAssistant.urlFile`, `memory.enable`, `memory.filePath`, `openscad.enable`, `projectDir`, `sequentialThinking.enable`, `servers`, `servers.<name>.args`, `servers.<name>.command`, `servers.<name>.env`, `svelte.enable`, `workspaceAtlas.enable`, `workspaceAtlas.scriptPath`
- **Configured in:** `preset:nix-presets/mcp.nix`, `user:martin`
- **Enabled on:** hm: martin@nixos-nvme

## `modules.opencode`

### `modules.opencode`

- **Declared:** `nix-presets/opencode.nix:34`
- **Sub-options:** `enable`, `googleApiKeyFile`
- **Configured in:** `user:martin`
- **Enabled on:** hm: martin@nixos-nvme

## `modules.service-launchers`

### `modules.service-launchers`

- **Declared:** `nix-config/modules/home-manager/service-launchers.nix:36`
- **Sub-options:** `enable`
- **Configured in:** `user:martin`
- **Enabled on:** _(nowhere)_

## `modules.syncthing`

### `modules.syncthing`

- **Declared:** `nix-config/modules/home-manager/syncthing.nix:9`
- **Sub-options:** `enable`, `vaultPath`
- **Configured in:** `user:martin`
- **Enabled on:** _(nowhere)_

## `modules.vcs`

### `modules.vcs`

- **Declared:** `nix-presets/vcs.nix:23`
- **Sub-options:** `jjToolboxBin`
- **Configured in:** _(not set anywhere)_

## `my.android`

### `my.android`

- **Declared:** `nix-config/modules/nixos/android.nix:13`
- **Sub-options:** `autoShizuku`, `enable`, `loopbackCam`, `weylus`
- **Configured in:** `host:nixos-nvme`
- **Enabled on:** nixos-nvme

## `my.attic-push`

### `my.attic-push`

- **Declared:** `nix-presets/attic-push.nix:13`
- **Sub-options:** `enable`, `tokenFile`
- **Configured in:** `host:orin-nano`
- **Enabled on:** orin-nano

## `my.atticPull`

### `my.atticPull`

- **Declared:** `nix-config/modules/nixos/attic-pull.nix:18`
- **Sub-options:** `cacheHostIp`, `manageHostsEntry`
- **Configured in:** `host:core-pi`, `nix-config/modules/nixos/ai-hardening.nix`

## `my.audio`

### `my.audio.jabra`

- **Declared:** `nix-config/modules/nixos/audio.nix:103`
- **Sub-options:** `preferred`
- **Configured in:** `host:nixos-nvme`

### `my.audio.jabra.buttons`

- **Declared:** `nix-config/modules/nixos/audio.nix:113`
- **Sub-options:** `enable`, `smartButtonCommand`
- **Configured in:** _(not set anywhere)_
- **Enabled on:** _(nowhere)_

## `my.backup`

### `my.backup`

- **Declared:** `nix-presets/nixosModules/backup-engine/default.nix:24`
- **Sub-options:** `bulk.checkOpts`, `bulk.passwordFile`, `bulk.pruneOpts`, `bulk.schedule`, `destinations`, `destinations.<name>.pruneSecureAfterDays`, `destinations.<name>.rcloneConfigFile`, `destinations.<name>.remote`, `destinations.<name>.required`, `destinations.<name>.resticExtraOptions`, `destinations.<name>.tiers`, `enable`, `freshness.maxAgeHours`, `freshness.schedule`, `heartbeat.baseUrl`, `heartbeat.pingKeyFile`, `hostName`, `items`, `items.<name>.command`, `items.<name>.exclude`, `items.<name>.paths`, `items.<name>.postgres`, `items.<name>.postgres.*.machine`, `items.<name>.postgres.*.podman`, `items.<name>.postgres.*.user`, `items.<name>.sqlite`, `items.<name>.stopUnits`, `items.<name>.tier`, `jobs`, `notify.command`, `secure.agePlugins`, `secure.recipients`, `secure.schedule`, `stateDir`, `warnIfDisabled`
- **Configured in:** `host:container-factory`, `host:core-pi`, `host:hass-pi`, `host:mac-mini`, `host:nasbook`, `host:nixos-nvme`, `host:orin-nano`, `nix-config/modules/nixos/backup.nix`, `nix-config/modules/nixos/heartbeat.nix`, `nix-config/modules/nixos/services/tang.nix`, `preset:nix-presets/flake.nix#nixosModules.all`, `preset:nix-presets/flake.nix#nixosModules.authentik`, `preset:nix-presets/flake.nix#nixosModules.buzz`, `preset:nix-presets/flake.nix#nixosModules.caddy`, `preset:nix-presets/flake.nix#nixosModules.caido`, `preset:nix-presets/flake.nix#nixosModules.coderabbit-steward`, `preset:nix-presets/flake.nix#nixosModules.dev-db`, `preset:nix-presets/flake.nix#nixosModules.ente`, `preset:nix-presets/flake.nix#nixosModules.forgejo`, `preset:nix-presets/flake.nix#nixosModules.hindsight`, `preset:nix-presets/flake.nix#nixosModules.home-assistant`, `preset:nix-presets/flake.nix#nixosModules.miniflux`, `preset:nix-presets/flake.nix#nixosModules.music-assistant`, `preset:nix-presets/flake.nix#nixosModules.node-red`, `preset:nix-presets/flake.nix#nixosModules.open-webui`, `preset:nix-presets/flake.nix#nixosModules.paperless`, `preset:nix-presets/flake.nix#nixosModules.photo-frame-container`, `preset:nix-presets/flake.nix#nixosModules.qbittorrent`, `preset:nix-presets/flake.nix#nixosModules.revue`, `preset:nix-presets/flake.nix#nixosModules.roundcube`, `preset:nix-presets/flake.nix#nixosModules.stalwart`, `preset:nix-presets/flake.nix#nixosModules.vaultwarden`, `preset:nix-presets/nixosModules/backup-engine/default.nix`
- **Enabled on:** core-pi, hass-pi, mac-mini, nasbook, nixos-nvme, orin-nano

## `my.boot`

### `my.boot.clevis-initrd`

- **Declared:** `nix-config/modules/nixos/clevis-initrd.nix:65`
- **Sub-options:** `enable`, `fallbackMessage`, `hostIp`, `luksDevice`, `networkInterface`, `secretFile`
- **Configured in:** `host:core-pi`, `host:hass-pi`, `host:mac-mini`, `host:nasbook`, `host:nixos-nvme`, `host:orin-nano`
- **Enabled on:** core-pi, hass-pi, mac-mini, nasbook, nixos-nvme, orin-nano

### `my.boot.initrd-fan`

- **Declared:** `nix-config/modules/nixos/initrd-fan.nix:62`
- **Sub-options:** `enable`, `kernelModules`, `pwm`
- **Configured in:** `host:orin-nano`
- **Enabled on:** orin-nano

## `my.claudeCode`

### `my.claudeCode`

- **Declared:** `nix-config/modules/nixos/claude-code.nix:17`
- **Sub-options:** `enable`, `settings`
- **Configured in:** `host:nixos-nvme`, `nix-config/modules/nixos/claude-code.nix`
- **Enabled on:** nixos-nvme

## `my.containers`

### `my.containers`

- **Declared:** `nix-presets/containers/common.nix:3`
- **Sub-options:** `standaloneRunner`
- **Configured in:** _(not set anywhere)_

### `my.containers.agent-team`

- **Declared:** `nix-presets/containers/agent-team.nix:19`, `nix-presets/lib/tls-options.nix:8`
- **Sub-options:** `agents`, `agents.<name>.allowDelegation`, `agents.<name>.backstory`, `agents.<name>.goal`, `agents.<name>.llm`, `agents.<name>.memory`, `agents.<name>.role`, `agents.<name>.verbose`, `authorizedKeys`, `autoStart`, `cpuLimit`, `enable`, `hostDataDir`, `ip`, `langfuse.enable`, `langfuse.host`, `langfuse.publicKey`, `langfuse.secretKey`, `litellmUrl`, `manager.humanInTheLoop`, `manager.llm`, `manager.process`, `memoryLimit`, `model`, `secretsFile`, `task.agent`, `task.description`, `task.expectedOutput`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:nasbook`, `host:nixos-nvme`
- **Enabled on:** _(nowhere)_

### `my.containers.agent-zero`

- **Declared:** `nix-presets/containers/agent-zero.nix:85`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `enable`, `hostDataDir`, `ip`, `memoryLimit`, `modelPreset`, `ollamaUrl`, `secretsFile`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`, `vllmUrl`
- **Configured in:** `host:container-factory`, `host:mac-mini`, `host:nixos-nvme`
- **Enabled on:** _(nowhere)_

### `my.containers.anythingllm`

- **Declared:** `nix-presets/containers/anythingllm.nix:13`
- **Sub-options:** `enable`, `hostDataDir`, `ip`, `llmUrl`, `memoryLimit`, `modelName`
- **Configured in:** `host:container-factory`, `host:mac-mini`
- **Enabled on:** _(nowhere)_

### `my.containers.attic`

- **Declared:** `nix-presets/containers/attic.nix:15`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `autoReap.enable`, `autoReap.schedule`, `autoStart`, `enable`, `hostDataDir`, `ip`, `secretsFile`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`, `upstreamCacheKeyNames`
- **Configured in:** `host:container-factory`, `host:core-pi`
- **Enabled on:** container-factory-aarch64, core-pi

### `my.containers.authentik`

- **Declared:** `nix-presets/containers/authentik.nix:29`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `bootstrapAdminPasswordFile`, `bootstrapApiTokenFile`, `domain`, `enable`, `hostDataDir`, `ip`, `memoryLimit`, `postgresPasswordFile`, `secretKeyFile`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:core-pi`
- **Enabled on:** container-factory-aarch64, core-pi

### `my.containers.backup`

- **Declared:** `nix-presets/containers/backup.nix:13`
- **Sub-options:** `enable`, `ip`, `memoryLimit`, `passwordFile`, `rcloneConfigFile`, `systemPasswordFile`, `systemTargets`, `targets`
- **Configured in:** `host:container-factory`, `host:nixos-nvme`
- **Enabled on:** container-factory, nixos-nvme

### `my.containers.buzz`

- **Declared:** `nix-presets/containers/buzz.nix:42`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `egress.lanAllowlist`, `egress.restrictLan`, `enable`, `hostDataDir`, `ip`, `membership.members`, `membership.ownerPubkey`, `membership.require`, `memoryLimit`, `package`, `pairingRelayUrl`, `relayUrl`, `secretsFile`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`, `typesenseApiKeyFile`
- **Configured in:** `host:container-factory`, `host:nixos-nvme`
- **Enabled on:** container-factory, nixos-nvme

### `my.containers.caddy`

- **Declared:** `nix-presets/containers/caddy/default.nix:21`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `authUpstream`, `enable`, `globalMaintenance`, `hostBridge`, `hostDataDir`, `hostIP`, `ip`, `memoryLimit`, `proxyTargets`, `secretsFile`, `staticSites`, `staticSites.<name>.hostPath`, `staticSites.<name>.index`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:core-pi`, `host:nixos-nvme`
- **Enabled on:** core-pi

### `my.containers.caido`

- **Declared:** `nix-presets/containers/caido.nix:17`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `enable`, `hostDataDir`, `ip`, `memoryLimit`, `port`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:nixos-nvme`
- **Enabled on:** container-factory, nixos-nvme

### `my.containers.cloudflared`

- **Declared:** `nix-presets/containers/cloudflared.nix:16`, `nix-presets/flake.nix#nixosModules.all`, `nix-presets/flake.nix#nixosModules.cloudflared`
- **Sub-options:** `credentialsFile`, `default`, `egress.allowGateway`, `egress.lanAllowlist`, `egress.restrictLan`, `enable`, `ingress`, `ip`, `memoryLimit`, `noTLSVerify`, `tunnel`
- **Configured in:** `host:container-factory`, `host:core-pi`
- **Enabled on:** container-factory-aarch64, core-pi

### `my.containers.code-server`

- **Declared:** `nix-presets/containers/code-server.nix:15`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `allowedSources`, `autoStart`, `enable`, `hostDataDir`, `ip`, `memoryLimit`, `privateUsers`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`, `user`
- **Configured in:** `host:container-factory`, `host:nixos-nvme`
- **Enabled on:** container-factory, nixos-nvme

### `my.containers.coderabbit-steward`

- **Declared:** `nix-presets/containers/coderabbit-steward.nix:31`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `domain`, `enable`, `hostDataDir`, `ip`, `memoryLimit`, `mode`, `port`, `privateKeyFile`, `secretsFile`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`, `trustAuthentikHeader`
- **Configured in:** `host:container-factory`, `host:nasbook`
- **Enabled on:** container-factory, nasbook

### `my.containers.comfyui`

- **Declared:** `nix-presets/containers/comfyui.nix:14`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `autoStart`, `enable`, `enableAudio`, `enableGPU`, `enableVideo`, `hostDataDir`, `ip`, `memoryLimit`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:nixos-nvme`
- **Enabled on:** _(nowhere)_

### `my.containers.crowdsec`

- **Declared:** `nix-presets/containers/crowdsec.nix:14`
- **Sub-options:** `enable`, `hostDataDir`, `ip`, `memoryLimit`
- **Configured in:** `host:container-factory`, `host:core-pi`
- **Enabled on:** container-factory-aarch64, core-pi

### `my.containers.cups`

- **Declared:** `nix-presets/containers/cups.nix:13`
- **Sub-options:** `enable`, `hostDataDir`, `ip`, `memoryLimit`, `privateUsers`
- **Configured in:** `host:container-factory`, `host:core-pi`, `host:nixos-nvme`
- **Enabled on:** container-factory-aarch64, core-pi

### `my.containers.dashboard`

- **Declared:** `nix-presets/containers/dashboard/foyer/default.nix:24`, `nix-presets/containers/dashboard/options.nix:7`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `configFile`, `enable`, `feedDir`, `gatusUrl`, `hostBridgeIp`, `ip`, `memoryLimit`, `secretsFile`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:core-pi`
- **Enabled on:** container-factory-aarch64, core-pi

### `my.containers.dev-db`

- **Declared:** `nix-presets/containers/dev-db.nix:17`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `allowedClients`, `enable`, `hostDataDir`, `initialDatabases`, `ip`, `memoryLimit`, `postgresPort`, `redisPort`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:nixos-nvme`
- **Enabled on:** container-factory, nixos-nvme

### `my.containers.ente`

- **Declared:** `nix-presets/containers/ente.nix:34`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `domain`, `enable`, `garage.capacity`, `garage.enable`, `garage.memoryMax`, `garage.rpcSecretFile`, `hostDataDir`, `ip`, `jwtSecretFile`, `keyEncryptionFile`, `keyHashFile`, `memoryLimit`, `minio.enable`, `minioRootPasswordFile`, `s3.accessKeyIdFile`, `s3.backend`, `s3.bucket`, `s3.secretAccessKeyFile`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:core-pi`
- **Enabled on:** container-factory-aarch64, core-pi

### `my.containers.forgejo`

- **Declared:** `nix-presets/containers/forgejo.nix:30`, `nix-presets/lib/oidc-options.nix:9`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `actions.enable`, `admin.email`, `admin.name`, `admin.passwordFile`, `domain`, `enable`, `hostDataDir`, `ip`, `memoryLimit`, `mirrors.github.allowLocalNetworks`, `mirrors.github.apiUrl`, `mirrors.github.cloneBase`, `mirrors.github.includeForks`, `mirrors.github.interval`, `mirrors.github.owners`, `oidc.clientId`, `oidc.clientSecretFile`, `oidc.enable`, `oidc.issuerUrl`, `oidc.scopes`, `port`, `ssh.enable`, `ssh.port`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:nasbook`
- **Enabled on:** container-factory, nasbook

### `my.containers.frigate`

- **Declared:** `nix-presets/containers/frigate.nix:33`
- **Sub-options:** `detector`, `enable`, `enableGPU`, `enableHailo`, `environmentFile`, `hostDataDir`, `innerConfig`, `ip`, `jetson`, `jetsonDevices`, `mediaDir`, `memoryLimit`
- **Configured in:** `host:container-factory`, `host:orin-nano`
- **Enabled on:** container-factory-aarch64, orin-nano

### `my.containers.gatus`

- **Declared:** `nix-presets/containers/gatus.nix:75`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `alerting.fallback.priority`, `alerting.fallback.topicFile`, `alerting.fallback.url`, `alerting.ntfy.priority`, `alerting.ntfy.tokenFile`, `alerting.ntfy.topicFile`, `alerting.ntfy.url`, `enable`, `endpointsFile`, `ip`, `memoryLimit`, `port`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:core-pi`
- **Enabled on:** container-factory-aarch64, core-pi

### `my.containers.github-runner`

- **Declared:** `nix-presets/containers/github-runner.nix:46`
- **Sub-options:** `enable`, `hostDataDir`, `ip`, `memoryLimit`, `runners`, `runners.<name>.buildTools`, `runners.<name>.extraLabels`, `runners.<name>.extraPackages`, `runners.<name>.name`, `runners.<name>.unlockPodman`, `runners.<name>.url`, `secretsFile`
- **Configured in:** `host:nixos-nvme`
- **Enabled on:** _(nowhere)_

### `my.containers.hermes`

- **Declared:** `nix-presets/containers/hermes.nix:15`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `discord.enable`, `egress.lanAllowlist`, `egress.restrictLan`, `enable`, `hostDataDir`, `ip`, `memoryLimit`, `ollamaUrl`, `secretsFile`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`, `vllmUrl`
- **Configured in:** `host:container-factory`, `host:mac-mini`
- **Enabled on:** container-factory, mac-mini

### `my.containers.hindsight`

- **Declared:** `nix-presets/containers/hindsight.nix:28`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `embeddings.model`, `embeddings.threads`, `enable`, `environment`, `hostDataDir`, `ip`, `llm.baseUrl`, `llm.keyless`, `llm.model`, `llm.provider`, `memoryLimit`, `package`, `port`, `requireApiKey`, `secretsFile`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:mac-mini`
- **Enabled on:** container-factory, mac-mini

### `my.containers.home-assistant`

- **Declared:** `nix-presets/containers/home-assistant.nix:15`
- **Sub-options:** `enable`, `enableBluetooth`, `enableUSB`, `hostDataDir`, `ip`, `lanUrl`, `memoryLimit`
- **Configured in:** `host:container-factory`, `host:hass-pi`
- **Enabled on:** container-factory-aarch64, hass-pi

### `my.containers.langflow`

- **Declared:** `nix-presets/containers/langflow.nix:14`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `autoStart`, `enable`, `hostDataDir`, `ip`, `memoryLimit`, `secretsFile`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:nixos-nvme`
- **Enabled on:** _(nowhere)_

### `my.containers.langfuse`

- **Declared:** `nix-presets/containers/langfuse.nix:18`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `autoStart`, `dbPasswordFile`, `enable`, `hostDataDir`, `ip`, `memoryLimit`, `secretsFile`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:nixos-nvme`
- **Enabled on:** _(nowhere)_

### `my.containers.langgraph`

- **Declared:** `nix-config/modules/nixos/containers/langgraph.nix:28`
- **Sub-options:** `autoStart`, `enable`, `hostDataDir`, `ip`, `memoryLimit`, `port`
- **Configured in:** `host:nixos-nvme`
- **Enabled on:** _(nowhere)_

### `my.containers.litellm`

- **Declared:** `nix-presets/containers/litellm.nix:14`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `autoStart`, `backends`, `backends.*.apiKeyEnvVar`, `backends.*.model`, `backends.*.name`, `backends.*.url`, `enable`, `hostDataDir`, `ip`, `masterKeyEnvVar`, `memoryLimit`, `secretsFile`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:nixos-nvme`
- **Enabled on:** _(nowhere)_

### `my.containers.llama-cpp`

- **Declared:** `nix-presets/containers/llama-cpp.nix:42`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `contextSize`, `enable`, `enableCuda`, `gpuLayers`, `ip`, `memoryLimit`, `modelPath`, `port`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:orin-nano`
- **Enabled on:** _(nowhere)_

### `my.containers.loki`

- **Declared:** `nix-presets/containers/loki.nix:14`
- **Sub-options:** `enable`, `hostDataDir`, `ip`, `memoryLimit`
- **Configured in:** `host:container-factory`, `host:nasbook`, `host:nixos-nvme`
- **Enabled on:** container-factory, nasbook

### `my.containers.miniflux`

- **Declared:** `nix-presets/containers/miniflux.nix:28`, `nix-presets/lib/oidc-options.nix:9`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `adminCredentialsFile`, `domain`, `enable`, `hostDataDir`, `ip`, `memoryLimit`, `oidc.clientId`, `oidc.clientSecretFile`, `oidc.enable`, `oidc.issuerUrl`, `oidc.scopes`, `pollingFrequency`, `port`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:nasbook`
- **Enabled on:** container-factory, nasbook

### `my.containers.monitoring`

- **Declared:** `nix-presets/containers/monitoring.nix:17`
- **Sub-options:** `enable`, `githubMetrics.configFile`, `githubMetrics.enable`, `githubMetrics.port`, `githubMetrics.repos`, `githubMetrics.scrapeInterval`, `grafanaEnvFile`, `grafanaOidc.clientId`, `grafanaOidc.clientSecretFile`, `grafanaOidc.enable`, `hostDataDir`, `ip`, `lokiUrl`, `nodeTargets`, `ntfy.authConfigFile`, `ntfy.enable`, `ntfy.topic`, `ntfy.url`, `ollamaTargets`, `vllmTargets`
- **Configured in:** `host:container-factory`, `host:mac-mini`, `host:nasbook`, `host:nixos-nvme`
- **Enabled on:** container-factory, mac-mini

### `my.containers.music-assistant`

- **Declared:** `nix-presets/containers/music-assistant.nix:15`
- **Sub-options:** `enable`, `hostDataDir`, `ip`, `mediaDir`, `memoryLimit`, `providers`
- **Configured in:** `host:container-factory`, `host:hass-pi`
- **Enabled on:** container-factory-aarch64, hass-pi

### `my.containers.n8n`

- **Declared:** `nix-presets/containers/n8n.nix:16`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `enable`, `hostDataDir`, `ip`, `memoryLimit`, `noteDirs`, `secretsFile`, `standaloneRunner`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:nixos-nvme`
- **Enabled on:** _(nowhere)_

### `my.containers.netdata`

- **Declared:** `nix-presets/containers/netdata.nix:14`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `enable`, `hostDataDir`, `ip`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:nixos-nvme`
- **Enabled on:** container-factory, nixos-nvme

### `my.containers.nextcloud`

- **Declared:** `nix-presets/containers/nextcloud.nix:15`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `adminPasswordFile`, `dbPasswordFile`, `domain`, `enable`, `enabledApps`, `hostDataDir`, `ip`, `memoryLimit`, `oidcUpstream`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** _(not set anywhere)_
- **Enabled on:** _(nowhere)_

### `my.containers.node-red`

- **Declared:** `nix-presets/containers/node-red.nix:20`
- **Sub-options:** `adminPasswordHashFile`, `adminUser`, `enable`, `hostDataDir`, `ip`, `memoryLimit`, `port`, `withNpmAndGcc`
- **Configured in:** `host:container-factory`
- **Enabled on:** container-factory-aarch64

### `my.containers.ntfy`

- **Declared:** `nix-presets/containers/ntfy.nix:14`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `baseUrl`, `enable`, `ip`, `memoryLimit`, `secretsFile`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:core-pi`
- **Enabled on:** container-factory-aarch64, core-pi

### `my.containers.ollama`

- **Declared:** `nix-presets/containers/ollama.nix:14`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `acceleration`, `autoStart`, `enable`, `hostDataDir`, `ip`, `memoryLimit`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:nixos-nvme`, `host:orin-nano`
- **Enabled on:** _(nowhere)_

### `my.containers.open-webui`

- **Declared:** `nix-presets/containers/open-webui.nix:21`, `nix-presets/lib/oidc-options.nix:9`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `enable`, `enableAudio`, `enableVideo`, `hostDataDir`, `ip`, `memoryLimit`, `oidc.clientId`, `oidc.enable`, `oidc.issuerUrl`, `oidc.scopes`, `ollamaUrl`, `openaiUrl`, `secretsFile`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`, `vllmUrl`
- **Configured in:** `host:container-factory`, `host:mac-mini`, `host:nixos-nvme`
- **Enabled on:** container-factory, mac-mini

### `my.containers.openclaw`

- **Declared:** `nix-presets/containers/openclaw.nix:15`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `egress.lanAllowlist`, `egress.restrictLan`, `enable`, `enableAudio`, `enableUSB`, `enableVideo`, `hostDataDir`, `ip`, `memoryLimit`, `ollamaUrl`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`, `vllmUrl`
- **Configured in:** `host:container-factory`, `host:hass-pi`, `host:nixos-nvme`
- **Enabled on:** container-factory-aarch64, hass-pi

### `my.containers.paperless`

- **Declared:** `nix-presets/containers/paperless.nix:15`
- **Sub-options:** `enable`, `hostConsumptionDir`, `hostDataDir`, `ip`, `memoryLimit`, `passwordFile`
- **Configured in:** `host:container-factory`, `host:nasbook`, `host:nixos-nvme`
- **Enabled on:** container-factory, nasbook

### `my.containers.persona-runtime`

- **Declared:** `nix-presets/containers/persona-runtime.nix:156`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `autoStart`, `egress.lanAllowlist`, `egress.restrictLan`, `enable`, `gitConfigFile`, `hostDataDir`, `ip`, `memoryLimit`, `personas`, `personas.<name>.apiKeyPath`, `personas.<name>.email`, `personas.<name>.fullName`, `personas.<name>.signingKeyPath`, `personas.<name>.tool`, `secretsEnvFile`, `signingKeyFile`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:mac-mini`
- **Enabled on:** mac-mini

### `my.containers.photo-frame`

- **Declared:** `nix-presets/containers/photo-frame.nix:17`, `nix-presets/flake.nix#nixosModules.all`, `nix-presets/flake.nix#nixosModules.photo-frame-container`
- **Sub-options:** `allowedClients`, `egress.allowGateway`, `egress.lanAllowlist`, `egress.restrictLan`, `enable`, `ip`, `memoryLimit`, `photoDir`, `port`, `tls.airlock`
- **Configured in:** `host:container-factory`, `host:hass-pi`
- **Enabled on:** container-factory-aarch64, hass-pi

### `my.containers.playground`

- **Declared:** `nix-presets/containers/playground.nix:28`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `enable`, `hostDataDir`, `ip`, `memoryLimit`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`, `user`
- **Configured in:** `host:container-factory`, `host:nixos-nvme`
- **Enabled on:** _(nowhere)_

### `my.containers.qbittorrent`

- **Declared:** `nix-presets/containers/qbittorrent.nix:17`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `downloadsDir`, `enable`, `hostDataDir`, `ip`, `memoryLimit`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`, `torrentingPort`, `webuiPort`
- **Configured in:** `host:container-factory`, `host:nasbook`
- **Enabled on:** container-factory, nasbook

### `my.containers.qdrant`

- **Declared:** `nix-presets/containers/qdrant.nix:15`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `enable`, `hostDataDir`, `ip`, `memoryLimit`, `package`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:nasbook`, `host:nixos-nvme`
- **Enabled on:** container-factory, nasbook

### `my.containers.revue`

- **Declared:** `nix-presets/containers/revue.nix:40`, `nix-presets/flake.nix#nixosModules.all`, `nix-presets/flake.nix#nixosModules.revue`
- **Sub-options:** `allowedClients`, `claudeModel`, `databaseFromSecrets`, `databaseUrl`, `domain`, `egress.allowGateway`, `egress.lanAllowlist`, `egress.restrictLan`, `enable`, `hostDataDir`, `ip`, `memoryLimit`, `port`, `secretFiles`, `secretsFile`, `settings`, `skillsDir`, `trustedRepos`
- **Configured in:** `host:container-factory`
- **Enabled on:** container-factory

### `my.containers.roundcube`

- **Declared:** `nix-presets/containers/roundcube.nix:17`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `domain`, `enable`, `hostDataDir`, `ip`, `mailDomain`, `mailHost`, `memoryLimit`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`, `verifyMailCert`
- **Configured in:** `host:container-factory`, `host:nasbook`
- **Enabled on:** container-factory, nasbook

### `my.containers.stalwart`

- **Declared:** `nix-presets/containers/stalwart.nix:43`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `accounts`, `accounts.<name>.admin`, `accounts.<name>.description`, `accounts.<name>.emailFile`, `accounts.<name>.emails`, `accounts.<name>.secretFile`, `adminPasswordFile`, `domain`, `enable`, `hostDataDir`, `ip`, `memoryLimit`, `relaySecretFile`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:nasbook`
- **Enabled on:** container-factory, nasbook

### `my.containers.syncthing`

- **Declared:** `nix-presets/containers/syncthing.nix:13`
- **Sub-options:** `enable`, `hostDataDir`, `ip`, `memoryLimit`, `secretsFile`, `user`, `vaults`
- **Configured in:** `host:container-factory`, `host:nasbook`, `host:nixos-nvme`, `host:orin-nano`
- **Enabled on:** container-factory, container-factory-aarch64, nasbook, nixos-nvme, orin-nano

### `my.containers.vaultwarden`

- **Declared:** `nix-presets/containers/vaultwarden.nix:24`, `nix-presets/lib/tls-options.nix:6`
- **Sub-options:** `adminTokenFile`, `domain`, `enable`, `hostDataDir`, `invitationsAllowed`, `ip`, `memoryLimit`, `port`, `signupsAllowed`, `smtp`, `smtp.from`, `smtp.fromName`, `smtp.host`, `smtp.passwordFile`, `smtp.port`, `smtp.security`, `smtp.username`, `tls.airlock`, `tls.allowedClients`, `tls.enable`, `tls.pkiDir`, `tls.serverPort`, `tls.upstreams`, `tls.upstreams.*.name`, `tls.upstreams.*.port`, `tls.upstreams.*.target`, `tls.whitelistDomains`
- **Configured in:** `host:container-factory`, `host:core-pi`
- **Enabled on:** container-factory-aarch64, core-pi

### `my.containers.wyoming`

- **Declared:** `nix-presets/containers/wyoming.nix:15`, `nix-presets/flake.nix#nixosModules.all`, `nix-presets/flake.nix#nixosModules.wyoming`
- **Sub-options:** `allowedClients`, `egress.allowGateway`, `egress.lanAllowlist`, `egress.restrictLan`, `enable`, `hostDataDir`, `ip`, `memoryLimit`, `piper.enable`, `piper.port`, `piper.voice`, `whisper.enable`, `whisper.language`, `whisper.model`, `whisper.port`
- **Configured in:** `host:container-factory`, `host:hass-pi`
- **Enabled on:** container-factory-aarch64, hass-pi

## `my.dataDisk`

### `my.dataDisk`

- **Declared:** `nix-config/modules/nixos/data-disk.nix:15`
- **Sub-options:** `cryptName`, `crypttabExtraOpts`, `device`, `enable`, `label`, `mountpoint`, `stage2KeyFile`
- **Configured in:** `host:nasbook`, `host:nixos-nvme`
- **Enabled on:** nasbook, nixos-nvme

## `my.deploy`

### `my.deploy.autoUpgrade`

- **Declared:** `nix-config/modules/nixos/auto-upgrade.nix:80`
- **Sub-options:** `allowReboot`, `cacheUrl`, `dates`, `enable`, `flakeRef`, `hostName`, `localAssembly`, `maxRuntime`, `ntfy.debounceSec`, `ntfy.enable`, `ntfy.tokenFile`, `ntfy.topicFile`, `ntfy.url`, `randomizedDelaySec`, `requireCache`
- **Configured in:** `host:core-pi`, `host:hass-pi`, `host:mac-mini`, `host:nasbook`, `host:orin-nano`, `nix-config/modules/nixos/pull-deploy-node.nix`
- **Enabled on:** _(nowhere)_

### `my.deploy.comin`

- **Declared:** `nix-config/modules/nixos/comin.nix:207`
- **Sub-options:** `branch`, `buildTimeout`, `deployAt`, `enable`, `exporter.enable`, `exporter.port`, `hostName`, `localAssembly`, `pollPeriod`, `requireCache`, `testingBranch`, `url`, `verifySignatures`
- **Configured in:** `host:core-pi`, `host:hass-pi`, `host:mac-mini`, `host:nasbook`, `host:nixos-nvme`, `host:orin-nano`
- **Enabled on:** core-pi, hass-pi, mac-mini, nasbook, nixos-nvme, orin-nano

## `my.desktop`

### `my.desktop.bottles`

- **Declared:** `nix-presets/nixosModules/bottles.nix:14`
- **Sub-options:** `enable`
- **Configured in:** `host:nixos-nvme`
- **Enabled on:** nixos-nvme

### `my.desktop.claude`

- **Declared:** `nix-presets/nixosModules/claude.nix:54`
- **Sub-options:** `enable`
- **Configured in:** `host:nixos-nvme`
- **Enabled on:** nixos-nvme

### `my.desktop.cosmic`

- **Declared:** `nix-config/modules/nixos/desktop.nix:44`
- **Sub-options:** `enable`
- **Configured in:** `host:nixos-nvme`
- **Enabled on:** nixos-nvme

### `my.desktop.gnome`

- **Declared:** `nix-config/modules/nixos/desktop.nix:30`
- **Sub-options:** `enable`
- **Configured in:** `host:mac-mini`, `host:nixos-nvme`
- **Enabled on:** mac-mini, nixos-nvme

### `my.desktop.nixAppCenter`

- **Declared:** `nix-config/modules/nixos/nix-app-center.nix:34`
- **Sub-options:** `applyCommand`, `configDir`, `enable`
- **Configured in:** `host:nixos-nvme`
- **Enabled on:** nixos-nvme

### `my.desktop.omarchy`

- **Declared:** `nix-config/modules/nixos/desktop.nix:32`
- **Sub-options:** `enable`, `lockBar`, `screens`
- **Configured in:** `host:nixos-nvme`
- **Enabled on:** nixos-nvme

### `my.desktop.sandboxedApps`

- **Declared:** `nix-presets/nixosModules/sandboxed-apps.nix:23`
- **Sub-options:** `apps`, `enable`, `extraApps`, `extraBindRw.lmstudio`
- **Configured in:** `host:mac-mini`, `host:nixos-nvme`, `nix-config/modules/nixos/desktop.nix`
- **Enabled on:** mac-mini, nixos-nvme

### `my.desktop.sway`

- **Declared:** `nix-config/modules/nixos/desktop.nix:45`
- **Sub-options:** `enable`
- **Configured in:** `host:nixos-nvme`
- **Enabled on:** nixos-nvme

## `my.developDir`

### `my.developDir`

- **Declared:** `nix-config/modules/nixos/options.nix:20`
- **Configured in:** _(not set anywhere)_

## `my.git`

### `my.git`

- **Declared:** `nix-config/modules/nixos/options.nix:27`
- **Sub-options:** `email`, `name`
- **Configured in:** _(not set anywhere)_

## `my.hardware`

### `my.hardware`

- **Declared:** `nix-config/modules/nixos/options.nix:63`
- **Sub-options:** `gpuRenderNode`
- **Configured in:** `host:container-factory`

### `my.hardware.rpi-direct-boot`

- **Declared:** `nix-config/modules/nixos/rpi-direct-boot.nix:13`
- **Sub-options:** `enable`
- **Configured in:** `nix-config/modules/nixos/rpi5-node.nix`
- **Enabled on:** core-pi, hass-pi

## `my.heartbeat`

### `my.heartbeat`

- **Declared:** `nix-config/modules/nixos/heartbeat.nix:35`
- **Sub-options:** `baseUrl`, `checks`, `checks.<name>.grace`, `checks.<name>.kind`, `checks.<name>.timeout`, `enable`
- **Configured in:** `host:core-pi`, `host:hass-pi`, `host:mac-mini`, `host:nasbook`, `host:orin-nano`, `nix-config/modules/nixos/heartbeat.nix`
- **Enabled on:** core-pi, hass-pi, mac-mini, nasbook, orin-nano

## `my.herdr-remote-client`

### `my.herdr-remote-client`

- **Declared:** `nix-presets/herdr-remote-client.nix:13`
- **Sub-options:** `enable`, `serverAlias`, `serverIp`, `serverUser`, `shellAlias`
- **Configured in:** `host:core-pi`, `host:hass-pi`, `host:mac-mini`, `host:nasbook`, `host:orin-nano`
- **Enabled on:** core-pi, hass-pi, mac-mini, nasbook, orin-nano

## `my.home`

### `my.home`

- **Declared:** `nix-config/modules/nixos/options.nix:14`
- **Configured in:** _(not set anywhere)_

## `my.hostSecrets`

### `my.hostSecrets`

- **Declared:** `nix-config/modules/nixos/host-secrets.nix:12`
- **Sub-options:** `dir`, `initrdSshKey`
- **Configured in:** _(not set anywhere)_

## `my.machineId`

### `my.machineId`

- **Declared:** `nix-config/modules/nixos/machine-id.nix:7`
- **Configured in:** `host:nixos-nvme`, `host:orin-nano`

## `my.monitoring`

### `my.monitoring.node`

- **Declared:** `nix-presets/nixosModules/monitoring-node.nix:94`
- **Sub-options:** `enable`
- **Configured in:** `host:mac-mini`, `host:nasbook`, `host:nixos-nvme`, `host:orin-nano`, `nix-config/modules/nixos/rpi5-node.nix`
- **Enabled on:** core-pi, hass-pi, mac-mini, nasbook, nixos-nvme, orin-nano

## `my.network`

### `my.network`

- **Declared:** `nix-config/modules/nixos/options.nix:40`
- **Sub-options:** `bridge`, `externalInterface`, `hostAddress`, `subnet`
- **Configured in:** `host:container-factory`, `host:mac-mini`, `host:nasbook`, `host:orin-nano`, `nix-config/modules/nixos/nix-gantry.nix`, `nix-config/modules/nixos/rpi5-node.nix`

## `my.pki`

### `my.pki`

- **Declared:** `nix-config/modules/nixos/pki.nix:162`
- **Sub-options:** `enable`
- **Configured in:** _(not set anywhere)_
- **Enabled on:** core-pi

## `my.security`

### `my.security`

- **Declared:** `nix-config/modules/nixos/security/smartcard.nix:44`
- **Sub-options:** `loginNeedsPasswordAndKey`, `loginPinHashFile`
- **Configured in:** `host:nixos-nvme`

### `my.security.ai-hardening`

- **Declared:** `nix-config/modules/nixos/ai-hardening.nix:21`
- **Sub-options:** `airlockIPs`, `enable`, `strictEgress`, `whitelistDomains`
- **Configured in:** `host:nixos-nvme`, `host:orin-nano`
- **Enabled on:** nixos-nvme

### `my.security.sudo`

- **Declared:** `nix-config/modules/nixos/security/sudo.nix:127`
- **Sub-options:** `unattendedDeploy`
- **Configured in:** _(not set anywhere)_

## `my.services`

### `my.services.cadre`

- **Declared:** `nix-config/modules/nixos/services/cadre.nix:21`
- **Sub-options:** `autoStart`, `backend`, `enable`, `extraArgs`, `goose.enable`, `joinTokenSecret`, `meshPort`, `models`, `package`, `web.enable`, `web.listenAddress`, `web.port`
- **Configured in:** `host:nixos-nvme`, `host:orin-nano`
- **Enabled on:** nixos-nvme, orin-nano

### `my.services.githubNotify`

- **Declared:** `nix-config/modules/nixos/services/github-notify.nix:98`
- **Sub-options:** `enable`, `githubTokenFile`, `interval`, `ntfy.tokenFile`, `ntfy.topicFile`, `ntfy.url`, `quietOwnerReasons`, `quietOwners`, `reasons`
- **Configured in:** `host:core-pi`
- **Enabled on:** _(nowhere)_

### `my.services.meshLlmGpuRunner`

- **Declared:** `nix-config/modules/nixos/services/mesh-llm-gpu-runner.nix:23`
- **Sub-options:** `enable`
- **Configured in:** `host:orin-nano`
- **Enabled on:** orin-nano

### `my.services.netbird`

- **Declared:** `nix-config/modules/nixos/networking.nix:45`
- **Sub-options:** `allowServerSsh`
- **Configured in:** _(not set anywhere)_

### `my.services.netbird.vnc`

- **Declared:** `nix-config/modules/nixos/networking.nix:48`
- **Sub-options:** `enable`, `requireApproval`, `sessionPackages`
- **Configured in:** `host:mac-mini`
- **Enabled on:** mac-mini

### `my.services.photo-frame`

- **Declared:** `nix-presets/nixosModules/photo-frame/default.nix:20`
- **Sub-options:** `backup`, `enable`, `openFirewallOn`, `photoDir`, `port`, `supplementaryGroups`
- **Configured in:** _(not set anywhere)_
- **Enabled on:** _(nowhere)_

### `my.services.printing`

- **Declared:** `nix-config/modules/nixos/printing.nix:15`
- **Sub-options:** `enable`
- **Configured in:** `host:nixos-nvme`
- **Enabled on:** nixos-nvme

### `my.services.rpi-eeprom`

- **Declared:** `nix-config/modules/nixos/services/rpi-eeprom.nix:14`
- **Sub-options:** `autoApply`, `enable`, `schedule`
- **Configured in:** `nix-config/modules/nixos/rpi5-node.nix`
- **Enabled on:** core-pi, hass-pi

### `my.services.snapper`

- **Declared:** `nix-config/modules/nixos/snapper.nix:13`
- **Sub-options:** `enable`
- **Configured in:** `host:nixos-nvme`
- **Enabled on:** nixos-nvme

### `my.services.tang`

- **Declared:** `nix-config/modules/nixos/services/tang.nix:12`
- **Sub-options:** `enable`
- **Configured in:** `host:core-pi`, `host:hass-pi`, `host:mac-mini`, `host:nasbook`, `host:nixos-nvme`, `host:orin-nano`, `nix-config/modules/nixos/rpi5-node.nix`
- **Enabled on:** core-pi, hass-pi, mac-mini, nasbook, nixos-nvme, orin-nano

### `my.services.threeDPrinting`

- **Declared:** `nix-config/modules/nixos/threed-printing.nix:17`
- **Sub-options:** `enable`
- **Configured in:** `host:nixos-nvme`
- **Enabled on:** nixos-nvme

### `my.services.timesync`

- **Declared:** `nix-config/modules/nixos/services/timesync.nix:37`
- **Sub-options:** `enable`, `persistentClock.enable`, `persistentClock.path`
- **Configured in:** _(not set anywhere)_
- **Enabled on:** core-pi, hass-pi, mac-mini, nasbook, nixos-nvme, orin-nano

## `my.username`

### `my.username`

- **Declared:** `nix-config/modules/nixos/options.nix:8`
- **Configured in:** _(not set anywhere)_

## `my.virtualisation`

### `my.virtualisation`

- **Declared:** `nix-config/modules/nixos/virtualisation.nix:28`
- **Sub-options:** `enable`, `libvirtd.enable`, `podman.enable`
- **Configured in:** `host:mac-mini`, `host:nasbook`, `host:nixos-nvme`, `nix-config/modules/nixos/rpi5-node.nix`
- **Enabled on:** core-pi, hass-pi, mac-mini, nasbook, nixos-nvme

## `my.zeroTrust`

### `my.zeroTrust`

- **Declared:** `nix-config/modules/nixos/zero-trust.nix:201`
- **Sub-options:** `bridge`, `extraFlows`, `extraFlows.*.comment`, `extraFlows.*.dport`, `extraFlows.*.dst`, `extraFlows.*.proto`, `extraFlows.*.src`
- **Configured in:** `host:core-pi`, `host:hass-pi`, `host:nasbook`

