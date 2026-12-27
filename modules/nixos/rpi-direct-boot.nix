{
  config,
  pkgs,
  lib,
  ...
}:

let
  cfg = config.my.hardware.rpi-direct-boot;
  extlinuxCfg = config.boot.loader.generic-extlinux-compatible;

  syncRpiBoot = pkgs.writeShellApplication {
    name = "sync-rpi-boot";
    runtimeInputs = [
      pkgs.gawk
      pkgs.coreutils
      pkgs.util-linux
    ];
    text = ''
      # Serialize concurrent invocations (installBootLoader + systemd.paths watcher).
      exec 9>/run/sync-rpi-boot.lock
      flock -x 9

      ESP="/boot"
      CONF="$ESP/extlinux/extlinux.conf"

      if [ ! -f "$CONF" ]; then
        echo "extlinux.conf not found at $CONF. Skipping sync."
        exit 0
      fi

      echo "🔄 Syncing extlinux.conf to Raspberry Pi config.txt..."

      DEFAULT_LABEL=$(awk '/^DEFAULT/ {print $2}' "$CONF")
      if [ -z "$DEFAULT_LABEL" ]; then
        echo "❌ Could not find DEFAULT label in $CONF" >&2
        exit 1
      fi

      KERNEL_PATH=$(awk -v label="$DEFAULT_LABEL" '
        $1 == "LABEL" { in_label = ($2 == label) }
        in_label && $1 == "LINUX" { print $2; exit }
      ' "$CONF")

      INITRD_PATH=$(awk -v label="$DEFAULT_LABEL" '
        $1 == "LABEL" { in_label = ($2 == label) }
        in_label && $1 == "INITRD" { print $2; exit }
      ' "$CONF")

      FDT_PATH=$(awk -v label="$DEFAULT_LABEL" '
        $1 == "LABEL" { in_label = ($2 == label) }
        in_label && $1 == "FDT" { print $2; exit }
      ' "$CONF")

      APPEND_TEXT=$(awk -v label="$DEFAULT_LABEL" '
        $1 == "LABEL" { in_label = ($2 == label) }
        in_label && $1 == "APPEND" {
          $1=""; print substr($0,2); exit
        }
      ' "$CONF")

      # Strip leading slashes or ../ to make paths relative to the FAT32 root
      KERNEL_PATH=''${KERNEL_PATH#../}
      INITRD_PATH=''${INITRD_PATH#../}
      FDT_PATH=''${FDT_PATH#../}
      KERNEL_PATH=''${KERNEL_PATH#/}
      INITRD_PATH=''${INITRD_PATH#/}
      FDT_PATH=''${FDT_PATH#/}

      [ -n "$KERNEL_PATH" ] && [ -n "$INITRD_PATH" ] && [ -n "$FDT_PATH" ] || {
        echo "Missing boot file path in $CONF (kernel='$KERNEL_PATH' initrd='$INITRD_PATH' fdt='$FDT_PATH')" >&2
        exit 1
      }

      # Content-addressed generation suffix so kernel/initrd/DTB/cmdline are
      # published as an immutable set before config.txt switches to them,
      # retaining the previous generation intact if power fails mid-update.
      GEN_ID=$(printf '%s\n%s\n%s\n%s\n' "$KERNEL_PATH" "$INITRD_PATH" "$FDT_PATH" "$APPEND_TEXT" | sha256sum | cut -c1-8)
      PREV_GEN=""
      if [ -f "$ESP/config.txt" ]; then
        PREV_GEN=$(awk -F= '/^kernel=k-[0-9a-f]+\.img$/ { sub(/^k-/, "", $2); sub(/\.img$/, "", $2); print $2; exit }' "$ESP/config.txt")
      fi

      K_FILE="k-''${GEN_ID}.img"
      I_FILE="i-''${GEN_ID}.img"
      D_FILE="d-''${GEN_ID}.dtb"
      C_FILE="c-''${GEN_ID}.txt"

      echo "Gen ID:  $GEN_ID (previous: ''${PREV_GEN:-none})"
      echo "Kernel:  $KERNEL_PATH -> $K_FILE"
      echo "Initrd:  $INITRD_PATH -> $I_FILE"
      echo "DTB:     $FDT_PATH -> $D_FILE"

      if [ ! -f "$ESP/$K_FILE" ]; then
        cp "$ESP/$KERNEL_PATH" "$ESP/$K_FILE.tmp"
        sync
        mv -f "$ESP/$K_FILE.tmp" "$ESP/$K_FILE"
      fi
      if [ ! -f "$ESP/$I_FILE" ]; then
        cp "$ESP/$INITRD_PATH" "$ESP/$I_FILE.tmp"
        sync
        mv -f "$ESP/$I_FILE.tmp" "$ESP/$I_FILE"
      fi
      if [ ! -f "$ESP/$D_FILE" ]; then
        cp "$ESP/$FDT_PATH" "$ESP/$D_FILE.tmp"
        sync
        mv -f "$ESP/$D_FILE.tmp" "$ESP/$D_FILE"
      fi
      if [ ! -f "$ESP/$C_FILE" ]; then
        printf '%s\n' "$APPEND_TEXT" > "$ESP/$C_FILE.tmp"
        sync
        mv -f "$ESP/$C_FILE.tmp" "$ESP/$C_FILE"
      fi

      # Make all generation-specific payloads durable before publishing config.txt.
      sync

      cat > "$ESP/config.txt.new" <<EOF
      [all]
      kernel=$K_FILE
      initramfs $I_FILE followkernel
      cmdline=$C_FILE
      arm_64bit=1
      upstream_kernel=1
      device_tree=$D_FILE
      dtparam=pciex1_gen=3
      os_check=0
      disable_splash=1
      hdmi_force_hotplug=1
      EOF

      sync
      mv -f "$ESP/config.txt.new" "$ESP/config.txt"
      sync

      # Remove any leftover .tmp files from interrupted previous runs.
      rm -f "$ESP"/k-*.img.tmp "$ESP"/i-*.img.tmp "$ESP"/d-*.dtb.tmp "$ESP"/c-*.txt.tmp "$ESP"/config.txt.new

      # Prune generations older than current and previous (skip if re-syncing
      # the same generation so the previous generation is retained).
      if [ "$PREV_GEN" != "$GEN_ID" ]; then
        for f in "$ESP"/k-*.img "$ESP"/i-*.img "$ESP"/d-*.dtb "$ESP"/c-*.txt; do
          [ -e "$f" ] || continue
          base=$(basename "$f")
          case "$base" in
            "$K_FILE"|"$I_FILE"|"$D_FILE"|"$C_FILE") continue ;;
          esac
          if [ -n "$PREV_GEN" ]; then
            case "$base" in
              "k-''${PREV_GEN}.img"|"i-''${PREV_GEN}.img"|"d-''${PREV_GEN}.dtb"|"c-''${PREV_GEN}.txt") continue ;;
            esac
          fi
          rm -f "$f"
        done
      fi
      sync
      echo "✅ Raspberry Pi boot files successfully synced ($GEN_ID)."
    '';
  };
in
{
  options.my.hardware.rpi-direct-boot = {
    enable = lib.mkEnableOption "Raspberry Pi Direct Boot integration (Dynamic Hashed Paths)";
  };

  config = lib.mkIf cfg.enable {
    # 1. We MUST enable extlinux-compatible so NixOS generates the generations in /boot/nixos/
    boot.loader.generic-extlinux-compatible.enable = lib.mkForce true;
    boot.loader.generic-extlinux-compatible.configurationLimit = 3;

    # Run sync synchronously right after extlinux.conf installation so fresh
    # installs and switches always leave config.txt durable before completing.
    system.build.installBootLoader = lib.mkForce (
      pkgs.writeShellScript "install-rpi-direct-boot.sh" (
        ''
          set -e
        ''
        + lib.concatMapStrings (args: ''
          ${extlinuxCfg.populateCmd} -d '${args.path}' -c "$@"
        '') extlinuxCfg.mirroredBoots
        + ''
          ${lib.getExe syncRpiBoot}
        ''
      )
    );

    # 2. Systemd Path unit to watch for any out-of-band extlinux.conf changes
    systemd.paths.sync-rpi-boot = {
      description = "Watch for extlinux.conf changes to update Raspberry Pi config.txt";
      wantedBy = [ "multi-user.target" ];
      pathConfig.PathChanged = "/boot/extlinux/extlinux.conf";
    };

    # 3. Systemd Service that parses extlinux.conf and writes config.txt
    systemd.services.sync-rpi-boot = {
      description = "Sync Raspberry Pi config.txt with extlinux.conf";
      before = [ "shutdown.target" ];
      conflicts = [ "shutdown.target" ];

      # No RemainAfterExit: an active (exited) unit ignores later path
      # triggers, so a second switch in the same boot would not sync.
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe syncRpiBoot;
      };
    };
  };
}
