{
  config,
  lib,
  pkgs,
  self,
  secretFile,
  ...
}:

let
  keys = import "${self}/modules/nixos/keys.nix";
in
{
  # --- Stateless Root / Var ---
  fileSystems = {
    "/" = lib.mkForce {
      device = "none";
      fsType = "tmpfs";
      options = [
        "defaults"
        "size=4G"
        "mode=755"
      ];
      neededForBoot = true;
    };

    "/var" = lib.mkForce {
      device = "none";
      fsType = "tmpfs";
      options = [
        "defaults"
        "size=8G"
        "mode=755"
      ];
      neededForBoot = true;
    };

    "/nix".neededForBoot = true;
    "/nix/persist".neededForBoot = true;
  };

  my.boot.clevis-initrd = {
    enable = true;
    luksDevice = "cryptroot";
    secretFile = secretFile "initrd/cryptroot_nixos-nvme.jwe";
    fallbackMessage = "Tang still unreachable; continuing (FIDO2 or passphrase fallback)";
  };

  # Keep this host's original id instead of machine-id.nix's hostname-derived one.
  my.machineId = "875e6f722d80415e955ebddd39206430";

  boot = {
    kernelPackages = pkgs.linuxPackages_zen;
    # Force the JMicron JMS581 (152d:0581) USB-NVMe bridge out of UAS into BOT mode.
    # Its UAS firmware resets under sustained write load, causing I/O errors and
    # filesystem corruption when provisioning the Orin SSD over the USB enclosure.
    # no-link: bridge firmware bug; not yet in the kernel's unusual_uas.h.
    kernelParams = [
      "usb-storage.quirks=152d:0581:u"
    ];
    # acpi_tad takes rtc0 before rtc_cmos, and neither chrony nor hwclock can
    # use it, so the CMOS clock never gets trimmed and boots start years behind.
    # no-link: likely board firmware; not reported to linux-acpi yet.
    blacklistedKernelModules = [ "acpi_tad" ];
    initrd = {
      availableKernelModules = [
        "nvme"
        "xhci_pci"
        "thunderbolt"
        "usb_storage"
        "sd_mod"
        "ahci"
      ];
      kernelModules = [
        "usbhid"
        "hid_generic"
        # Ethernet must load eagerly so networkd can bring the link up for Tang.
        "e1000e" # Intel, ZBOX
        "r8169" # Realtek 2.5G, DeskMini X600
      ];
      network = {
        enable = true;
        ssh = {
          enable = true;
          port = 2222;
          authorizedKeys = [
            keys.ssh.yubikey
            keys.ssh.fido2
            keys.ssh.fido2-backup
          ];
          hostKeys = [ "/etc/ssh/ssh_host_ed25519_key_nixos-nvme" ];
        };
      };
      secrets."/etc/ssh/ssh_host_ed25519_key_nixos-nvme" = lib.mkForce config.my.hostSecrets.initrdSshKey;
      systemd.tpm2.enable = true;
      services.lvm.enable = true;
      services.udev.rules = ''
        # Prevent early-boot hangs (emergency shell) caused by empty USB storage readers
        # no-link: an empty reader is not a bug, nothing to report.
        # Generic USB2.0 Card Reader
        SUBSYSTEM=="block", ATTRS{idVendor}=="0bda", ATTRS{idProduct}=="0153", ENV{SYSTEMD_READY}="0"
        # USB to SATA/PCIe Bridge (External Harddisk Reader)
        SUBSYSTEM=="block", ATTRS{idVendor}=="152d", ATTRS{idProduct}=="0581", ENV{SYSTEMD_READY}="0"
      '';
      luks.devices.cryptroot.keyFileTimeout = 2;
    };

    # Clevis LUKS auto-unlock: fetches key from Tang servers on the LAN.
    # Only works when ethernet is plugged in. FIDO2 (YubiKey touch) is the
    # primary interactive unlock when on WiFi / undocked.

    loader = {
      systemd-boot.enable = lib.mkForce false;
      efi.canTouchEfiVariables = true;
    };
    lanzaboote = {
      enable = true;
      pkiBundle = "/nix/persist/var/lib/sbctl";
      configurationLimit = 15;
    };
    tmp.useTmpfs = true;
    tmp.tmpfsSize = "8G";
  };

  nix = {
    # Distributed Builds: Offload aarch64 compilation to remote ARM nodes
    distributedBuilds = false;
    # buildMachines = [
    #   {
    #     hostName = "10.0.0.21"; # hass-pi static IP
    #     system = "aarch64-linux";
    #     protocol = "ssh-ng";
    #     maxJobs = 4;
    #     speedFactor = 2;
    #     supportedFeatures = [
    #       "nixos-test"
    #       "benchmark"
    #       "big-parallel"
    #       "kvm"
    #     ];
    #     mandatoryFeatures = [ ];
    #     sshKey = "/root/.ssh/id_ed25519"; # Daemon needs a non-Yubikey SSH key to connect silently
    #   }
    # ];
    # settings.extra-sandbox-paths = [ "/run/binfmt" ];
  };

  # Cross-compilation: fallback to emulation if Orin is offline
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];
  # boot.binfmt.registrations."aarch64-linux".fixBinary = true; # Required for disko-install chroot

  hardware = {
    # Both vendors, so the disk boots in the ZBOX and in the DeskMini X600.
    cpu.intel.updateMicrocode = true;
    cpu.amd.updateMicrocode = true;
    enableRedistributableFirmware = true;
    # Mesa covers the Ryzen iGPU (RADV, radeonsi VA-API); the Intel drivers
    # only matter while the disk can still go back into the ZBOX.
    graphics = {
      enable = true;
      enable32Bit = true;
      extraPackages = with pkgs; [
        intel-media-driver
        intel-compute-runtime
        libvdpau-va-gl
      ];
    };
  };

  environment.systemPackages = [ pkgs.lm_sensors ];

  # Off for the move to the DeskMini X600: its USB controllers, hubs and
  # Bluetooth have IDs the allow-list doesn't know yet. Re-enable once
  # `usbguard generate-policy` has the new devices in usbguard.nix.
  services.usbguard.enable = lib.mkForce false;

  services = {
    udev.packages = [
      pkgs.yubikey-personalization
      pkgs.libfido2
    ];
    udev.extraRules = ''
      # Use kyber scheduler for NVMe to improve latency
      ACTION=="add|change", KERNEL=="nvme*", ATTR{queue/scheduler}="kyber"

      # No SATA link power saving: the data disk failed to wake from ALPM,
      # the link reset out and btrfs went read-only. Always on AC anyway.
      # no-link: drive/controller firmware.
      ACTION=="add|change", SUBSYSTEM=="scsi_host", KERNEL=="host*", ATTR{link_power_management_policy}="max_performance"
    '';
    fwupd.enable = true;
    irqbalance.enable = true;
    btrfs.autoScrub = {
      enable = true;
      interval = "weekly";
      fileSystems = [
        "/home"
        "/nix"
      ];
    };
    fstrim.enable = true;

    # --- High-Performance Scheduling (Official Nixpkgs) ---
    scx-loader = {
      enable = true;
      # lavd understands hybrid cores (Intel P/E, Zen 4/Zen 4c; rusty doesn't):
      # interactive tasks stay on the big cores, builds ride the small ones. A misbehaving BPF scheduler
      # is evicted by the kernel, falling back to EEVDF.
      config.default_sched = "scx_lavd";
    };
  };

  systemd.services = {
    # Windows overwrites \EFI\BOOT\BOOTX64.EFI and can drop the NVRAM entry
    # on every Windows session, making NixOS invisible in the BIOS boot menu.
    # This service runs after each successful NixOS boot to restore both.
    efi-boot-guard = {
      description = "Restore EFI fallback path and NVRAM entry after Windows rewrites them";
      wantedBy = [ "multi-user.target" ];
      after = [ "local-fs.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      path = with pkgs; [
        coreutils
        diffutils # cmp
        gnugrep # grep
        gnused # sed (BootOrder parsing)
        efibootmgr
        util-linux # findmnt, lsblk
      ];
      script = ''
        SYSTEMD_BOOT="/boot/EFI/systemd/systemd-bootx64.efi"
        FALLBACK="/boot/EFI/BOOT/BOOTX64.EFI"

        # Restore the UEFI fallback path to systemd-boot. UEFI spec requires
        # firmware to try \EFI\BOOT\BOOTX64.EFI even with no NVRAM entries,
        # so keeping it as systemd-boot guarantees NixOS is always reachable.
        if [ -f "$SYSTEMD_BOOT" ]; then
          if ! cmp -s "$SYSTEMD_BOOT" "$FALLBACK" 2>/dev/null; then
            echo "efi-boot-guard: restoring EFI fallback path to systemd-boot"
            mkdir -p "$(dirname "$FALLBACK")"
            cp "$SYSTEMD_BOOT" "$FALLBACK"
          fi
        fi

        # Re-register the NVRAM entry if Windows removed it.
        if ! efibootmgr | grep -q "Linux Boot Manager"; then
          echo "efi-boot-guard: NVRAM entry missing, re-registering..."
          ESP_DEV=$(findmnt -n -o SOURCE /boot)
          DISK=$(lsblk -dnpo PKNAME "$ESP_DEV")
          PART_NUM=$(lsblk -no PARTN "$ESP_DEV")
          efibootmgr --create \
            --disk "$DISK" \
            --part "$PART_NUM" \
            --label "Linux Boot Manager" \
            --loader '\EFI\systemd\systemd-bootx64.efi' \
            --unicode || true
        fi

        # Enforce boot ORDER. The re-create above front-loads a freshly created
        # entry, but if Windows left the "Linux Boot Manager" entry intact and
        # merely reordered it behind "Windows Boot Manager", the machine still
        # boots Windows by default. Put Linux Boot Manager first whenever it
        # isn't already.
        LBM=$(efibootmgr | sed -n 's/^Boot\([0-9A-Fa-f]\{4\}\)\*\? Linux Boot Manager$/\1/p' | head -1)
        if [ -n "$LBM" ]; then
          ORDER=$(efibootmgr | sed -n 's/^BootOrder: //p')
          if [ "''${ORDER%%,*}" != "$LBM" ]; then
            echo "efi-boot-guard: Linux Boot Manager ($LBM) not first in BootOrder; fixing"
            REST=$(printf '%s' "$ORDER" | tr ',' '\n' | grep -vix "$LBM" | paste -sd,)
            efibootmgr -o "$LBM''${REST:+,$REST}" || true
          fi
        fi
      '';
    };

    # Monthly filtered balance reclaims empty Btrfs chunks back to unallocated
    # space so metadata chunks can still grow after big cache/build deletions.
    btrfs-balance = {
      description = "Monthly filtered Btrfs balance on local filesystems";
      after = [
        "btrfs-scrub@home.service"
        "btrfs-scrub@nix.service"
        "btrfs-scrub@mnt-data.service"
      ];
      serviceConfig = {
        Type = "oneshot";
        Nice = 19;
        IOSchedulingClass = "idle";
        CPUSchedulingPolicy = "idle";
      };
      path = with pkgs; [
        btrfs-progs
        util-linux
      ];
      script = ''
        set -euo pipefail
        rc=0
        for mp in /home /nix /mnt/data; do
          mountpoint -q "$mp" || continue
          # Reclaim empty chunks first without requiring unallocated space.
          btrfs balance start -dusage=0 "$mp" || true
          btrfs balance start -dusage=50 -musage=10 "$mp" || rc=$?
        done
        exit "$rc"
      '';
    };
  };

  systemd.timers = {
    # Both scrubs (/home and /nix) start at the same moment, and after a
    # week powered off they catch up right at boot. Spread them out.
    "btrfs-scrub@".timerConfig.RandomizedDelaySec = "1h";

    btrfs-balance = {
      description = "Monthly filtered Btrfs balance on local filesystems";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        # Third Sunday of each month so it never lands on Monday's weekly scrub.
        OnCalendar = "Sun *-*-15..21 03:00:00";
        Persistent = true;
        RandomizedDelaySec = "2h";
      };
    };
  };
}
