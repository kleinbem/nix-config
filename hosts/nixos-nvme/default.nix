{
  pkgs,
  lib,
  config,
  inputs,
  myInventory,
  self,
  options,
  ...
}:

{
  imports = [
    inputs.nix-hardware.nixosModules.nixos-nvme
    "${self}/modules/nixos/workstation.nix"
    "${self}/modules/nixos/hosts.nix"
    "${self}/modules/nixos/default.nix"
    "${self}/users/martin/nixos.nix"
    "${self}/users/dhirujaan/nixos.nix"

    # Whole preset catalogue (Switchboard: everything defaults off; the
    # my.* enables below and in containers.nix/ai.nix pick what runs).
    # Edge hosts keep selective imports — they eval their own config nightly.
    inputs.nix-presets.nixosModules.all

    "${self}/modules/nixos/persistence.nix"
    ./secrets.nix
    "${self}/modules/nixos/apps.nix"
    self.nixosModules.nix-app-center-kept
    ./disko.nix
    "${self}/modules/nixos/data-disk.nix"
    inputs.disko.nixosModules.disko
    ./ai.nix
    "${self}/modules/nixos/containers/langgraph.nix"
    inputs.nix-gantry.nixosModules.updater

    ./hardware-boot.nix
    ./network.nix
    ./containers.nix
    ./garage.nix
    ./monitors.nix
    ./herdr.nix
    inputs.revue.nixosModules.default
  ];

  # Lets other fleet devices (orin-nano, phone) SSH in, e.g. to attach a remote
  # herdr client. Same keys as the initrd unlock sshd (hardware-boot.nix).
  users.users.martin.openssh.authorizedKeys.keys =
    with (import "${self}/modules/nixos/keys.nix").ssh; [
      yubikey
      fido2
      fido2-backup
      tablet-termux
      phone-termux
    ];

  # nixpkgs PR work happens on this host: substitute what nixpkgs-review-gha
  # already built for the open PRs instead of rebuilding it locally.
  nix.settings = {
    substituters = [ "https://kleinbem-nixpkgs-review.cachix.org" ];
    trusted-public-keys = [
      (import "${self}/modules/nixos/keys.nix").cachix.kleinbem-nixpkgs-review
    ];
  };

  environment = {
    etc = { };
    variables = { };
    systemPackages = with pkgs; [
      sops
      age
      age-plugin-yubikey
      age-plugin-tpm
      libfido2
      pam_u2f
      sbctl
      niv
      cups # Client tools (lpstat, etc.)
      yubikey-personalization
      openssl
      parted
      dosfstools
      tio # serial terminal (USB-TTL, embedded devices)
      efibootmgr # EFI NVRAM entry management (recovery + boot guard)
      bind.dnsutils # provides nslookup, dig
      google-antigravity # Google Antigravity 2.0 (orchestration hub) -> binary: antigravity
      google-antigravity-ide-no-fhs # Google Antigravity IDE -> binary: antigravity-ide
      google-antigravity-cli # Google Antigravity CLI -> binary: antigravity-cli, agy
      google-chrome # Google Chrome browser (provides system-wide chrome binary)
      # buzz-cli, buzz-dev-mcp, the Nostr git helpers, buzz-app and berd come from
      # martin's services.cadre (tools.enable, desktop.enable).
      buzz-acp # Agent Control Protocol (ACP) bridge for autonomous agents
      buzz-agent # Minimal, unbreakable ACP-compliant autonomous AI agent for Buzz workspace
      google-colab-cli # Colab CLI for G4 GPU test runs (NixOS/nixpkgs#592096 via nix-packages' nixpkgs-prs pin)

      # RDP clients for mac-mini (`ssh -L 3389:localhost:3389 mac-mini`).
      # GNOME Connections hides errors; freerdp prints them, remmina is the GUI.
      freerdp
      remmina

      file-roller # Archive manager backend for thunar-archive-plugin

      inputs.strata.packages.${pkgs.stdenv.hostPlatform.system}.default
    ];
  };

  security.pki.certificateFiles = [
    ../../pki/caddy-root.crt
  ];

  # Firefox keeps its own certificate store, so the fleet CA goes in by policy.
  programs = {
    firefox = {
      enable = true;
      policies.Certificates.Install = [ "${../../pki/caddy-root.crt}" ];
    };

    thunar = {
      enable = true;
      plugins = with pkgs; [
        thunar-archive-plugin
        thunar-volman
        thunar-media-tags-plugin
        thunar-vcs-plugin
      ];
    };
  };

  my = {
    security.ai-hardening.enable = true;
    # Touch-only GDM logins left the login keyring locked (smartcard.nix).
    security.loginNeedsPasswordAndKey = true;
    monitoring.node.enable = true;
    services = {
      snapper.enable = true;
      tang.enable = true;
      threeDPrinting.enable = true; # Bambu Lab A1 mini: slicers + LAN discovery
    };
    # Fleet backups (modules/nixos/backup.nix); tang, buzz, caido and dev-db
    # register their own items. /home and per-app state still go through the
    # legacy backup container (containers.nix).
    backup.enable = true;
    dataDisk = {
      enable = true;
      device = "/dev/disk/by-id/ata-WD_Red_SA500_2.5_2TB_2548TKD00121";
    };
    deploy.comin = {
      enable = true;
      # CI builds this host's packages (build-nvme.yaml), the host only
      # assembles the system.
      requireCache = true;
      localAssembly = true;
      # A desktop: switch only overnight, not under its user.
      deployAt = "*-*-* 04..05:00/15";
    };
    # Claude Code's permission and auto-mode policy, as read-only managed
    # settings (modules/nixos/claude-code.nix).
    claudeCode.enable = true;
    desktop = {
      gnome.enable = true;
      omarchy = {
        enable = true;
        screens = [ "HDMI-A-1" ];
      };
      cosmic.enable = true;
      sway.enable = true;
      nixAppCenter.enable = true;
      claude.enable = true;
      # Windows apps via Bottles (ntsync, 32-bit graphics; no gaming tweaks)
      bottles.enable = true;
      # Desktop apps in nixpak (bubblewrap) sandboxes
      sandboxedApps = {
        enable = true;
        extraBindRw.lmstudio = [ "/var/lib/images/lmstudio" ];
      };
    };
    audio.jabra.preferred = true;
    virtualisation = {
      enable = true;
      libvirtd.enable = true; # workstation needs virt-manager + KVM
    };
    android.enable = true;
  };

  services = {
    # detour.kleinbem.dev: edits the holds and PRs in the primary checkouts.
    # All interfaces; network.nix opens the port on the mesh and LAN only.
    nix-detour-web = {
      enable = true;
      user = "martin";
      listenAddress = "0.0.0.0";
      inherit (myInventory.network.nodes.nix-detour) port;
      allowedHosts = [ myInventory.network.nodes.nix-detour.domain ];
      holdsFile = "/home/martin/Develop/github.com/kleinbem/nix-detour-fleet/held-packages.json";
      prsFile = "/home/martin/Develop/github.com/kleinbem/nix-packages/nixpkgs-prs.json";
    };
    # SystemMaxUse restates core.nix's 4G (mkForce resolves the attrset merge
    # in the settings branch); the other keys are host-only. See core.nix for
    # why both branches exist.
    journald =
      if options.services.journald ? settings then
        {
          settings.Journal = {
            SystemMaxUse = lib.mkForce "4G";
            SystemMaxFileSize = "128M";
            MaxRetentionSec = "1month";
          };
        }
      else
        {
          extraConfig = ''
            SystemMaxUse=4G
            SystemMaxFileSize=128M
            MaxRetentionSec=1month
          '';
        };
    pcscd.enable = true;
    fprintd.enable = true;
    tumbler.enable = true; # Thumbnailer service for Thunar
    revue = {
      enable = true;
      user = "martin";
      listen = "0.0.0.0:8383";
      workspaceRoot = "/home/martin/Develop/github.com/kleinbem";
      # Pinned: unset follows the subscription's default model.
      claudeModel = "claude-opus-5-5";
      # Explicit: revue would otherwise take the first skills directory it finds in $HOME.
      skillsDir = "/home/martin/.agents/skills";
      # .semgrep/ rules in the trusted checkouts only run with semgrep on PATH.
      extraPackages = [ pkgs.semgrep ];
      settings = {
        # Only what runs on this host: the default cascade also tries
        # mesh-llm and Ollama on localhost in both passes of every review.
        providers.cascade = [
          "antigravity"
          "claude"
        ];
        review = {
          # A review section without `ignore` reviews lockfiles too.
          ignore = [
            "**/flake.lock"
            "**/Cargo.lock"
            "**/package-lock.json"
          ];
          rules = [
            {
              path = "**";
              instructions = "Every workaround or fix for someone else's bug needs an upstream issue link. Flag workarounds without one.";
            }
            {
              path = "**/*.nix";
              instructions = "Sops secrets are gated by their feature's enable option. Host /var is tmpfs: new state needs a persistence entry. No plaintext secrets.";
            }
            {
              path = "**/*.sh";
              instructions = "Scripts run under `set -euo pipefail`: flag unbound variables and unquoted expansions.";
            }
          ];
          # ~/.agents/skills is mostly contribution workflows; name the review guides.
          max_skills_chars = 24000;
          skills = [
            {
              name = "kleinbem-fleet";
              paths = [
                "**/*.nix"
                "**/justfile"
                "**/*.just"
              ];
            }
            {
              name = "rust-review";
              paths = [ "**/*.rs" ];
            }
            {
              name = "python-best-practices";
              paths = [ "**/*.py" ];
            }
            {
              name = "home-assistant-best-practices";
              paths = [
                "**/*hass*"
                "**/*home-assistant*"
              ];
            }
          ];
        };
      };
    };
  };

  # ── Memory-creep logger & host cache dirs ─────────────────────────
  # Past freezes were slow anonymous-memory creep, and journald dies once the
  # host thrashes, hiding the culprit. Log the top swap/RSS users every 10 min
  # (tag `mem-creep`). Retire once the leak is found.
  systemd = {
    services = {
      mem-creep-logger = {
        description = "Log top memory/swap consumers for leak diagnosis";
        serviceConfig = {
          Type = "oneshot";
          Nice = 19;
          IOSchedulingClass = "idle";
          SyslogIdentifier = "mem-creep";
        };
        path = [
          pkgs.gawk
          pkgs.gnugrep
          pkgs.coreutils
        ];
        script = ''
          grep -E 'MemTotal|MemAvailable|SwapTotal|SwapFree' /proc/meminfo \
            | tr '\n' ' '
          echo
          # Per-process VmSwap + VmRSS from /proc/<pid>/status, top 15 by swap.
          gawk '
            FNR == 1 { name = ""; rss = 0; swap = 0 }
            /^Name:/   { name = $2 }
            /^VmRSS:/  { rss  = $2 }
            /^VmSwap:/ { swap = $2 }
            ENDFILE {
              if (swap > 0) {
                pid = FILENAME; gsub(/[^0-9]/, "", pid)
                printf "%9d KiB swap  %9d KiB rss  %-20s (pid %s)\n", swap, rss, name, pid
              }
            }
          ' /proc/[0-9]*/status 2>/dev/null | sort -rn | head -15
        '';
      };

      # /mnt/data uses nofail, so bind cache dir creation to mnt-data.mount
      # rather than tmpfiles (which could write onto the tmpfs / before mount).
      mnt-data-cache-init = {
        description = "Create /mnt/data/cache directories after /mnt/data mounts";
        wantedBy = [ "mnt-data.mount" ];
        after = [ "mnt-data.mount" ];
        bindsTo = [ "mnt-data.mount" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        path = [
          pkgs.coreutils
          pkgs.util-linux
        ];
        script = ''
          mountpoint -q /mnt/data
          install -d -m 0755 -o ${config.my.username} -g users \
            /mnt/data/cache /mnt/data/cache/huggingface
        '';
      };
    };
    timers.mem-creep-logger = {
      description = "Sample top memory/swap consumers every 10 minutes";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "5min";
        OnUnitActiveSec = "10min";
        AccuracySec = "1min";
      };
    };
  };

  # Over core.nix's 50%: the workstation parks many idle Chrome tabs and AI
  # workloads in zram, and zstd's ~2-3x ratio makes 100% cheap in real RAM.
  zramSwap.memoryPercent = lib.mkForce 100;

  home-manager.users.${config.my.username} = {
    imports = [
      "${self}/users/martin/home.nix"
      # Physical-hardware quirk specific to this desktop's YubiKey — see the
      # file for why it lives here rather than in the shared home.nix.
      ./ssh-fido-recovery.nix
      # Pulls Caddy's internal root CA over SSH from core-pi (the only host
      # that runs it) — host-specific because it hardcodes that relationship.
      ./caddy-ca-refresh.nix
      # Keeps the Obsidian vault self-maintaining (organize/distill-flag/
      # link-docs) instead of relying on manual `just os notes::*` runs.
      ./notes-maintenance.nix
      # Nightly agy worker that triages coderabbit-steward findings and opens
      # at most one tested Draft PR per night.
      ./steward-findings.nix
      # Weekly read-only agy housekeeping full pass over active app repos.
      ./fleet-housekeeping.nix
      # Scheduled agy worker for qualifying collaborator GitHub issues (pairs with fleet-housekeeping).
      ./unattended-work.nix
      # Monthly agent refresh of the kleinbem/skills contribution skills.
      ./skills-refresh.nix
      # Re-runs infra-failed PR jobs and answers open review threads nightly.
      ./pr-shepherd.nix
      # Offloads HF_HOME to /mnt/data and reaps stale Cargo target caches weekly.
      ./disk-hygiene.nix
      # Nightly nix flake check (VM tests) of repos GitHub CI cannot run them for.
      ./nightly-vm-checks.nix
    ];
  };
  home-manager.users.dhirujaan = import "${self}/users/dhirujaan/home.nix";

  # NOTE: the efi-boot-guard service lives in ./hardware-boot.nix (it also
  # enforces BootOrder). Don't redefine it here — systemd.services.<n>.script
  # is types.lines, so a second definition silently concatenates rather than
  # erroring, duplicating the restore/NVRAM logic.

  # Dual monitor setup and fingerprint lock auth for Omarchy Hyprland:
  # Primary 34" Ultrawide (HDMI-A-1) + Secondary 32" QHD (DP-2) at native 75Hz.
  # Use auto-right for DP-2 so fractional scaling on HDMI-A-1 never leaves a dead gap.
  omarchy = {
    fingerprint.enable = true;
    monitors = [
      "HDMI-A-1, 3440x1440@75.05, 0x0, 1.25"
      "DP-2, 2560x1440@74.93, auto-right, 1"
    ];
  };

  # Short boot menu label (systemd-boot truncates long generation names).
  system.nixos.label = lib.trivial.release;
  system.stateVersion = "25.11";

}
