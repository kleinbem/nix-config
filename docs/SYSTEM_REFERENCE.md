# 🏗️ System Reference (Auto-generated)

*Pin: nixpkgs `c5553051` · home-manager `8eb1f6c4` · sops-nix `c60841d5`*

> [!IMPORTANT]
> This file contains the "ground truth" for the current NixOS infrastructure.
> AI assistants MUST read this file at the start of any configuration task.

## 📦 Core Revisions

- **nixpkgs**: [`c5553051`](https://github.com/NixOS/nixpkgs/commit/c5553051)
- **home-manager**: `8eb1f6c4`
- **sops-nix**: `c60841d5`
- **devenv**: `8df36949`
- **nix-packages**: `ea75c668`
- **nix-hardware**: `c82949de`
- **nix-presets**: `a2e26a5a`
- **nix-devshells**: `fd4d9644`
- **nix-gantry**: `74bf5c22`

## 🖥️ Managed Hosts

- **ap-attic** (`10.0.0.7`, openwrt) — physical, ap, mesh-node
- **ap-upstairs** (`10.0.0.2`, openwrt) — physical, ap
- **core-gateway** (`10.0.0.1`, openwrt) — physical, gateway, core
- **core-pi** (`10.0.0.22`, aarch64-linux, ssh) — raspberry-pi, central
- **hass-pi** (`10.0.0.21`, aarch64-linux, ssh) — raspberry-pi, home-assistant
- **mac-mini** (`10.0.0.16`, x86_64-linux, ssh) — desktop, legacy-hardware
- **nasbook** (`10.0.0.30`, x86_64-linux, ssh) — nas, storage, hub
- **nixos-nvme** (`10.85.46.1`, x86_64-linux, local) — workstation, desktop
- **orin-nano** (`10.0.0.15`, aarch64-linux, ssh) — edge, ai, jetson
- **phone** (`no-ip`, aarch64-linux, local) — mobile, android
- **tablet** (`no-ip`, aarch64-linux, local) — mobile, android

## 📡 Network Services (by host)

### core-pi

- 📦 **Attic UI** (`attic`) `10.85.48.120:8080` → `cache.kleinbem.dev` — Nix binary cache server & explorer. _[src: nix-presets/containers/attic.nix:14]_
- 🪪 **Authentik** (`authentik`) `10.85.48.142:9000` → `auth.kleinbem.dev` — Shared identity provider (SSO, social login, persona OIDC). _[src: nix-presets/containers/authentik.nix:28]_
- 🔄 **Caddy Proxy** (`caddy`) `10.85.48.107` — Reverse Proxy & SSL Termination. _[src: nix-presets/containers/caddy/default.nix:20]_
- 📦 **cloudflared** (`cloudflared`) `10.85.48.144` _[src: nix-presets/containers/cloudflared.nix:15]_
- 🛡️ **CrowdSec LAPI** (`crowdsec`) `10.85.48.119:8080` — Intrusion detection & IP reputation engine. _[src: nix-presets/containers/crowdsec.nix:13]_
- 🖨️ **CUPS Printing** (`cups`) `10.85.48.123:631` — Print server management (Containerized). _[src: nix-presets/containers/cups.nix:12]_
- 🏠 **Dashboard** (`dashboard`) `10.85.48.103:8082` → `home.kleinbem.dev` — Homelab Landing Page (Foyer). _[src: nix-presets/containers/dashboard/options.nix:6]_
- 🔐 **Ente Auth API** (`ente`) `10.85.48.133:8080` → `2fa-api.kleinbem.dev` — E2E Encrypted 2FA Backend API. _[src: nix-presets/containers/ente.nix:33]_
- 🟢 **Status** (`gatus`) `10.85.48.140:8080` → `status.kleinbem.dev` — Fleet uptime / status page. _[src: nix-presets/containers/gatus.nix:74]_
- 📣 **ntfy Push** (`ntfy`) `10.85.48.131:2586` → `ntfy.kleinbem.dev` — Pub/sub notifications — fleet deploy signal from CI. _[src: nix-presets/containers/ntfy.nix:13]_
- 🔐 **Vaultwarden** (`vaultwarden`) `10.85.48.135:8222` → `vault.kleinbem.dev` — Self-hosted password manager (people + personas). _[src: nix-presets/containers/vaultwarden.nix:23]_

### hass-pi

- 🏠 **Home Assistant** (`home-assistant`) `10.85.49.10:8123` → `hass.kleinbem.dev` — Smart Home Automation. _[src: nix-presets/containers/home-assistant.nix:14]_
- 🎵 **Music Assistant** (`music-assistant`) `10.85.49.11` — Music library and multiroom players. _[src: nix-presets/containers/music-assistant.nix:14]_
- 🐾 **OpenClaw** (`openclaw`) `10.85.49.112` — Dedicated agent framework. _[src: nix-presets/containers/openclaw.nix:14]_
- 📦 **photo-frame** (`photo-frame`) `10.85.49.14` _[src: nix-presets/containers/photo-frame.nix:16]_
- 📦 **wyoming** (`wyoming`) `10.85.49.12` _[src: nix-presets/containers/wyoming.nix:14]_

### mac-mini

- 🪽 **Hermes Agent** (`hermes`) `10.85.50.7` — Nous Research self-improving agent (Discord gateway, local LLM backend). [AIRLOCK: Restricted Egress] _[src: nix-presets/containers/hermes.nix:14]_
- 🧠 **Hindsight** (`hindsight`) `10.85.50.10:8888` — Shared agent memory (retain/recall over MCP). _[src: nix-presets/containers/hindsight.nix:26]_
- 📊 **Monitoring** (`monitoring`) `10.85.50.2:3000` → `grafana.kleinbem.dev` — VictoriaMetrics + Grafana Stack. _[src: nix-presets/containers/monitoring.nix:16]_
- 🤖 **Open WebUI** (`open-webui`) `10.85.50.3:8080` → `chat.kleinbem.dev` — AI Chat interface via Ollama. _[src: nix-presets/containers/open-webui.nix:20]_
- 📦 **persona-runtime** (`persona-runtime`) _[src: nix-presets/containers/persona-runtime.nix:155]_

### nasbook

- 🐇 **CodeRabbit Steward** (`coderabbit-steward`) `10.85.47.138:8484` → `steward.kleinbem.dev` — CodeRabbit OSS budget tracker, scheduler, coverage map, and findings steward. _[src: nix-presets/containers/coderabbit-steward.nix:30]_
- 🌳 **Forgejo** (`forgejo`) `10.85.47.136:3000` → `git.kleinbem.dev` — Self-hosted Git forge with mirrors of the GitHub repos. _[src: nix-presets/containers/forgejo.nix:29]_
- 📜 **Loki Logging** (`loki`) `10.85.47.116:3100` — Centralized Log Aggregator. _[src: nix-presets/containers/loki.nix:13]_
- 📰 **Miniflux** (`miniflux`) `10.85.47.135:8080` → `news.kleinbem.dev` — Minimalist and opinionated feed reader. _[src: nix-presets/containers/miniflux.nix:27]_
- 📄 **Paperless-ngx** (`paperless`) `10.85.47.131:28981` → `paperless.kleinbem.dev` — Document management system with OCR. _[src: nix-presets/containers/paperless.nix:14]_
- 📥 **qBittorrent** (`qbittorrent`) `10.85.47.134:8080` → `torrents.kleinbem.dev` — Headless torrent downloader with WebUI. _[src: nix-presets/containers/qbittorrent.nix:16]_
- 🗄️ **Qdrant DB** (`qdrant`) `10.85.47.105:6333` — Vector database for AI context. _[src: nix-presets/containers/qdrant.nix:14]_
- ✉️ **Roundcube** (`roundcube`) `10.85.47.139:80` → `webmail.kleinbem.dev` — Webmail for the Stalwart mailboxes. _[src: nix-presets/containers/roundcube.nix:16]_
- 📬 **Stalwart Mail** (`stalwart`) `10.85.47.137:8080` → `stalwart.kleinbem.dev` — Persona-fleet mail server (SMTP/IMAP/JMAP). _[src: nix-presets/containers/stalwart.nix:42]_
- 🔄 **Syncthing (Nasbook)** (`syncthing`) `10.85.47.127:8384` → `syncthing.kleinbem.dev` — File synchronization for the Fleet (Nasbook). _[src: nix-presets/containers/syncthing.nix:12]_

### nixos-nvme

- 💾 **Restic Backup** (`backup`) `10.85.47.128` — Daily system backup container. _[src: nix-presets/containers/backup.nix:12]_
- 🐝 **Buzz** (`buzz`) `10.85.46.131:3000` → `buzz.kleinbem.dev` — Block/Nostr team chat + git + AI-agent workspace, self-hosted from source (no Docker). [AIRLOCK: Restricted Egress] _[src: nix-presets/containers/buzz.nix:41]_
- 🛡️ **Caido Security** (`caido`) `10.85.46.133:8080` → `caido.kleinbem.dev` — Headless web security proxy & auditing daemon. _[src: nix-presets/containers/caido.nix:16]_
- 💻 **Code Server** (`code-server`) `10.85.46.22:4444` → `code.kleinbem.dev` — VS Code IDE in a hardened core container. _[src: nix-presets/containers/code-server.nix:14]_
- 🗄️ **Dev Database** (`dev-db`) `10.85.46.132:5432` — Shared PostgreSQL 17 & Redis instance for devshells. _[src: nix-presets/containers/dev-db.nix:16]_
- 📊 **Netdata** (`netdata`) `10.85.46.122:19999` — Real-time per-second telemetry. _[src: nix-presets/containers/netdata.nix:13]_
- 🔄 **Syncthing (Nasbook)** (`syncthing`) `10.85.47.127:8384` → `syncthing.kleinbem.dev` — File synchronization for the Fleet (Nasbook). _[src: nix-presets/containers/syncthing.nix:12]_

### orin-nano

- 📹 **Frigate NVR** (`frigate`) `10.85.46.39:80` → `frigate.kleinbem.dev` — NVR with AI object detection (NVIDIA TensorRT). _[src: nix-presets/containers/frigate.nix:32]_
- 🔄 **Syncthing (Nasbook)** (`syncthing`) `10.85.47.127:8384` → `syncthing.kleinbem.dev` — File synchronization for the Fleet (Nasbook). _[src: nix-presets/containers/syncthing.nix:12]_

### Declared but not currently enabled on any host

- `agent-team` — AI Agent Team _[src: nix-presets/containers/agent-team.nix:184]_
- `agent-zero` — Agent Zero _[src: nix-presets/containers/agent-zero.nix:84]_
- `alertmanager` — Alertmanager
- `anythingllm` — AnythingLLM _[src: nix-presets/containers/anythingllm.nix:12]_
- `cadre` — Cadre
- `comfyui` — ComfyUI _[src: nix-presets/containers/comfyui.nix:13]_
- `common` _[src: nix-presets/containers/common.nix:1]_
- `ente-web` — Ente Auth Web
- `garage` — Garage S3
- `garage-webadmin` — Garage Web Admin
- `github-runner` — GitHub Runner _[src: nix-presets/containers/github-runner.nix:82]_
- `langflow` — Langflow _[src: nix-presets/containers/langflow.nix:13]_
- `langfuse` — Langfuse _[src: nix-presets/containers/langfuse.nix:17]_
- `langgraph` — LangGraph
- `litellm` — LiteLLM Gateway _[src: nix-presets/containers/litellm.nix:13]_
- `llama-cpp` _[src: nix-presets/containers/llama-cpp.nix:41]_
- `n8n` — n8n Automation _[src: nix-presets/containers/n8n.nix:15]_
- `nextcloud` _[src: nix-presets/containers/nextcloud.nix:14]_
- `nix-detour` — Nix Detour
- `node-red` — Node-RED _[src: nix-presets/containers/node-red.nix:19]_
- `ollama` — Ollama _[src: nix-presets/containers/ollama.nix:13]_
- `ollama-orin` — Ollama Orin Nano
- `playground` — Playground _[src: nix-presets/containers/playground.nix:14]_
- `revue` — Revue AI Reviewer _[src: nix-presets/containers/revue.nix:39]_
- `standalone` _[src: nix-presets/containers/common.nix:3]_
- `syncthing-orin` — Syncthing (Orin)

## 🤖 AI Capabilities (MCP Tools)
