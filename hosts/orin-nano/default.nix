# orin-nano — NVIDIA Jetson Orin Nano (aarch64)
{
  config,
  lib,
  pkgs,
  inputs,
  self,
  ...
}:
let
  keys = import "${self}/modules/nixos/keys.nix";
in
{
  imports = [
    # Tier bundle + foundation
    "${self}/modules/nixos/base.nix"
    "${self}/modules/nixos/headless.nix"
    "${self}/modules/nixos/hosts.nix"

    # Edge-device modules orin needs (curated — default.nix's workstation
    # bundle would also pull in snapper/printing/security/android which
    # don't apply to this host).
    "${self}/modules/nixos/kernel.nix" # BBR, memory tuning
    "${self}/modules/nixos/security/hardening.nix" # fleet hardening baseline (nix-mineral is x86-only)
    "${self}/modules/nixos/audit.nix" # security audit rules
    "${self}/modules/nixos/users.nix" # sops-backed root password, mutableUsers=false
    "${self}/modules/nixos/ai-hardening.nix" # AI workload sandboxing
    "${self}/modules/nixos/ananicy.nix" # process scheduler
    "${self}/modules/nixos/scripts.nix" # verify-system helpers
    "${self}/modules/nixos/clevis-initrd.nix" # Tang/clevis LUKS unlock
    "${self}/modules/nixos/initrd-fan.nix" # spin fan during initrd (pre-OS thermal safety)

    "${self}/users/martin/nixos.nix"
    inputs.nix-gantry.nixosModules.updater
    # Hardware support from our local hardware flake
    inputs.nix-hardware.nixosModules.orin-nano
    # Presets
    inputs.nix-presets.nixosModules.ollama
    inputs.nix-presets.nixosModules.llama-cpp
    inputs.nix-presets.nixosModules.frigate
    inputs.nix-presets.nixosModules.syncthing
    inputs.nix-presets.nixosModules.monitoring-node
    inputs.nix-presets.nixosModules.attic-push
    inputs.nix-presets.nixosModules.herdr-remote-client
    # Disko configuration
    inputs.disko.nixosModules.disko
    ./disko.nix
    ./secrets.nix
    "${self}/modules/nixos/persistence.nix"

    # Host-specific split modules
    ./hardware.nix
    ./network.nix
    ./services.nix
  ];

  networking.hostName = "orin-nano";

  my = {
    # External dead-man's switch (modules/nixos/heartbeat.nix): <host>-alive
    # every 5 min + a ping per backup job; missing pings alert from
    # healthchecks.io, outside the fleet. Always-on hosts only.
    heartbeat.enable = true;
    # comin pull-deploy, like the other edge hosts: CI caches the packages
    # (JetPack kernel included), the host never compiles them.
    deploy = {
      autoUpgrade.enable = false;
      comin = {
        enable = true;
        requireCache = true;
        # CI caches only the packages; the host assembles the system.
        localAssembly = true;
      };
    };

    attic-push = {
      enable = true;
      tokenFile = config.sops.secrets.attic_push_token.path;
    };

    herdr-remote-client = {
      enable = true;
      serverIp = "10.0.0.5"; # nixos-nvme physical LAN IP (inventory.nix)
    };

    # Backups — nix-presets' backup-engine, fleet wiring in
    # modules/nixos/backup.nix. tang registers its own secure item.
    # Secrets: backup_r2_rclone_config (nix/per-host/orin-nano.yaml),
    # rclone_config/restic_password/ntfy_alert_topic (nix/shared.yaml).
    backup = {
      enable = true;
      items.frigate = {
        tier = "bulk";
        # Config and SQLite DB only; /mnt/data/frigate video clips are excluded.
        paths = [ "/nix/persist/var/lib/frigate" ];
        stopUnits = [ "container@frigate.service" ];
      };
    };
  };

  nixpkgs = {
    hostPlatform = "aarch64-linux";
    config = {
      allowUnfree = true;
      allowUnfreePredicate = _: true;
      allowUnsupportedSystem = true;
    };
    overlays = [
      (
        final: prev:
        let
          jpPkgs = inputs.jetpack-nixos.legacyPackages.${prev.system};
          # Dynamically extract all Jetpack versions (nvidia-jetpack5, 6, 7, etc.)
          # so that when the default majorVersion bumps, it auto-switches safely.
          # We extract names from the overlay directly to avoid infinite recursion
          # caused by traversing the full Nixpkgs package set.
          jpOverlayAttrNames = builtins.attrNames (inputs.jetpack-nixos.overlays.default final prev);
          jetpackNames = lib.filter (lib.hasPrefix "nvidia-jetpack") jpOverlayAttrNames;
          jetpackOverrides = lib.genAttrs jetpackNames (name: jpPkgs.${name});
          # kernel.dev now ships System.map, so the L4T out-of-tree modules
          # run depmod and their modules.dep collides with the kernel's in
          # aggregateModules. The aggregator runs depmod anyway, so skip it
          # (as nixpkgs' amneziawg does). No-op once jetpack-nixos sets DEPMOD.
          withoutOotDepmod =
            jp:
            if !(jp ? kernelPackagesOverlay) then
              jp
            else
              jp
              // {
                kernelPackagesOverlay = lib.composeExtensions jp.kernelPackagesOverlay (
                  _: kprev:
                  lib.optionalAttrs (kprev ? nvidia-oot-modules) {
                    nvidia-oot-modules =
                      if lib.any (lib.hasPrefix "DEPMOD=") (kprev.nvidia-oot-modules.makeFlags or [ ]) then
                        kprev.nvidia-oot-modules
                      else
                        kprev.nvidia-oot-modules.overrideAttrs (old: {
                          makeFlags = (old.makeFlags or [ ]) ++ [ "DEPMOD=true" ];
                        });
                  }
                );
              };
          # buildLinux always applies randstruct-provide-seed-5.19.patch now
          # (nixpkgs #575125), which edits scripts/gen-randstruct-seed.sh, a
          # file the L4T 5.15 kernel lacks. Also, nixpkgs removed
          # kernelPatches.tools_128bit_types (tracking: kleinbem/nix-hardware#122),
          # and L4T 6.8's tools/include/uapi/linux/types.h lacks __u128/__s128,
          # which glibc 2.44's arm64 sigcontext.h/ptrace.h UAPI headers use
          # when building tools/bpf/resolve_btfids.
          withRandstructSeedScript =
            jp:
            if !(jp ? overrideScope && jp ? kernel) then
              jp
            else
              jp.overrideScope (
                _: sprev: {
                  kernel = sprev.kernel.override (o: {
                    buildLinux =
                      args:
                      o.buildLinux (
                        args
                        // {
                          src = final.applyPatches {
                            name = "linux-${args.version}-source";
                            inherit (args) src;
                            postPatch = ''
                              if [ ! -e tools/include/uapi/asm-generic/int-ll64.h ] || ! grep -q '__u128' tools/include/uapi/asm-generic/int-ll64.h; then
                                for f in tools/include/uapi/linux/types.h tools/include/linux/types.h; do
                                  if [ -e "$f" ] && ! grep -q '__u128' "$f"; then
                                    awk '/#endif/{last=NR} {lines[NR]=$0} END{for(i=1;i<=NR;i++){if(i==last){print "#if !defined(__ASSEMBLY__) && defined(__SIZEOF_INT128__) && !defined(__TOOLS_HAVE_U128)"; print "#define __TOOLS_HAVE_U128 1"; print "typedef __signed__ __int128 __s128 __attribute__((aligned(16)));"; print "typedef unsigned __int128 __u128 __attribute__((aligned(16)));"; print "#endif"} print lines[i]}}' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
                                  fi
                                done
                              fi
                            ''
                            + lib.optionalString (lib.versionOlder args.version "5.19") ''
                              if [ ! -e scripts/gen-randstruct-seed.sh ]; then
                                cat > scripts/gen-randstruct-seed.sh <<'EOF'
                              #!/bin/sh
                              # SPDX-License-Identifier: GPL-2.0

                              SEED=$(od -A n -t x8 -N 32 /dev/urandom | tr -d ' \n')
                              echo "$SEED" > "$1"
                              HASH=$(echo -n "$SEED" | sha256sum | cut -d" " -f1)
                              echo "#define RANDSTRUCT_HASHED_SEED \"$HASH\"" > "$2"
                              EOF
                                chmod +x scripts/gen-randstruct-seed.sh
                              fi
                            '';
                          };
                        }
                      );
                  });
                }
              );
        in
        jetpackOverrides
        // {
          nvidia-jetpack = withoutOotDepmod (withRandstructSeedScript prev.nvidia-jetpack);
        }
        // {
          # CUDA 13 has no cuda_compat for Tegra (driver 595 is the base); the stub
          # stops auto-add-cuda-compat-runpath-hook unpacking a null $src.
          _cuda = prev._cuda.extend (
            _: prevCuda: {
              extensions = prevCuda.extensions ++ [
                (_finalCuda: _prevCudaPkgs: {
                  cuda_compat = final.emptyDirectory;
                })
              ];
            }
          );
        }
      )
    ];
  };

  environment.systemPackages = with pkgs; [
    sops
    age
    libfido2

    inputs.jetpack-nixos.legacyPackages.${pkgs.stdenv.hostPlatform.system}.l4t-tools # Essential: provides tegrastats and L4T utilities
  ];

  nix.settings = {
    trusted-users = [
      "root"
      "martin"
    ];
    # Bounded build parallelism for 8GB Unified Memory:
    # 2 cores avoids thrashing LPDDR5 bandwidth and saturating swap when
    # compiling heavy Rust crates (e.g. mesh-llm), leaving room for Frigate + LLM.
    max-jobs = lib.mkForce 1;
    cores = lib.mkForce 2;
  };

  # Extra NVMe swapfile on /nix (ext4 on vg_orin-nix, 80 GB free) to give heavy
  # Rust builds (e.g. mesh-llm with thin LTO) enough headroom to finish without
  # running out of swap or tripping earlyoom.
  swapDevices = [
    {
      device = "/nix/persist/swapfile";
      size = 32 * 1024;
      priority = -10;
    }
  ];

  # Persist /var/cache so large caches (Trivy vuln database, fwupd) do not sit
  # on the 4G tmpfs root, permanently consuming RAM and swap.
  environment.persistence."/nix/persist".directories = [
    "/var/cache"
  ];

  services = {
    # Headless edge AI node: protect real-time camera streams, containers, and SSH
    # from OOM kills. Trigger only under genuine swap exhaustion (2% free) and low RAM (10% avail).
    # Do NOT prefer killing rustc/cargo/nix-daemon: long canary builds (mesh-llm) need to finish
    # without earlyoom terminating the compiler mid-flight.
    earlyoom.extraArgs = lib.mkForce [
      "-m"
      "10"
      "-s"
      "2"
      "--ignore"
      "^(frigate|mesh-llm|ollama|container@.*|sshd|systemd)$"
    ];
  };

  # colmena deploys as martin under the fleet sudo allowlist; set
  # `my.security.sudo.unattendedDeploy = true` for prompt-free pushes.

  users.users = {
    martin.openssh.authorizedKeys.keys = [
      keys.ssh.yubikey
      keys.ssh.fido2
      keys.ssh.fido2-backup
    ];
    # No root keys (see hosts/mac-mini/default.nix for the reasoning); the
    # bootstrap installer image is the only root@ login left, and only
    # until `just deployment::orin-promote` replaces it.
  };

  # No desktop specialisation: orin-nano is a pure headless AI edge device.
  # Local debug is text-mode TTY on HDMI (agetty on tty1); remote work is SSH.
  # Need a remote Wayland app occasionally? `waypipe` it from your workstation.

  # HDMI is black during initrd (nvidia-drm loads after LUKS unlock), so the
  # debug UART ttyTCU0 must stay the LAST console= and thus /dev/console, or the
  # unlock prompt is invisible. mkForce replaces the whole list, so re-list
  # root=fstab (else gpt-auto-root timeout) and the machine-id pin.
  # This host keeps the id it had before machine-id.nix's derived default.
  my.machineId = "9fef3c9be6eb4bf29456f7be28ec4d6d";
  boot.kernelParams = lib.mkForce [
    "root=fstab"
    "systemd.machine_id=${config.my.machineId}"
    "console=tty0"
    "console=ttyTCU0,115200"
  ];

  system.stateVersion = "25.11";
}
