{
  device ? "/dev/sdc",
  secondDiskDevice ? "/dev/nvme1n1",
  # Path to a file containing the LUKS passphrase, for non-interactive format
  # during scripted provisioning (orin-install-usb generates a random
  # passphrase and writes it here instead of prompting). null preserves the
  # normal interactive cryptsetup prompt for manual/other-host use.
  passwordFile ? null,
  ...
}:
{
  disko.devices = {
    disk = {
      main = {
        inherit device;
        type = "disk";
        content = {
          type = "gpt";
          partitions = {
            ESP = {
              size = "1G";
              type = "EF00";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot";
                mountOptions = [ "umask=0077" ];
              };
            };
            swap = {
              size = "16G";
              content = {
                type = "swap";
                discardPolicy = "both";
                randomEncryption = true;
              };
            };
            luks = {
              size = "100%";
              content = {
                type = "luks";
                name = "orin_crypt";
                inherit passwordFile;
                settings = {
                  allowDiscards = true;
                  crypttabExtraOpts = [
                    "fido2-device=auto"
                    "x-systemd.device-timeout=60s"
                  ];
                  # Keep default dm-crypt kcryptd workqueues enabled: on 6-core Cortex-A78AE,
                  # kcryptd spreads AES-XTS decryption across all cores (~2.9 GiB/s O_DIRECT),
                  # whereas no-read-workqueue bottlenecks decryption onto 1-2 IRQ cores (~1.8 GiB/s).
                  # No tpm2-device: this Jetson has no /dev/tpm0. FIDO2 is the
                  # interactive unlock, Tang/clevis the unattended one.
                };
                content = {
                  type = "lvm_pv";
                  vg = "vg_orin";
                };
              };
            };
          };
        };
      };
    }
    // (
      if secondDiskDevice != null then
        {
          second = {
            device = secondDiskDevice;
            type = "disk";
            content = {
              type = "gpt";
              partitions = {
                frigate = {
                  size = "100%";
                  content = {
                    type = "luks";
                    name = "orin_frigate_crypt";
                    # The keyfile is on /nix, inside orin_crypt, which isn't mounted in
                    # initrd. With initrdUnlock = true boot stalls on a passphrase
                    # prompt; services.nix opens it via a stage-2 crypttab entry.
                    initrdUnlock = false;
                    settings = {
                      allowDiscards = true;
                      keyFile = "/nix/persist/etc/crypt/frigate.key";
                    };
                    content = {
                      type = "filesystem";
                      # ext4, not xfs: the L4T/Jetson kernel ships no XFS module
                      # ("unknown filesystem type 'xfs'" on mount). ext4 is what
                      # root uses here and is Frigate's own recommended fs.
                      format = "ext4";
                      mountpoint = "/mnt/data/frigate";
                      # nofail + short device timeout: this is a remote headless host,
                      # and a missing/failed second disk must never wedge boot or block
                      # anything that needs /mnt/data (the btrfs parent). noatime:
                      # this disk takes constant Frigate recording writes.
                      mountOptions = [
                        "nofail"
                        "noatime"
                        "x-systemd.device-timeout=15s"
                      ];
                    };
                  };
                };
              };
            };
          };
        }
      else
        { }
    );
    lvm_vg = {
      vg_orin = {
        type = "lvm_vg";
        lvs = {
          nix = {
            size = "128G";
            content = {
              type = "filesystem";
              format = "ext4";
              mountpoint = "/nix";
              mountOptions = [ "noatime" ];
            };
          };
          models = {
            size = "256G";
            content = {
              type = "filesystem";
              format = "ext4";
              mountpoint = "/mnt/models";
            };
          };
          data = {
            size = "100%FREE";
            content = {
              type = "btrfs";
              # block-group-tree (enabled by default in btrfs-progs ≥6.19) requires Linux 6.1+
              # Jetson kernel is older — disable it to avoid mount failures
              extraArgs = [
                "-O"
                "^block-group-tree"
              ];
              subvolumes = {
                "data" = {
                  mountpoint = "/mnt/data";
                  mountOptions = [
                    "compress=zstd"
                    "noatime"
                  ];
                };
              };
            };
          };
        };
      };
    };
  };

  services.btrfs.autoScrub = {
    enable = true;
    interval = "weekly";
    fileSystems = [ "/mnt/data" ];
  };
  systemd.timers.btrfs-scrub-mnt-data.timerConfig.RandomizedDelaySec = "1h";
}
