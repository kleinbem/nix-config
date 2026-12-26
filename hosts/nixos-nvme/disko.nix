_:

{
  disko.devices = {
    disk = {
      main = {
        type = "disk";
        device = "/dev/disk/by-id/nvme-WD_PC_SN740_SDDPTQE-2T00_23362K803042_1";
        content = {
          type = "gpt";
          partitions = {
            # Partition 1: Microsoft Reserved (MSR)
            MSR1 = {
              size = "16M";
              priority = 1;
              type = "E3C9E316-0B5C-4DB8-817D-F92DF00215AE";
            };
            # Partition 2: EFI System Partition (Shared)
            ESP = {
              size = "1G";
              priority = 2;
              type = "EF00";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot";
                mountOptions = [ "umask=0077" ];
              };
            };
            # Partition 3: Microsoft Reserved (MSR)
            MSR2 = {
              size = "16M";
              priority = 3;
              type = "E3C9E316-0B5C-4DB8-817D-F92DF00215AE";
            };
            # Partition 4: Windows (C:)
            Windows = {
              size = "100G";
              priority = 4;
              type = "EBD0A0A2-B9E5-4433-87C0-68B6B72699C7";
            };
            # Partition 5: Windows Recovery
            Recovery = {
              size = "750M";
              priority = 5;
              type = "DE94BBA4-06D1-4D40-A16A-BFD50179D6AC";
            };
            # Partition 6: Linux LUKS
            luks = {
              size = "100%"; # Takes the rest
              priority = 6;
              content = {
                type = "luks";
                name = "cryptroot";
                settings = {
                  allowDiscards = true;
                  crypttabExtraOpts = [
                    "fido2-device=auto"
                    "x-systemd.device-timeout=60s"
                    "password-echo=true"
                  ];
                };
                content = {
                  type = "lvm_pv";
                  vg = "vg0";
                };
              };
            };
          };
        };
      };
    };
    lvm_vg = {
      vg0 = {
        type = "lvm_vg";
        # root/var live on tmpfs (see hardware-boot.nix's mkForce) — no LV
        # needed. images was a preallocated /var/lib/images volume that never
        # ended up in use (that path is bind-mounted from the persist
        # subvolume below instead); reclaimed into nix on 2026-08-05.
        lvs = {
          nix = {
            size = "1190G";
            content = {
              type = "btrfs";
              subvolumes = {
                "/" = {
                  mountpoint = "/nix";
                  mountOptions = [
                    "noatime"
                    "compress=zstd:1"
                  ];
                };
                "/persist" = {
                  mountpoint = "/nix/persist";
                  mountOptions = [
                    "noatime"
                    "compress=zstd:1"
                  ];
                };
              };
            };
          };
          swap = {
            size = "10G";
            content = {
              type = "swap";
            };
          };
          home = {
            size = "100%FREE";
            content = {
              type = "btrfs";
              mountpoint = "/home";
              mountOptions = [
                "noatime"
                "compress=zstd:1"
              ];
            };
          };
        };
      };
    };
  };
}
