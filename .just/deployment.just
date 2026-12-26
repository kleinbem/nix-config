import 'common.just'

set working-directory := ".."

# --- Deployment ---

[group("Fleet")]
deploy-fleet:
    #!/usr/bin/env bash
    set -euo pipefail
    
    echo "🚀 Deploying to entire fleet via Colmena..."
    wc_state="$(jj log -r '(trunk()..@) & ~empty()' --no-graph -T '"dirty"')"
    if [ -n "$wc_state" ]; then
        echo "❌ ERROR: Your working copy has unpushed changes!"
        echo "   Colmena evaluates your local dirty tree. Since dirty changes haven't been pushed,"
        echo "   CI hasn't built them, and you will suffer massive local cross-compilation times."
        echo "   Please commit and push your changes (just jj::ship), wait for CI to finish, and try again."
        exit 1
    fi
    
    env SSH_AUTH_SOCK="" colmena -f ./flake.nix apply --impure --show-trace
    just deployment::push-cache all

[group("Fleet")]
[doc("Manually trigger comin on a host to fetch and deploy the latest production release immediately.")]
update host:
    #!/usr/bin/env bash
    set -euo pipefail
    echo "🚀 Manually triggering comin update on {{host}}..."
    cmd='sudo comin fetch && { if systemctl is-enabled comin-assemble.service >/dev/null 2>&1; then sudo systemctl start comin-assemble.service; fi; } && { sudo comin confirmation accept --for deploy 2>/dev/null || true; }'
    if [ "{{host}}" = "$(hostname)" ]; then
        bash -c "$cmd"
    else
        ssh -t "{{host}}" "$cmd"
    fi
    echo "✅ Update triggered! To watch progress, run:"
    if [ "{{host}}" = "$(hostname)" ]; then
        echo "  sudo journalctl -u comin -f"
    else
        echo "  ssh {{host}} 'sudo journalctl -u comin -f'"
    fi

[group("Fleet")]
[doc("Deploy one host by name via Colmena. Nodes: nixos-nvme, orin-nano, core-pi, hass-pi, nasbook. ARM/Pi nodes build on-target and substitute from Attic.")]
deploy host:
    #!/usr/bin/env bash
    set -euo pipefail
    
    echo "🚀 Deploying to {{host}} via Colmena..."
    
    # Pre-flight check: Prevent deploying to a node that is booted from an SD card
    if [[ "{{host}}" == "core-pi" || "{{host}}" == "hass-pi" ]]; then
        echo "🔍 Checking boot medium for {{host}}..."
        # We check /nix because / is tmpfs due to impermanence. A failed probe
        # must abort, not read as "booted from the SSD".
        if ! devs=$(env SSH_AUTH_SOCK="" ssh -o ConnectTimeout=5 "{{host}}" "src=\$(findmnt -n -o SOURCE /nix) && [ -n \"\$src\" ] && lsblk -s -n -o NAME \"\$src\""); then
            echo "❌ ERROR: could not read the boot medium of {{host}} over ssh; not deploying."
            exit 1
        fi
        if grep -q mmcblk0 <<<"$devs"; then
            echo "❌ ERROR: {{host}} is booted from the SD card (/dev/mmcblk0)!"
            echo "   Deploying now would write the bootloader to the SD card, not the SSD."
            echo "   To update the offline SSD, plug it into your laptop and run:"
            echo "       just deployment::pi-update-usb {{host}}"
            echo "   Or, remove the SD card and boot from the SSD before running deploy."
            exit 1
        fi
        echo "✅ Host is booted from the SSD."
    fi

    # colmena's ssh subprocess skips the FIDO2 recovery wrapper in
    # hosts/nixos-nvme/ssh-fido-recovery.nix (a shell alias), so a transient
    # CTAP2 glitch would kill the deploy. Same two-tier recovery, around colmena.
    yubikey_id="1050:0406"
    errfile="$(mktemp)"
    trap 'rm -f "$errfile"' EXIT

    is_fido_glitch() {
        grep -qE 'sign_and_send_pubkey.*(invalid format|agent refused operation)' "$errfile"
    }

    try_apply() {
        : > "$errfile"
        env SSH_AUTH_SOCK="" colmena -f ./flake.nix apply --impure --on {{host}} 2> >(tee "$errfile" >&2)
    }

    if try_apply; then
        :
    else
        status=$?
        if is_fido_glitch; then
            echo "⚠️  Detected FIDO2 signing glitch — resetting YubiKey ($yubikey_id) and retrying..." >&2
            usbreset "$yubikey_id" >/dev/null 2>&1 || true
            sleep 1
            if try_apply; then
                :
            else
                status=$?
                if is_fido_glitch; then
                    echo "⚠️  Still glitching after USB reset — restarting ssh-agent and retrying once more..." >&2
                    systemctl --user restart ssh-agent.service 2>/dev/null || true
                    sleep 1
                    try_apply
                else
                    exit "$status"
                fi
            fi
        else
            exit "$status"
        fi
    fi

    # Activation succeeded. Everything below (cache warming, RPi bootloader
    # sync) is best-effort and guarded so it can't turn the deploy red.
    push_cache_args="{{host}}"
    if [[ "{{host}}" != "$(hostname)" ]]; then
        push_cache_args="--remote {{host}}"
    fi
    if just deployment::push-cache $push_cache_args; then
        :
    else
        echo "⚠️  Warning: Attic cache push failed (rc $?) — deploy itself SUCCEEDED."
        echo "    Re-run later with: just deployment::push-cache $push_cache_args"
    fi

    # Post-flight sync: nudge the boot files fully into place.
    if [[ "{{host}}" == "core-pi" || "{{host}}" == "hass-pi" ]]; then
        echo "⏳ Forcing Raspberry Pi bootloader sync..."
        colmena exec -f ./flake.nix --impure --on "{{host}}" -- systemctl restart sync-rpi-boot.service \
            || echo "⚠️  Warning: Could not force bootloader sync — it may run in the background. Deploy SUCCEEDED."
    fi

    echo "✅ Deploy to {{host}} complete."

[group("Fleet")]
deploy-orin:
    @echo "🟢 Deploying to Orin Nano..."
    env SSH_AUTH_SOCK="" colmena -f ./flake.nix apply --impure --on orin-nano
    just deployment::push-cache --remote orin-nano

[group("Provisioning")]
[confirm("💿 Re-install full orin-nano config onto the bootstrapped Orin? Builds natively on the device (no cross-compilation). This reformats the SSD.")]
[doc("Requires bootstrap running and SSH key working. Builds aarch64 closure on the Orin itself, reformats disk with full LUKS+LVM+impermanence layout. LUKS passphrase is prompted interactively. Verifies SSH host key in ~/.ssh/known_hosts before nixos-anywhere uploads keys.")]
orin-promote host="root@orin-nano-bootstrap.local" frigate_key="" keys_dir="":
    #!/usr/bin/env bash
    set -euo pipefail
    HOST="{{host}}"
    FRIGATE_KEY="{{frigate_key}}"
    KEYS_DIR="{{keys_dir}}"
    HOST_ONLY="${HOST#*@}"

    # nixos-anywhere runs SSH with StrictHostKeyChecking=no; verify the
    # installer's host key before handing over frigate.key / host keys.
    if ! ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=yes "$HOST" true; then
        echo "❌ SSH host key verification failed for $HOST (or host unreachable)." >&2
        echo "   nixos-anywhere disables StrictHostKeyChecking before uploading keys." >&2
        echo "   Compare the Orin console key against: ssh-keyscan $HOST_ONLY | ssh-keygen -lf -" >&2
        echo "   Once verified, add it to ~/.ssh/known_hosts and retry." >&2
        exit 1
    fi

    echo "🔨 Building and installing full orin-nano config (native aarch64 build on the Orin)..."
    echo "   LUKS passphrase will be prompted interactively."
    # disko formats the Frigate SSD with this keyfile, so the installer needs it
    # before disko runs (the backed-up key, or a new one for a fresh SSD).
    # keys_dir is copied into the new root before install: the initrd host key
    # must exist when the bootloader is built (hosts/orin-nano/README.md).
    extra_args=()
    [ -n "$FRIGATE_KEY" ] && extra_args+=(--disk-encryption-keys /nix/persist/etc/crypt/frigate.key "$FRIGATE_KEY")
    [ -n "$KEYS_DIR" ] && extra_args+=(--extra-files "$KEYS_DIR")
    nix run github:nix-community/nixos-anywhere -- \
        --flake .#orin-nano \
        --build-on-remote \
        "${extra_args[@]}" \
        --phases kexec,disko,install,reboot \
        "$HOST"

[group("Provisioning")]
[confirm("💿 Install full orin-nano config skipping kexec? Use this when kexec fails (e.g. Jetson). Target must be reachable and disk not in active use.")]
orin-promote-nokexec host="root@orin-nano-bootstrap.local":
    #!/usr/bin/env bash
    set -euo pipefail
    HOST="{{host}}"
    HOST_ONLY="${HOST#*@}"

    if ! ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=yes "$HOST" true; then
        echo "❌ SSH host key verification failed for $HOST (or host unreachable)." >&2
        echo "   Compare the Orin console key against: ssh-keyscan $HOST_ONLY | ssh-keygen -lf -" >&2
        echo "   Once verified, add it to ~/.ssh/known_hosts and retry." >&2
        exit 1
    fi

    echo "🔨 Building and installing full orin-nano config (no kexec — skips RAM boot)..."
    nix run github:nix-community/nixos-anywhere -- \
        --flake .#orin-nano \
        --build-on-remote \
        --phases disko,install,reboot \
        "$HOST"

[group("Fleet")]
deploy-edge:
    @echo "📡 Deploying to AI Edge (Orin + Raspberry Pi)..."
    env SSH_AUTH_SOCK="" colmena -f ./flake.nix apply --impure --on orin-nano,core-pi,hass-pi
    just deployment::push-cache --remote orin-nano core-pi hass-pi


[group("Fleet")]
[doc("Push built closure(s) to Attic cache. E.g. 'just deployment::push-cache core-pi' or 'just deployment::push-cache --remote orin-nano'")]
push-cache +args:
    #!/usr/bin/env bash
    # No `set -e`: best-effort cache warming, often the tail of a successful
    # deploy. Failures below are handled explicitly and only warn.
    set -uo pipefail

    # attic_push_token goes in a per-run tmpfs config, never ~/.config/attic.
    # nixos-nvme reads it from /run/secrets; elsewhere it's decrypted with the
    # YubiKey on the first push, so a run with nothing to push never asks.
    ATTIC_CFG=""
    ATTIC_BIN=""
    trap '[ -n "$ATTIC_CFG" ] && rm -rf "$ATTIC_CFG"' EXIT
    attic_ready() {
        [ -n "$ATTIC_CFG" ] && return 0
        local token
        if [ -r /run/secrets/attic_push_token ]; then
            token=$(cat /run/secrets/attic_push_token) || return 1
        else
            token=$(sops -d --extract '["attic_push_token"]' "{{KLEINBEM_SECRETS}}/nix/per-host/nixos-nvme.yaml") || return 1
        fi
        ATTIC_BIN=$(nix build nixpkgs#attic-client --no-link --print-out-paths)/bin/attic || return 1
        ATTIC_CFG=$(mktemp -d -p "${XDG_RUNTIME_DIR:-/tmp}") || return 1
        mkdir -p "$ATTIC_CFG/attic"
        (umask 077; printf 'default-server = "kleinbem"\n[servers.kleinbem]\nendpoint = "https://cache.kleinbem.dev/"\ntoken = "%s"\n' \
            "$token" >"$ATTIC_CFG/attic/config.toml")
    }

    # Attic is a sparse overlay: it should hold only paths no public cache has.
    # A path from a trusted upstream carries that cache's signature, so push
    # only closure members without one (--no-closure). Local check, no network.
    # Same key list as core.nix trusts and the atticd upstream filter uses.
    UPSTREAM_KEYS=$(nix eval --raw --file ./modules/nixos/keys.nix upstreamCacheKeyNames \
        --apply 'builtins.concatStringsSep " "' 2>/dev/null) || UPSTREAM_KEYS=""
    if [ -z "$UPSTREAM_KEYS" ]; then
        # An empty filter would push every upstream path into Attic.
        echo "⚠️  Could not read upstreamCacheKeyNames from modules/nixos/keys.nix; skipping push."
        exit 0
    fi
    push_filtered() {
        local root="$1" label="$2"
        local to_push
        # Emit each closure member whose narinfo has NO signature from an
        # upstream key. Locally-built paths (no sig at all) are pushed too, so
        # Attic is authoritative for exactly what this host runs.
        to_push=$(nix path-info -r --json "$root" 2>/dev/null | jq -r --arg keys "$UPSTREAM_KEYS" '
            ($keys | split(" ")) as $uk
            | to_entries[]
            | select((.value.signatures // []) | any(. as $s | $uk | any(. as $k | ($s | startswith($k + ":")))) | not)
            | .key' || true)
        if [ -z "$to_push" ]; then
            echo "  ✓ $label: nothing to push (fully covered upstream, or closure not realised locally)."
            return 0
        fi
        # Never upload the secrets repo (or anything shaped like it). Its
        # source once rode along in every closure via sops file references
        # and ended up in Attic; lib/secret-file.nix fixed the cause, this
        # stops a regression from leaking again.
        local leaked
        leaked=$(printf '%s\n' "$to_push" | while read -r p; do
            if [ -f "$p/.sops.yaml" ] || { [ -d "$p/initrd" ] && [ -d "$p/nix/per-host" ]; }; then echo "$p"; fi
        done)
        if [ -n "$leaked" ]; then
            echo "❌ $label: refusing to push to Attic, the closure contains the secrets repo:" >&2
            printf '     %s\n' $leaked >&2
            echo "   Find the reference with: nix why-depends $root <path>" >&2
            return 1
        fi
        if ! attic_ready; then
            echo "⚠️ Warning: no Attic push token (sops nixos-nvme.yaml: attic_push_token), skipped $label"
            return 0
        fi
        echo "  ☁️ $label: pushing $(printf '%s\n' "$to_push" | wc -l) non-upstream path(s) to Attic..."
        # XDG_CONFIG_HOME only for attic itself; nix keeps the user's nix.conf.
        printf '%s\n' "$to_push" | \
            XDG_CONFIG_HOME="$ATTIC_CFG" "$ATTIC_BIN" push --no-closure --stdin system -j 2 \
            || echo "⚠️ Warning: Failed to push $label to Attic"
    }

    IS_REMOTE=0
    HOSTS=()
    for arg in {{args}}; do
        if [ "$arg" = "--remote" ]; then
            IS_REMOTE=1
        else
            HOSTS+=("$arg")
        fi
    done
    
    if [ ${#HOSTS[@]} -eq 0 ]; then
        echo "Usage: push-cache [--remote] <host...>"
        exit 1
    fi

    for h in "${HOSTS[@]}"; do
        if [ "$h" = "all" ]; then
            echo "☁️ Pushing all Colmena nodes to Attic cache..."
            HOSTLIST=$(env SSH_AUTH_SOCK="" colmena -f ./flake.nix eval -E '{ nodes, ... }: builtins.attrNames nodes' 2>/dev/null | tail -n1 | jq -r '.[]' || true)
            [ -z "$HOSTLIST" ] && { echo "⚠️ Warning: could not enumerate Colmena nodes — skipping."; continue; }
            for node in $HOSTLIST; do
                echo "  Pushing $node..."
                OUT_PATH=$(nix build .#nixosConfigurations.$node.config.system.build.toplevel --impure --no-link --print-out-paths 2>/dev/null || true)
                [ -n "$OUT_PATH" ] && push_filtered "$OUT_PATH" "$node" || echo "  ⚠️ Warning: skipped $node (no closure path)"
            done
        else
            echo "☁️ Pushing $h to Attic cache..."
            target_is_remote=$IS_REMOTE
            if [ "$target_is_remote" -eq 0 ] && [ -z "${GITHUB_ACTIONS:-}" ] && [ "$h" != "$(hostname)" ]; then
                target_is_remote=1
            fi

            OUT_PATH=""
            if [ "$target_is_remote" -eq 1 ]; then
                # On remote deploy, get the actual active toplevel from the target host
                OUT_PATH=$(ssh -o BatchMode=yes -o ConnectTimeout=5 "$h" "readlink -f /run/current-system" 2>/dev/null || true)
            fi
            if [ -z "$OUT_PATH" ]; then
                OUT_PATH=$(nix eval .#nixosConfigurations.$h.config.system.build.toplevel --impure --raw 2>/dev/null || true)
            fi
            if [ -z "$OUT_PATH" ]; then
                echo "⚠️ Warning: Could not evaluate closure path for $h"
                continue
            fi
            
            if [ "$target_is_remote" -eq 1 ]; then
                echo "  Fetching closure from remote $h (nix copy)..."
                nix copy --no-check-sigs --from "ssh://$h" "$OUT_PATH" || echo "⚠️ Warning: Failed to fetch closure from $h"
            else
                # Ensure it is realized locally if not remote
                nix build .#nixosConfigurations.$h.config.system.build.toplevel --impure --no-link >/dev/null 2>&1 || true
            fi

            push_filtered "$OUT_PATH" "$h"
        fi
    done
    echo "✅ Cache push complete."

# Note: SSH-based diagnostic recipes (ping/tegrastats/logs/shell) live in
# `orin.just` alongside the on-device ones. Run `just --list orin` to see them.

[group("Provisioning")]
[confirm("🟢 Install minimal NixOS bootstrap onto USB SSD for Orin Nano? This is destructive.")]
orin-install-bootstrap device="/dev/sdb":
    #!/usr/bin/env bash
    set -euo pipefail
    source .just/lib/provision-common.sh

    pc_sudo_keepalive
    pc_require_block_device "{{device}}"
    pc_assert_safe_target "{{device}}"
    echo "🔍 Ensuring clean state before install..."
    sudo umount -R /mnt/orin-bootstrap 2>/dev/null || true
    sudo vgchange -an vg_orin 2>/dev/null || true
    while IFS= read -r kname; do
        for holder in "/sys/class/block/${kname}/holders/"*; do
            [ -e "$holder" ] && sudo cryptsetup close "$(basename "$(readlink "$holder")")" 2>/dev/null || true
        done
    done < <(lsblk -nrpo KNAME,TYPE {{quote(device)}} 2>/dev/null | awk '$2 == "disk" || $2 == "part" { print $1 }')
    sudo cryptsetup close orin_crypt 2>/dev/null || true
    echo "💿 Wiping {{device}}..."
    # Enumerate actual child partitions via lsblk (avoiding ${device}* matching /dev/sdaa for /dev/sda).
    while IFS= read -r part; do
        [ -b "$part" ] && sudo wipefs -a "$part" 2>/dev/null || true
    done < <(lsblk -nrpo NAME,TYPE {{quote(device)}} 2>/dev/null | awk '$2 == "part" { print $1 }')
    sudo dd if=/dev/zero of={{quote(device)}} bs=1M count=1200 status=none
    sudo wipefs -a {{quote(device)}} 2>/dev/null || true
    sudo partprobe {{quote(device)}} 2>/dev/null || true
    echo "🗂️  Partitioning and formatting via disko..."
    sudo nix run github:nix-community/disko -- --mode destroy,format,mount --argstr device {{device}} --root-mountpoint /mnt/orin-bootstrap ./hosts/orin-nano-bootstrap/disko.nix
    echo "🔨 Building aarch64 closure (sandbox disabled for QEMU JIT, skipping offline remote builder)..."
    # nixos-install does not forward --option to its internal nix build, so we pre-build here
    # where sandbox=false and builders="" are honoured, then hand the result to --system.
    nix build .#nixosConfigurations.orin-nano-bootstrap.config.system.build.toplevel \
        --option sandbox false \
        --option builders "" \
        {{OVERRIDES}} \
        --out-link /tmp/orin-bootstrap-system
    echo "🏗️  Installing bootstrap NixOS closure (skipping bootloader — installed manually below)..."
    # --no-bootloader: nixos-install's bootloader step chroots into aarch64 binaries via QEMU,
    # but QEMU's uname() returns x86_64, causing bootctl to bail with exit 255.
    # All bootloader files are just static copies; we do them from the host side instead.
    sudo nixos-install --root /mnt/orin-bootstrap --system "$(readlink /tmp/orin-bootstrap-system)" --no-root-passwd --no-bootloader

    echo "💾 Installing systemd-boot to ESP (host-side, no aarch64 execution required)..."
    SYSTEM="$(readlink /tmp/orin-bootstrap-system)"
    ESP="/mnt/orin-bootstrap/boot"

    BOOT_EFI="$(find /mnt/orin-bootstrap/nix/store -maxdepth 6 -name "systemd-bootaa64.efi" 2>/dev/null | head -1)"
    [ -n "$BOOT_EFI" ] || { echo "❌ systemd-bootaa64.efi not found in store" >&2; exit 1; }

    KERNEL_SRC="$(realpath "${SYSTEM}/kernel")"
    INITRD_SRC="$(realpath "${SYSTEM}/initrd")"
    KERNEL_PARAMS="$(cat "${SYSTEM}/kernel-params")"
    SYS_STORE_PATH="/nix/store/$(basename "${SYSTEM}")"

    sudo mkdir -p "${ESP}/EFI/systemd" "${ESP}/EFI/BOOT" "${ESP}/EFI/nixos" "${ESP}/loader/entries"
    sudo cp "${BOOT_EFI}" "${ESP}/EFI/systemd/systemd-bootaa64.efi"
    sudo cp "${BOOT_EFI}" "${ESP}/EFI/BOOT/BOOTAA64.EFI"
    sudo cp "${KERNEL_SRC}" "${ESP}/EFI/nixos/kernel"
    sudo cp "${INITRD_SRC}" "${ESP}/EFI/nixos/initrd"

    printf 'timeout 5\ndefault nixos-1.conf\neditor no\n' | sudo tee "${ESP}/loader/loader.conf" > /dev/null

    ENTRY="$(mktemp)"
    printf 'title NixOS Bootstrap\nlinux /EFI/nixos/kernel\ninitrd /EFI/nixos/initrd\noptions init=%s/init %s\n' \
        "${SYS_STORE_PATH}" "${KERNEL_PARAMS}" > "${ENTRY}"
    sudo cp "${ENTRY}" "${ESP}/loader/entries/nixos-1.conf"
    rm "${ENTRY}"

    rm -f /tmp/orin-bootstrap-system
    echo "🔌 Cleaning up..."
    sudo umount -R /mnt/orin-bootstrap || true
    echo "✅ Bootstrap done! Plug the SSD into the Orin, boot it, then run: just deployment::orin-promote"

[group("Provisioning")]
[confirm("💿 WIPE the USB SSD and install NixOS for Orin Nano? This is destructive. A random LUKS passphrase will be generated and printed at the end for you to save.")]
[doc("Wipes the USB SSD, generates a random LUKS passphrase + Tang JWE, formats with disko, provisions host keys + sops, builds and installs the closure + initrd secrets, and binds LUKS to Tang.")]
orin-install-usb device="/dev/sdb":
    #!/usr/bin/env bash
    set -euo pipefail
    source .just/lib/provision-common.sh

    DEV="{{device}}"; MNT="/mnt/orin"; CRYPT="orin_crypt"; VG="vg_orin"
    pc_sudo_keepalive
    pc_require_block_device "$DEV"
    pc_assert_safe_target "$DEV"
    # jetpack/l4t + the tegra kernel are large and not always in Attic; allow those
    # to build locally but still catch an unexpected miss (PC_ALLOW_BUILD=1 skips).
    # Dry-run WITH the overrides so it evaluates the closure we actually build.
    pc_cache_preflight orin-nano 'l4t-.*|.*-tegra.*|.*-jetson.*|.*[Oo]rin.*' {{OVERRIDES}}

    # Random 14-char alnum fallback passphrase; Tang (below) is the real unlock.
    # Not stored anywhere: save it from the printed output. See
    # mac-mini-install-usb for why this avoids `tr | head -c`.
    RAW_ENTROPY="$(head -c 256 /dev/urandom | tr -dc 'A-Za-z0-9')"
    if [ "${#RAW_ENTROPY}" -lt 14 ]; then
        echo "❌ Only got ${#RAW_ENTROPY} alnum chars from 256 random bytes (need 14) — vanishingly unlikely, just retry."
        exit 1
    fi
    PASSPHRASE="${RAW_ENTROPY:0:14}"
    PASS_FILE="$(mktemp)"
    chmod 600 "$PASS_FILE"
    printf '%s' "$PASSPHRASE" > "$PASS_FILE"
    cleanup_passfile() { shred -u "$PASS_FILE" 2>/dev/null || rm -f "$PASS_FILE"; }
    trap cleanup_passfile EXIT

    _run_disko() {
        sudo nix run github:nix-community/disko -- \
            --mode destroy,format,mount \
            --argstr device "$DEV" --arg secondDiskDevice null \
            --argstr passwordFile "$PASS_FILE" \
            --root-mountpoint "$MNT" ./hosts/orin-nano/disko.nix
    }

    echo "🔍 Ensuring clean state before install..."
    pc_cleanup "$MNT" "$DEV" "$CRYPT" "$VG"
    pc_wipe "$DEV" 1200

    # Generate the Tang JWE BEFORE formatting/building, using the passphrase we
    # just chose — otherwise the initrd embeds a stale cryptroot_orin-nano.jwe
    # and unattended Tang unlock fails on first boot. git add makes it visible
    # to the git+file:// override in {{OVERRIDES}}.
    echo "🔑 Generating Tang JWE with the new passphrase..."
    LUKS_PASSPHRASE="$PASSPHRASE" ./scripts/generate-jwe.sh orin-nano
    git -C "{{KLEINBEM_SECRETS}}" add initrd/cryptroot_orin-nano.jwe

    # disko can fail on USB-NVMe enclosures two recoverable ways: (1) a 0-sector
    # dm-crypt when the --persistent luksOpen writeback races UAS re-enumeration;
    # (2) a stale /dev/vg_orin node from a prior auto-activation. Clean + one retry.
    if ! _run_disko; then
        crypt_size=$(sudo blockdev --getsize64 /dev/mapper/orin_crypt 2>/dev/null || echo 0)
        if [ "$crypt_size" = "0" ]; then
            echo "🔄 disko failed: 0-sector dm-crypt (USB re-enumeration race)."
        elif [ -d /dev/vg_orin ] && ! sudo vgdisplay vg_orin >/dev/null 2>&1; then
            echo "🔄 disko failed: stale /dev/vg_orin node (udev leftover)."
        else
            echo "❌ disko failed for an unrecognized reason (orin_crypt size: ${crypt_size}). Aborting."; exit 1
        fi
        echo "🔄 Retrying disko from scratch..."
        pc_cleanup "$MNT" "$DEV" "$CRYPT" "$VG"; pc_wipe "$DEV" 1200
        if ! _run_disko; then
            echo "❌ disko failed again — manual intervention needed."
            echo "   Try: sudo cryptsetup close orin_crypt; sudo rm -rf /dev/vg_orin; sudo udevadm settle"; exit 1
        fi
    fi

    # Guard: /mnt/orin/boot MUST be the target's ESP, not the workstation's.
    pc_assert_esp_on_target "$MNT" "$DEV"

    # Host identity + age key BEFORE the build so the installed closure embeds
    # the re-encrypted secrets and the new JWE in one pass.
    AGE_PUB="$(pc_host_identity "$MNT" orin-nano)"
    echo "📋 orin-nano age public key: ${AGE_PUB}"
    pc_sops_add_and_reencrypt "$AGE_PUB" orin-nano
    git -C "{{KLEINBEM_SECRETS}}" add -u

    SYSTEM="$(pc_build_toplevel orin-nano {{OVERRIDES}})"
    [ -n "$SYSTEM" ] && [ -e "$SYSTEM" ] || { echo "❌ orin-nano closure build failed."; exit 1; }
    pc_install_closure "$MNT" "$SYSTEM"

    echo "💾 Installing systemd-boot to the ESP (host-side; bootctl can't run under QEMU)..."
    pc_assert_esp_on_target "$MNT" "$DEV"   # re-verify right before writing
    ESP="$MNT/boot"
    BOOT_EFI="$(find "$MNT/nix/store" -maxdepth 6 -name systemd-bootaa64.efi 2>/dev/null | head -1)"
    [ -n "$BOOT_EFI" ] || { echo "❌ systemd-bootaa64.efi not found in store" >&2; exit 1; }
    KERNEL_SRC="$(realpath "${SYSTEM}/kernel")"
    INITRD_SRC="$(realpath "${SYSTEM}/initrd")"
    KERNEL_PARAMS="$(cat "${SYSTEM}/kernel-params")"
    SYS_STORE_PATH="/nix/store/$(basename "${SYSTEM}")"
    sudo mkdir -p "${ESP}/EFI/systemd" "${ESP}/EFI/BOOT" "${ESP}/EFI/nixos" "${ESP}/loader/entries"
    sudo cp "${BOOT_EFI}" "${ESP}/EFI/systemd/systemd-bootaa64.efi"
    sudo cp "${BOOT_EFI}" "${ESP}/EFI/BOOT/BOOTAA64.EFI"
    sudo cp "${KERNEL_SRC}" "${ESP}/EFI/nixos/kernel"
    sudo cp "${INITRD_SRC}" "${ESP}/EFI/nixos/initrd"
    # CRITICAL: embed boot.initrd.secrets (clevis JWE + initrd-sshd host key) into
    # the ESP initrd. nixos-install --no-bootloader skipped this; without it the
    # first boot fails copy-secrets + sshd and drops to EMERGENCY MODE.
    pc_append_initrd_secrets orin-nano "${ESP}/EFI/nixos/initrd" {{OVERRIDES}}
    printf 'timeout 5\ndefault nixos-1.conf\neditor no\n' | sudo tee "${ESP}/loader/loader.conf" > /dev/null
    ENTRY="$(mktemp)"
    printf 'title NixOS\nlinux /EFI/nixos/kernel\ninitrd /EFI/nixos/initrd\noptions init=%s/init %s\n' \
        "${SYS_STORE_PATH}" "${KERNEL_PARAMS}" > "${ENTRY}"
    sudo cp "${ENTRY}" "${ESP}/loader/entries/nixos-1.conf"; rm "${ENTRY}"
    rm -f /tmp/orin-nano-system

    pc_clevis_bind_tang "$CRYPT" "orin-nano" "$PASS_FILE"

    pc_teardown "$MNT" "$CRYPT" "$VG"
    echo ""
    echo "✅ Orin Nano SSD installation complete!"
    echo "   1. Commit secrets:           just jj::save-all 'feat: orin-nano install' kleinbem-secrets"
    echo "   2. Update the flake lock:    nix flake update kleinbem-secrets (from nix-config) and commit"
    echo "   3. Plug SSD into the Jetson, connect ethernet, and boot"
    echo ""
    echo "🔑 LUKS passphrase for orin-nano (save to Bitwarden now, then close this"
    echo "   terminal — it is NOT stored anywhere by this script):"
    echo ""
    echo "   ${PASSPHRASE}"
    echo ""

[group("Provisioning")]
[confirm("🔄 Re-install orin-nano config to an ALREADY-PROVISIONED SSD in the USB reader (NO wipe)? Mounts the existing LUKS/LVM, rebuilds, and refreshes the closure + bootloader.")]
[doc("Non-destructive in-place update of an installed Orin SSD. Mounts the existing disk via disko (prompts for the LUKS passphrase), rebuilds the closure with local overrides, reinstalls it, and re-writes systemd-boot host-side. Use after config changes (e.g. clevis/disko tweaks) without re-wiping or re-copying from scratch.")]
orin-update-usb device="/dev/sdb":
    #!/usr/bin/env bash
    set -euo pipefail
    source .just/lib/provision-common.sh

    # Prompt for sudo upfront and keep it alive in the background
    sudo -v
    while true; do sudo -n true; sleep 60; kill -0 "$$" || exit; done 2>/dev/null &

    pc_assert_safe_target "{{device}}"

    echo "🔓 Mounting existing SSD via disko (enter the Orin LUKS passphrase when prompted)..."
    sudo nix run github:nix-community/disko -- \
        --mode mount \
        --argstr device {{device}} \
        --arg secondDiskDevice null \
        --root-mountpoint /mnt/orin \
        ./hosts/orin-nano/disko.nix
    # The partlabels also exist on the workstation; never write to its disk.
    pc_assert_luks_on_target orin_crypt "{{device}}" /mnt/orin
    pc_assert_esp_on_target /mnt/orin "{{device}}"

    echo "🏗️ Building orin-nano closure..."
    nix build .#nixosConfigurations.orin-nano.config.system.build.toplevel \
        --option sandbox false \
        --option builders "" \
        {{OVERRIDES}} \
        --out-link /tmp/orin-system

    SYSTEM="$(readlink /tmp/orin-system)"
    ESP="/mnt/orin/boot"

    echo "💿 Installing closure (skipping bootloader — done host-side below)..."
    sudo nixos-install --root /mnt/orin --system "${SYSTEM}" --no-root-passwd --no-bootloader

    echo "💾 Installing systemd-boot to ESP (host-side, no aarch64 execution)..."
    BOOT_EFI="$(find /mnt/orin/nix/store -maxdepth 6 -name "systemd-bootaa64.efi" 2>/dev/null | head -1)"
    [ -n "$BOOT_EFI" ] || { echo "❌ systemd-bootaa64.efi not found in store" >&2; exit 1; }
    sudo mkdir -p "${ESP}/EFI/systemd" "${ESP}/EFI/BOOT" "${ESP}/EFI/nixos" "${ESP}/loader/entries"
    sudo cp "${BOOT_EFI}" "${ESP}/EFI/systemd/systemd-bootaa64.efi"
    sudo cp "${BOOT_EFI}" "${ESP}/EFI/BOOT/BOOTAA64.EFI"
    sudo cp "$(realpath "${SYSTEM}/kernel")" "${ESP}/EFI/nixos/kernel"
    sudo cp "$(realpath "${SYSTEM}/initrd")" "${ESP}/EFI/nixos/initrd"
    # CRITICAL: embed boot.initrd.secrets or the boot drops to emergency mode.
    pc_append_initrd_secrets orin-nano "${ESP}/EFI/nixos/initrd" {{OVERRIDES}}
    printf 'timeout 5\ndefault nixos-1.conf\neditor no\n' | sudo tee "${ESP}/loader/loader.conf" > /dev/null
    ENTRY="$(mktemp)"
    printf 'title NixOS\nlinux /EFI/nixos/kernel\ninitrd /EFI/nixos/initrd\noptions init=%s/init %s\n' \
        "/nix/store/$(basename "${SYSTEM}")" "$(cat "${SYSTEM}/kernel-params")" > "${ENTRY}"
    sudo cp "${ENTRY}" "${ESP}/loader/entries/nixos-1.conf"
    rm "${ENTRY}"
    rm -f /tmp/orin-system

    pc_teardown /mnt/orin orin_crypt vg_orin
    echo "✅ In-place update complete — put the SSD in the Orin, plug in ethernet, and boot."


[group("Provisioning")]
[doc("(Re)bind a host's Tang-wrapped LUKS passphrase (kleinbem-secrets/initrd/cryptroot_<host>.jwe) to every other host's Tang server from inventory.nix. Re-wraps the current JWE content when it still decrypts; otherwise, or with --new-passphrase, prompts for the LUKS passphrase.")]
generate-jwe host *flags:
    @bash scripts/generate-jwe.sh {{host}} {{flags}}

[group("Provisioning")]
[doc("Check every host's Tang JWE is bound to exactly the servers inventory.nix asks for (reads headers only).")]
tang-check:
    @bash scripts/check-tang-bindings.sh

[group("Provisioning")]
[confirm("💿 WIPE the USB-attached SSD and install NixOS for mac-mini? This is destructive. A random LUKS passphrase will be generated and printed at the end for you to save.")]
[doc("mac-mini has ZERO physical peripherals (no keyboard/screen, ever). Fully non-interactive: generates a random passphrase, formats, builds, and Tang-binds in one pass — no generate-jwe.sh/mac-mini-update-usb dance needed. See the final output for what's still manual (NetBird cleanup, physically plugging in the SSD, saving the passphrase).")]
mac-mini-install-usb device:
    #!/usr/bin/env bash
    set -euo pipefail
    source .just/lib/provision-common.sh

    DEV="{{device}}"; MNT="/mnt/mac-mini"; CRYPT="mac_mini_crypt"
    pc_sudo_keepalive
    pc_require_block_device "$DEV"
    pc_assert_safe_target "$DEV"
    # No cache pre-flight: mac-mini is x86_64 like this workstation, so a
    # local build is native and fast, not the emulated build it guards against.

    # Random 14-char alnum passphrase (~83 bits): Tang does normal unlocks, and
    # this is short enough to type over initrd SSH if Tang is down. The script
    # never stores it; save it from the printed output.
    # Not `tr | head -c 14`: head closing the pipe SIGPIPEs tr, and pipefail
    # aborts the recipe. Read a fixed amount and slice in bash instead.
    RAW_ENTROPY="$(head -c 256 /dev/urandom | tr -dc 'A-Za-z0-9')"
    if [ "${#RAW_ENTROPY}" -lt 14 ]; then
      echo "❌ Only got ${#RAW_ENTROPY} alnum chars from 256 random bytes (need 14) — vanishingly unlikely, just retry."
      exit 1
    fi
    PASSPHRASE="${RAW_ENTROPY:0:14}"
    PASS_FILE="$(mktemp)"
    chmod 600 "$PASS_FILE"
    printf '%s' "$PASSPHRASE" > "$PASS_FILE"
    # Shred the temp file on every exit path, Ctrl-C included.
    cleanup_passfile() { shred -u "$PASS_FILE" 2>/dev/null || rm -f "$PASS_FILE"; }
    trap cleanup_passfile EXIT

    echo "🔍 Ensuring clean state before install..."
    pc_cleanup "$MNT" "$DEV" "$CRYPT" ""
    pc_wipe "$DEV" 100

    # The passphrase is known, so the Tang JWE can be made before formatting.
    # git add makes it visible to the git+file:// override in {{OVERRIDES}}
    # (flakes only see tracked files); jj::save-all commits it later.
    echo "🔑 Generating Tang JWE with the new passphrase..."
    LUKS_PASSPHRASE="$PASSPHRASE" ./scripts/generate-jwe.sh mac-mini
    git -C "{{KLEINBEM_SECRETS}}" add initrd/cryptroot_mac-mini.jwe

    echo "💽 Formatting via disko (non-interactive — passphrase generated above)..."
    sudo nix run github:nix-community/disko -- \
        --mode destroy,format,mount \
        --argstr device "$DEV" \
        --argstr passwordFile "$PASS_FILE" \
        --root-mountpoint "$MNT" ./hosts/mac-mini/disko.nix

    # Guard: /mnt/mac-mini/boot MUST be the target's ESP, not the workstation's.
    pc_assert_esp_on_target "$MNT" "$DEV"

    # Host key + age re-encryption MUST come before the build: otherwise the
    # installed closure carries secrets the new host key can't decrypt, and
    # nothing needing a secret (e.g. NetBird) works after first boot.
    AGE_PUB="$(pc_host_identity "$MNT" mac-mini)"
    echo "📋 mac-mini age public key: ${AGE_PUB}"
    pc_sops_add_and_reencrypt "$AGE_PUB" mac-mini
    # Stage whatever the re-encryption touched (.sops.yaml and any file with
    # the mac_mini recipient) so the git+file:// override sees it.
    git -C "{{KLEINBEM_SECRETS}}" add -u

    # Clevis is gated on the JWE existing, which it now does, so one build
    # comes out clevis-enabled with the rotated secrets.
    SYSTEM="$(pc_build_toplevel mac-mini {{OVERRIDES}})"
    [ -n "$SYSTEM" ] && [ -e "$SYSTEM" ] || { echo "❌ mac-mini closure build failed."; exit 1; }
    pc_install_closure "$MNT" "$SYSTEM"

    echo "💾 Installing systemd-boot to the ESP (host-side; writing NVRAM boot vars here would register against THIS workstation's EFI, not mac-mini's)..."
    pc_assert_esp_on_target "$MNT" "$DEV"   # re-verify right before writing
    ESP="$MNT/boot"
    BOOT_EFI="$(find "$MNT/nix/store" -maxdepth 6 -name systemd-bootx64.efi 2>/dev/null | head -1)"
    [ -n "$BOOT_EFI" ] || { echo "❌ systemd-bootx64.efi not found in store" >&2; exit 1; }
    KERNEL_SRC="$(realpath "${SYSTEM}/kernel")"
    INITRD_SRC="$(realpath "${SYSTEM}/initrd")"
    KERNEL_PARAMS="$(cat "${SYSTEM}/kernel-params")"
    SYS_STORE_PATH="/nix/store/$(basename "${SYSTEM}")"
    sudo mkdir -p "${ESP}/EFI/systemd" "${ESP}/EFI/BOOT" "${ESP}/EFI/nixos" "${ESP}/loader/entries"
    sudo cp "${BOOT_EFI}" "${ESP}/EFI/systemd/systemd-bootx64.efi"
    sudo cp "${BOOT_EFI}" "${ESP}/EFI/BOOT/BOOTX64.EFI"
    sudo cp "${KERNEL_SRC}" "${ESP}/EFI/nixos/kernel"
    sudo cp "${INITRD_SRC}" "${ESP}/EFI/nixos/initrd"
    # CRITICAL: embed boot.initrd.secrets (initrd-sshd host key + clevis JWE),
    # which --no-bootloader skipped. Without them first boot drops to emergency
    # mode, unrecoverable on a box with no keyboard.
    pc_append_initrd_secrets mac-mini "${ESP}/EFI/nixos/initrd" {{OVERRIDES}}
    printf 'timeout 5\ndefault nixos-1.conf\neditor no\n' | sudo tee "${ESP}/loader/loader.conf" > /dev/null
    ENTRY="$(mktemp)"
    printf 'title NixOS\nlinux /EFI/nixos/kernel\ninitrd /EFI/nixos/initrd\noptions init=%s/init %s\n' \
        "${SYS_STORE_PATH}" "${KERNEL_PARAMS}" > "${ENTRY}"
    sudo cp "${ENTRY}" "${ESP}/loader/entries/nixos-1.conf"; rm "${ENTRY}"
    rm -f /tmp/mac-mini-system

    pc_clevis_bind_tang "$CRYPT" "mac-mini" "$PASS_FILE"

    pc_teardown "$MNT" "$CRYPT"
    echo ""
    echo "✅ mac-mini SSD install complete (JWE generated, disk formatted, closure"
    echo "   built + installed, Tang-bound — all in this one pass). Remaining steps"
    echo "   are the ones that genuinely can't be scripted (secrets need a real"
    echo "   commit message, the disk needs a human hand to move it):"
    echo ""
    echo "   1. just jj::save-all 'feat: mac-mini reinstall' mac-mini kleinbem-secrets"
    echo "        (the JWE + rotated .sops.yaml/per-host+personas files were already"
    echo "        'git add'-ed above so the build could see them — this gives"
    echo "        them a proper commit through jj)"
    echo "   2. nix flake update kleinbem-secrets   (from nix-config's"
    echo "        root. THEN commit the flake.lock bump too — every OTHER deploy path, e.g. 'just"
    echo "        deployment::deploy mac-mini' later, builds against this pin,"
    echo "        not the local kleinbem-secrets checkout this recipe pointed at"
    echo "        just now. Skipping this is exactly what caused a stale-secrets"
    echo "        deploy failure the first time this recipe's output was"
    echo "        followed, 2026-08-03.)"
    echo "   3. (cd ../nix/infra/netbird && just remove-peer mac-mini)   (clears"
    echo "        the OLD peer identity from the wiped host BEFORE it re-enrolls"
    echo "        under the same name; skip if this is a first-ever install, not"
    echo "        a reinstall. Standalone Justfile — run from its own dir, no"
    echo "        fleet-wide 'just in' passthrough for it)"
    echo "   4. THEN plug the SSD into the Mac Mini, connect ethernet, and boot"
    echo "   5. just deployment::mac-mini-verify   (once it's reachable over SSH —"
    echo "        confirms auto-unlock, static IP, NetBird, and GDM +"
    echo "        login-screen remote desktop all actually came up clean)"
    echo "   6. (cd ../nix/infra/netbird && just plan, then just apply)   new"
    echo "        peers land with zero access until promoted into"
    echo "        personal-devices — groups.tf already lists mac-mini by name,"
    echo "        so this just needs a real apply to take effect"
    echo ""
    echo "🔑 LUKS passphrase for mac-mini (save to Bitwarden now, then close this"
    echo "   terminal — it is NOT stored anywhere by this script):"
    echo ""
    echo "   ${PASSPHRASE}"
    echo ""

[group("Provisioning")]
[confirm("🔄 Re-install mac-mini config to an ALREADY-PROVISIONED SSD in the USB reader (NO wipe)? Mounts the existing LUKS, rebuilds, and refreshes the closure + bootloader.")]
[doc("Non-destructive in-place update. Also the required second step after generate-jwe.sh — see mac-mini-install-usb's final output.")]
mac-mini-update-usb device:
    #!/usr/bin/env bash
    set -euo pipefail
    source .just/lib/provision-common.sh

    sudo -v
    while true; do sudo -n true; sleep 60; kill -0 "$$" || exit; done 2>/dev/null &

    pc_assert_safe_target "{{device}}"

    echo "🔓 Mounting existing SSD via disko (enter the mac-mini LUKS passphrase when prompted)..."
    sudo nix run github:nix-community/disko -- \
        --mode mount \
        --argstr device {{device}} \
        --root-mountpoint /mnt/mac-mini \
        ./hosts/mac-mini/disko.nix
    # The partlabels also exist on the workstation; never write to its disk.
    pc_assert_luks_on_target mac_mini_crypt "{{device}}" /mnt/mac-mini
    pc_assert_esp_on_target /mnt/mac-mini "{{device}}"

    echo "🏗️ Building mac-mini closure..."
    nix build .#nixosConfigurations.mac-mini.config.system.build.toplevel \
        --option sandbox false \
        --option builders "" \
        {{OVERRIDES}} \
        --out-link /tmp/mac-mini-system

    SYSTEM="$(readlink /tmp/mac-mini-system)"
    ESP="/mnt/mac-mini/boot"

    echo "💿 Installing closure (skipping bootloader — done host-side below)..."
    sudo nixos-install --root /mnt/mac-mini --system "${SYSTEM}" --no-root-passwd --no-bootloader

    echo "💾 Installing systemd-boot to ESP (host-side)..."
    BOOT_EFI="$(find /mnt/mac-mini/nix/store -maxdepth 6 -name "systemd-bootx64.efi" 2>/dev/null | head -1)"
    [ -n "$BOOT_EFI" ] || { echo "❌ systemd-bootx64.efi not found in store" >&2; exit 1; }
    sudo mkdir -p "${ESP}/EFI/systemd" "${ESP}/EFI/BOOT" "${ESP}/EFI/nixos" "${ESP}/loader/entries"
    sudo cp "${BOOT_EFI}" "${ESP}/EFI/systemd/systemd-bootx64.efi"
    sudo cp "${BOOT_EFI}" "${ESP}/EFI/BOOT/BOOTX64.EFI"
    sudo cp "$(realpath "${SYSTEM}/kernel")" "${ESP}/EFI/nixos/kernel"
    sudo cp "$(realpath "${SYSTEM}/initrd")" "${ESP}/EFI/nixos/initrd"
    # CRITICAL: embed boot.initrd.secrets or the boot drops to emergency mode.
    pc_append_initrd_secrets mac-mini "${ESP}/EFI/nixos/initrd" {{OVERRIDES}}
    printf 'timeout 5\ndefault nixos-1.conf\neditor no\n' | sudo tee "${ESP}/loader/loader.conf" > /dev/null
    ENTRY="$(mktemp)"
    printf 'title NixOS\nlinux /EFI/nixos/kernel\ninitrd /EFI/nixos/initrd\noptions init=%s/init %s\n' \
        "/nix/store/$(basename "${SYSTEM}")" "$(cat "${SYSTEM}/kernel-params")" > "${ENTRY}"
    sudo cp "${ENTRY}" "${ESP}/loader/entries/nixos-1.conf"
    rm "${ENTRY}"
    rm -f /tmp/mac-mini-system

    pc_teardown /mnt/mac-mini mac_mini_crypt
    echo "✅ In-place update complete — put the SSD in the Mac Mini, plug in ethernet, and boot."

[group("Provisioning")]
[doc("Post-boot sanity check after a mac-mini (re)install: SSH reachability, static IP, tg3 in the running kernel, NetBird mesh status, and GDM + GNOME Remote Desktop (login-screen RDP) services. Read-only — doesn't change anything.")]
mac-mini-verify ip="10.0.0.16":
    #!/usr/bin/env bash
    set -uo pipefail
    IP="{{ip}}"
    fail=0
    check() { echo -n "  $1... "; }
    ok() { echo "✅ $1"; }
    bad() { echo "❌ $1"; fail=1; }

    # The FIDO2 PIN must be asked on the terminal, and the ssh alias that
    # normally sets this doesn't apply in a recipe. Not BatchMode=yes: that
    # disables the PIN prompt and fails.
    export SSH_ASKPASS_REQUIRE=never

    # A reinstall gives mac-mini a new host key. Clear the stale known_hosts
    # entry only on that specific error, never on a generic failure.
    check "SSH reachable"
    sshErr="$(mktemp)"
    if ssh -o ConnectTimeout=15 "$IP" true 2>"$sshErr"; then
      ok "reachable"
    elif grep -q "REMOTE HOST IDENTIFICATION HAS CHANGED\|Host key verification failed" "$sshErr"; then
      echo "  (stale known_hosts entry for $IP — clearing and re-trusting the new key from this reinstall)"
      ssh-keygen -R "$IP" >/dev/null 2>&1
      if ssh -o StrictHostKeyChecking=accept-new -o ConnectTimeout=15 "$IP" true; then
        ok "reachable (re-trusted new host key)"
      else
        bad "still unreachable after re-trusting host key — stopping"
        rm -f "$sshErr"
        exit 1
      fi
    else
      cat "$sshErr" >&2
      bad "unreachable — stopping"
      rm -f "$sshErr"
      exit 1
    fi
    rm -f "$sshErr"

    check "auto-unlock (no physical passphrase needed to reach here)"
    ok "implied by SSH reachability — this host has no console fallback"

    check "static IP bound to enp2s0f0"
    if ssh "$IP" "ip -4 addr show enp2s0f0" 2>/dev/null | grep -q "$IP/"; then ok "$IP bound"; else bad "expected $IP not found on enp2s0f0"; fi

    check "tg3 loaded (initrd NIC driver made it into the running kernel too)"
    if ssh "$IP" "lsmod | grep -q '^tg3'" 2>/dev/null; then ok "tg3 loaded"; else bad "tg3 not loaded"; fi

    nb="$(ssh "$IP" "netbird status" 2>/dev/null || true)"
    check "NetBird management connection"
    if echo "$nb" | grep -q "Management: Connected"; then ok "connected"; else bad "not connected"; fi
    check "NetBird visible peers"
    if echo "$nb" | grep -qE "Peers count: [1-9]"; then ok "has visible peers"; else bad "0 peers — check groups.tf membership / default-policy closure"; fi

    check "GDM at login screen (no autologin — see hosts/mac-mini/default.nix for why)"
    if ssh "$IP" "systemctl is-active display-manager.service" 2>/dev/null | grep -q "^active$"; then ok "display-manager active"; else bad "display-manager not active"; fi

    check "gnome-remote-desktop.service (system, login-screen RDP)"
    if ssh "$IP" "systemctl is-active gnome-remote-desktop.service" 2>/dev/null | grep -q "^active$"; then ok "active"; else bad "not active"; fi

    check "RDP listening, but NOT firewall-exposed (SSH-tunnel-only by design)"
    listening="$(ssh "$IP" "ss -tlnp 2>/dev/null | grep -q ':3389 '" 2>/dev/null; echo $?)"
    # nftables backend; `nft list table` is NOPASSWD (security/sudo.nix readOnly).
    if ! fw="$(ssh "$IP" "sudo -n /run/current-system/sw/bin/nft list table inet nixos-fw" 2>/dev/null)"; then
      bad "could not read the nixos-fw nftables table"
    elif [ "$listening" != "0" ]; then
      bad "nothing listening on :3389"
    elif grep -qw 3389 <<<"$fw"; then
      bad "3389 is open in nixos-fw: $(grep -w 3389 <<<"$fw" | head -1 | xargs)"
    else
      ok "listening + no firewall rule (reach it via ssh -L 3389:localhost:3389 mac-mini)"
    fi

    echo ""
    if [ "$fail" = "0" ]; then echo "✅ All checks passed."; else echo "❌ Some checks failed — see above."; exit 1; fi

[doc("Wake mac-mini via a Wake-on-LAN magic packet, for the rare case it ends up suspended — idle-suspend is disabled + locked fleet-side (hosts/mac-mini/default.nix, programs.dconf.profiles.user, lockAll = true), so this shouldn't normally be needed. tg3 NIC confirms 'Supports Wake-on: g' / 'Wake-on: g' (magic packet is enabled), so the packet itself gets sent — but resume-from-sleep was observed NOT to restore network reachability on this specific hardware (2026-08-03: woke from sleep, stayed unreachable, only a full restart fixed it). Treat this as best-effort, not a reliable fix: if the box stays unreachable a minute or two after this, the box needs a physical power-cycle (hold the button) instead of waiting longer. Also NOT a substitute for physical power if the box has actually lost power (WoL only wakes from a soft sleep/off state, not a cold boot after a power loss).")]
[group("Provisioning")]
mac-mini-wake:
    #!/usr/bin/env bash
    set -euo pipefail
    # MAC of enp2s0f0 (mac-mini's onboard Broadcom NetXtreme), confirmed via
    # `ssh mac-mini ethtool enp2s0f0` — not otherwise recorded anywhere, so
    # pinned here rather than re-discovered by SSHing into a host that, by
    # definition, isn't reachable when you need this recipe.
    mac="3c:07:54:0b:7b:a0"
    broadcast="10.0.255.255" # matches the /16 subnet in hosts/mac-mini/default.nix
    echo "📡 Sending Wake-on-LAN magic packet to mac-mini ($mac via $broadcast)..."
    nix shell nixpkgs#wakeonlan --command wakeonlan -i "$broadcast" "$mac"
    echo "   Give it ~30-60s, then: just deployment::mac-mini-verify"
    echo "   Resume-from-sleep has been observed to NOT restore network reachability"
    echo "   on this hardware — if it's still unreachable after that, don't keep"
    echo "   waiting: physically power-cycle it instead (hold the button)."

[group("Provisioning")]
[confirm("💿 WIPE the USB-attached SSD and install NixOS for nasbook? This is destructive. A random LUKS passphrase will be generated and printed at the end; Tang auto-unlock (against nixos-nvme/hass-pi/orin-nano) is the primary boot-unlock path, with the recovery passphrase over initrd SSH or the HDMI/TTY console as fallback — no YubiKey/FIDO2 on this host.")]
[doc("Unlike the other headless hosts (mac-mini, hass-pi, core-pi), nasbook has no FIDO2 fallback — Tang/clevis auto-unlock in initrd is silent and primary, the recovery passphrase (over initrd SSH or physical console) is the fallback if Tang is unreachable. nasbook binds to the OTHER three tang servers, never itself — it can't serve itself an advertisement before it's unlocked, but there's no actual chicken-and-egg problem since the SSS pins list never included nasbook's own server anyway.")]
nasbook-install-usb device:
    #!/usr/bin/env bash
    set -euo pipefail
    source .just/lib/provision-common.sh

    DEV="{{device}}"; MNT="/mnt/nasbook"; CRYPT="nasbook_crypt"
    pc_sudo_keepalive
    pc_require_block_device "$DEV"
    pc_assert_safe_target "$DEV"
    # No cache pre-flight: nasbook is x86_64, same arch as this workstation
    # (native build, not an hours-long cross-arch emulation), and it's a
    # brand-new host with nothing in Attic yet anyway.

    # Random 14-char fallback passphrase; Tang (below) is the real unlock.
    # Not stored anywhere: save it from the printed output. See
    # mac-mini-install-usb for why this avoids `tr | head -c`.
    RAW_ENTROPY="$(head -c 256 /dev/urandom | tr -dc 'A-Za-z0-9')"
    if [ "${#RAW_ENTROPY}" -lt 14 ]; then
      echo "❌ Only got ${#RAW_ENTROPY} alnum chars from 256 random bytes (need 14) — vanishingly unlikely, just retry."
      exit 1
    fi
    PASSPHRASE="${RAW_ENTROPY:0:14}"
    PASS_FILE="$(mktemp)"
    chmod 600 "$PASS_FILE"
    printf '%s' "$PASSPHRASE" > "$PASS_FILE"
    cleanup_passfile() { shred -u "$PASS_FILE" 2>/dev/null || rm -f "$PASS_FILE"; }
    trap cleanup_passfile EXIT

    echo "🔍 Ensuring clean state before install..."
    pc_cleanup "$MNT" "$DEV" "$CRYPT" ""
    pc_wipe "$DEV" 100

    # Generate the Tang JWE BEFORE formatting, using the passphrase we just
    # chose — my.boot.clevis-initrd.enable (hosts/nasbook/default.nix) is
    # gated on this file existing, so the build below needs to see it.
    echo "🔑 Generating Tang JWE with the new passphrase..."
    LUKS_PASSPHRASE="$PASSPHRASE" ./scripts/generate-jwe.sh nasbook
    git -C "{{KLEINBEM_SECRETS}}" add initrd/cryptroot_nasbook.jwe

    echo "💽 Formatting via disko (non-interactive — passphrase generated above)..."
    sudo nix run github:nix-community/disko -- \
        --mode destroy,format,mount \
        --argstr device "$DEV" \
        --argstr passwordFile "$PASS_FILE" \
        --root-mountpoint "$MNT" ./hosts/nasbook/disko.nix

    # Guard: /mnt/nasbook/boot MUST be the target's ESP, not the workstation's.
    pc_assert_esp_on_target "$MNT" "$DEV"

    # Host identity + age key BEFORE the build — the build needs the fresh
    # age key to be a valid recipient of the secrets it decrypts at runtime.
    # See mac-mini-install-usb's comment for the mac-mini reinstall incident
    # this ordering avoids.
    AGE_PUB="$(pc_host_identity "$MNT" nasbook)"
    echo "📋 nasbook age public key: ${AGE_PUB}"
    pc_sops_add_and_reencrypt "$AGE_PUB" nasbook
    # {{OVERRIDES}} resolves inputs.kleinbem-secrets to this local checkout,
    # which only sees tracked/staged files — stage whatever the reencrypt touched.
    git -C "{{KLEINBEM_SECRETS}}" add -u

    SYSTEM="$(pc_build_toplevel nasbook {{OVERRIDES}})"
    [ -n "$SYSTEM" ] && [ -e "$SYSTEM" ] || { echo "❌ nasbook closure build failed."; exit 1; }
    pc_install_closure "$MNT" "$SYSTEM"

    echo "💾 Installing systemd-boot to the ESP (host-side; writing NVRAM boot vars here would register against THIS workstation's EFI, not nasbook's)..."
    pc_assert_esp_on_target "$MNT" "$DEV"   # re-verify right before writing
    ESP="$MNT/boot"
    BOOT_EFI="$(find "$MNT/nix/store" -maxdepth 6 -name systemd-bootx64.efi 2>/dev/null | head -1)"
    [ -n "$BOOT_EFI" ] || { echo "❌ systemd-bootx64.efi not found in store" >&2; exit 1; }
    KERNEL_SRC="$(realpath "${SYSTEM}/kernel")"
    INITRD_SRC="$(realpath "${SYSTEM}/initrd")"
    KERNEL_PARAMS="$(cat "${SYSTEM}/kernel-params")"
    SYS_STORE_PATH="/nix/store/$(basename "${SYSTEM}")"
    sudo mkdir -p "${ESP}/EFI/systemd" "${ESP}/EFI/BOOT" "${ESP}/EFI/nixos" "${ESP}/loader/entries"
    sudo cp "${BOOT_EFI}" "${ESP}/EFI/systemd/systemd-bootx64.efi"
    sudo cp "${BOOT_EFI}" "${ESP}/EFI/BOOT/BOOTX64.EFI"
    sudo cp "${KERNEL_SRC}" "${ESP}/EFI/nixos/kernel"
    sudo cp "${INITRD_SRC}" "${ESP}/EFI/nixos/initrd"
    # CRITICAL: embed boot.initrd.secrets (initrd-sshd host key, if any) or
    # the first boot fails copy-secrets/sshd and drops to emergency mode.
    pc_append_initrd_secrets nasbook "${ESP}/EFI/nixos/initrd" {{OVERRIDES}}
    printf 'timeout 5\ndefault nixos-1.conf\neditor no\n' | sudo tee "${ESP}/loader/loader.conf" > /dev/null
    ENTRY="$(mktemp)"
    printf 'title NixOS\nlinux /EFI/nixos/kernel\ninitrd /EFI/nixos/initrd\noptions init=%s/init %s\n' \
        "${SYS_STORE_PATH}" "${KERNEL_PARAMS}" > "${ENTRY}"
    sudo cp "${ENTRY}" "${ESP}/loader/entries/nixos-1.conf"; rm "${ENTRY}"
    rm -f /tmp/nasbook-system

    # No FIDO2 enrollment on nasbook (unlike the other headless hosts) —
    # Tang is the silent primary path, the recovery passphrase over initrd
    # SSH or the physical console is the fallback.
    pc_clevis_bind_tang "$CRYPT" "nasbook" "$PASS_FILE"

    pc_teardown "$MNT" "$CRYPT"

    echo ""
    echo "✅ nasbook SSD install complete. Remaining steps:"
    echo ""
    echo "   1. just jj::save-all 'feat: nasbook onboarding' nasbook kleinbem-secrets"
    echo "        (the rotated .sops.yaml/nix/shared.yaml were already 'git add'-ed"
    echo "        above so the build could see them — this gives them a real commit)"
    echo "   2. nix flake update kleinbem-secrets   (from nix-config's"
    echo "        root, THEN commit the flake.lock bump — every other deploy path"
    echo "        builds against this pin, not the local checkout this recipe used)"
    echo "   3. Physically move the SSD into the QNAP TBS-453A and boot it. It should"
    echo "        auto-unlock silently via Tang; use initrd SSH or the recovery"
    echo "        passphrase at the console only if that fails."
    echo "   4. Nothing to run once it is up: comin polls production and switches when"
    echo "        the lock bump from step 2 is built and promoted (requireCache: it"
    echo "        never compiles). Check with: ssh nasbook comin status"
    echo "   5. Once nasbook's own tang service is live, add its url and thumbprint"
    echo "        to inventory.nix \`tang\` and run just deployment::generate-jwe"
    echo "        for the other hosts, so they can use nasbook as a tang source too."
    echo ""
    echo "🔑 LUKS fallback passphrase for nasbook (save to Bitwarden now, then close"
    echo "   this terminal — it is NOT stored anywhere by this script; only needed"
    echo "   if Tang is unreachable at boot):"
    echo ""
    echo "   ${PASSPHRASE}"
    echo ""

[group("Provisioning")]
[confirm("🔄 Re-install nasbook config to an ALREADY-PROVISIONED SSD in the USB reader (NO wipe)? Mounts the existing LUKS, rebuilds, and refreshes the closure + bootloader.")]
[doc("Non-destructive in-place update. Prompts for the saved passphrase (no FIDO2 on this host).")]
nasbook-update-usb device:
    #!/usr/bin/env bash
    set -euo pipefail
    source .just/lib/provision-common.sh

    sudo -v
    while true; do sudo -n true; sleep 60; kill -0 "$$" || exit; done 2>/dev/null &

    pc_assert_safe_target "{{device}}"

    echo "🔓 Mounting existing SSD via disko (enter the nasbook LUKS passphrase when prompted)..."
    sudo nix run github:nix-community/disko -- \
        --mode mount \
        --argstr device {{device}} \
        --root-mountpoint /mnt/nasbook \
        ./hosts/nasbook/disko.nix
    # The partlabels also exist on the workstation; never write to its disk.
    pc_assert_luks_on_target nasbook_crypt "{{device}}" /mnt/nasbook
    pc_assert_esp_on_target /mnt/nasbook "{{device}}"

    echo "🏗️ Building nasbook closure..."
    nix build .#nixosConfigurations.nasbook.config.system.build.toplevel \
        --option sandbox false \
        --option builders "" \
        {{OVERRIDES}} \
        --out-link /tmp/nasbook-system

    SYSTEM="$(readlink /tmp/nasbook-system)"
    ESP="/mnt/nasbook/boot"

    echo "💿 Installing closure (skipping bootloader — done host-side below)..."
    sudo nixos-install --root /mnt/nasbook --system "${SYSTEM}" --no-root-passwd --no-bootloader

    echo "💾 Installing systemd-boot to ESP (host-side)..."
    BOOT_EFI="$(find /mnt/nasbook/nix/store -maxdepth 6 -name "systemd-bootx64.efi" 2>/dev/null | head -1)"
    [ -n "$BOOT_EFI" ] || { echo "❌ systemd-bootx64.efi not found in store" >&2; exit 1; }
    sudo mkdir -p "${ESP}/EFI/systemd" "${ESP}/EFI/BOOT" "${ESP}/EFI/nixos" "${ESP}/loader/entries"
    sudo cp "${BOOT_EFI}" "${ESP}/EFI/systemd/systemd-bootx64.efi"
    sudo cp "${BOOT_EFI}" "${ESP}/EFI/BOOT/BOOTX64.EFI"
    sudo cp "$(realpath "${SYSTEM}/kernel")" "${ESP}/EFI/nixos/kernel"
    sudo cp "$(realpath "${SYSTEM}/initrd")" "${ESP}/EFI/nixos/initrd"
    pc_append_initrd_secrets nasbook "${ESP}/EFI/nixos/initrd" {{OVERRIDES}}
    printf 'timeout 5\ndefault nixos-1.conf\neditor no\n' | sudo tee "${ESP}/loader/loader.conf" > /dev/null
    ENTRY="$(mktemp)"
    printf 'title NixOS\nlinux /EFI/nixos/kernel\ninitrd /EFI/nixos/initrd\noptions init=%s/init %s\n' \
        "/nix/store/$(basename "${SYSTEM}")" "$(cat "${SYSTEM}/kernel-params")" > "${ENTRY}"
    sudo cp "${ENTRY}" "${ESP}/loader/entries/nixos-1.conf"
    rm "${ENTRY}"
    rm -f /tmp/nasbook-system

    pc_teardown /mnt/nasbook nasbook_crypt
    echo "✅ In-place update complete — put the SSD back in the QNAP and boot."

[group("Provisioning")]
[confirm("💿 WIPE the USB SSD and install NixOS for a Pi? This is destructive.")]
pi-install-usb host device="/dev/sdc":
    #!/usr/bin/env bash
    set -euo pipefail
    source .just/lib/provision-common.sh

    if [[ "{{host}}" != "core-pi" && "{{host}}" != "hass-pi" ]]; then
        echo "❌ Invalid host: {{host}}. Must be core-pi or hass-pi."; exit 1
    fi
    DEV="{{device}}"; HOST="{{host}}"; MNT="/mnt/{{host}}"
    # Must match the host's luksVolumeName (passed to rpi5-disko.nix as luksName).
    CRYPT="{{host}}"; CRYPT="${CRYPT%-pi}_crypt"
    # Both Pis share one layout; check it before anything is wiped.
    LAYOUT="./modules/nixos/rpi5-disko.nix"
    [ -f "$LAYOUT" ] || { echo "❌ Disk layout $LAYOUT not found. Run from the nix-config root."; exit 1; }

    pc_sudo_keepalive

    echo "🔄 Syncing with origin so closure hashes match the CI cache..."
    if [ -f "{{META}}/nix/justfile" ]; then just -f "{{META}}/nix/justfile" jj::pull-all; elif [ -f "{{META}}/justfile" ]; then just -f "{{META}}/justfile" jj::pull-all; fi

    pc_require_block_device "$DEV"
    pc_assert_safe_target "$DEV"
    pc_cache_preflight "$HOST" 'linux-rpi.*-modules'

    pc_cleanup "$MNT" "$DEV" "$CRYPT" ""
    pc_assert_luks_on_target "$CRYPT" "$DEV"
    pc_wipe "$DEV" 100

    echo "💿 Formatting via disko (will prompt for a NEW LUKS passphrase)..."
    sudo nix run github:nix-community/disko -- \
        --mode destroy,format,mount \
        --argstr device "$DEV" \
        --argstr luksName "$CRYPT" \
        --root-mountpoint "$MNT" "$LAYOUT"

    # Guard: the mapping and <mnt>/boot MUST be on the target disk, not the workstation's.
    pc_assert_luks_on_target "$CRYPT" "$DEV" "$MNT"
    pc_assert_esp_on_target "$MNT" "$DEV"

    SYSTEM="$(pc_build_toplevel "$HOST")"
    [ -n "$SYSTEM" ] && [ -e "$SYSTEM" ] || { echo "❌ $HOST closure build failed."; exit 1; }
    pc_install_closure "$MNT" "$SYSTEM"

    echo "💾 Installing Pi 5 firmware config to ESP (direct kernel boot)..."
    pc_assert_esp_on_target "$MNT" "$DEV"   # re-verify right before writing
    ESP="$MNT/boot"
    sudo mkdir -p "${ESP}/nixos"
    KERNEL="$(realpath "${SYSTEM}/kernel")"
    INITRD="$(realpath "${SYSTEM}/initrd")"
    DTBS="$(realpath "${SYSTEM}/dtbs")"
    K_DEST="nixos/$(basename "$KERNEL")"
    I_DEST="nixos/$(basename "$INITRD")"
    D_DEST="nixos/$(basename "$DTBS")-bcm2712-rpi-5-b.dtb"
    sudo cp -fL "$KERNEL" "${ESP}/$K_DEST"
    sudo cp -fL "$INITRD" "${ESP}/$I_DEST"
    sudo cp -fL "$DTBS/broadcom/bcm2712-rpi-5-b.dtb" "${ESP}/$D_DEST"
    # CRITICAL: embed boot.initrd.secrets (clevis JWE, initrd-sshd key) or the
    # first boot fails copy-secrets/sshd and drops to emergency mode.
    pc_append_initrd_secrets "$HOST" "${ESP}/$I_DEST"
    PARAMS="$(cat "${SYSTEM}/kernel-params")"
    echo "init=${SYSTEM}/init $PARAMS" | sudo tee "${ESP}/cmdline.txt" > /dev/null
    printf "[all]\nkernel=%s\ninitramfs %s followkernel\ncmdline=cmdline.txt\narm_64bit=1\nupstream_kernel=1\ndevice_tree=%s\ndtparam=pciex1_gen=3\ndisable_splash=1\nhdmi_force_hotplug=1\nos_check=0\n" \
        "$K_DEST" "$I_DEST" "$D_DEST" | sudo tee "${ESP}/config.txt" > /dev/null
    rm -f /tmp/{{host}}-system

    # Host identity: SSH host keys only (Pi's original behavior; no sops re-encrypt here).
    echo "🔑 Setting up host identity (SSH keys)..."
    persist="$MNT/nix/persist"
    sudo mkdir -p "${persist}/etc/ssh" "${persist}/var/lib/sops/age"
    sudo chmod 700 "${persist}/var/lib/sops/age"
    if [ ! -f "${persist}/etc/ssh/ssh_host_ed25519_key" ]; then
        sudo ssh-keygen -t ed25519 -f "${persist}/etc/ssh/ssh_host_ed25519_key" -N "" -C "$HOST" -q
        sudo ssh-keygen -t rsa -b 4096 -f "${persist}/etc/ssh/ssh_host_rsa_key" -N "" -C "$HOST" -q
        sudo chmod 600 "${persist}/etc/ssh/ssh_host_ed25519_key" "${persist}/etc/ssh/ssh_host_rsa_key"
        sudo chmod 644 "${persist}/etc/ssh/ssh_host_ed25519_key.pub" "${persist}/etc/ssh/ssh_host_rsa_key.pub"
    fi

    pc_clevis_bind_tang "$CRYPT" "{{host}}"

    pc_teardown "$MNT" "$CRYPT"
    echo "✅ Installation complete — put the SSD in the Pi and boot."

[group("Provisioning")]
[confirm("🔄 Re-install Pi config to an ALREADY-PROVISIONED SSD in the USB reader (NO wipe)?")]
[doc("Non-destructive in-place update of an installed Pi SSD. Mounts the existing disk via disko, rebuilds the closure, and reinstalls it.")]
pi-update-usb host device="/dev/sdc":
    #!/usr/bin/env bash
    set -euo pipefail
    source .just/lib/provision-common.sh

    # Prompt for sudo upfront and keep it alive in the background
    sudo -v
    while true; do sudo -n true; sleep 60; kill -0 "$$" || exit; done 2>/dev/null &

    if [[ "{{host}}" != "core-pi" && "{{host}}" != "hass-pi" ]]; then
        echo "❌ Invalid host: {{host}}. Must be core-pi or hass-pi."
        exit 1
    fi

    echo "🔄 Syncing with origin to ensure closure hashes match the CI cache..."
    if [ -f "{{META}}/nix/justfile" ]; then just -f "{{META}}/nix/justfile" jj::pull-all; elif [ -f "{{META}}/justfile" ]; then just -f "{{META}}/justfile" jj::pull-all; fi

    if [ ! -b "{{device}}" ]; then
        echo "❌ Error: Target {{device}} is not a valid block device! Please check lsblk."
        exit 1
    fi
    echo "📊 Target Device Info ({{device}}):"
    lsblk "{{device}}" || true
    echo "----------------------------------------"

    CRYPT_NAME="{{host}}"
    CRYPT_NAME="${CRYPT_NAME%-pi}_crypt"
    MNT="/mnt/{{host}}"

    # Same closure as the build below (no OVERRIDES); the Pi kernel modules may build locally.
    pc_cache_preflight "{{host}}" 'linux-rpi.*-modules'

    echo "🧹 Cleaning up existing mounts and LUKS mappings before mounting..."
    for mp in $(awk '$2 ~ "^'"$MNT"'" {print $2}' /proc/mounts | sort -r); do
        sudo fuser -km "$mp" 2>/dev/null || true
        sudo umount "$mp" 2>/dev/null || sudo umount -l "$mp" 2>/dev/null || true
    done
    while IFS= read -r kname; do
        for holder in "/sys/class/block/${kname}/holders/"*; do
            [ -e "$holder" ] && sudo cryptsetup close "$(basename "$(readlink "$holder")")" 2>/dev/null || true
        done
    done < <(lsblk -nrpo KNAME,TYPE {{quote(device)}} 2>/dev/null | awk '$2 == "disk" || $2 == "part" { print $1 }')
    sudo cryptsetup close "$CRYPT_NAME" 2>/dev/null || true

    # Forcefully unmount any auto-mounted partitions from the host OS
    for mp in $(lsblk -rn -o MOUNTPOINT {{device}} | awk 'NF'); do
        sudo umount "$mp" 2>/dev/null || sudo umount -l "$mp" 2>/dev/null || true
    done
    sudo udevadm settle 2>/dev/null || true

    echo "🔓 Mounting existing SSD via disko (enter the Pi LUKS passphrase when prompted)..."
    sudo nix run github:nix-community/disko -- \
        --mode mount \
        --argstr device {{device}} \
        --argstr luksName "$CRYPT_NAME" \
        --root-mountpoint "$MNT" \
        ./modules/nixos/rpi5-disko.nix
    # The partlabels also exist on the workstation; never write to its disk.
    pc_assert_luks_on_target "$CRYPT_NAME" "{{device}}" "$MNT"
    pc_assert_esp_on_target "$MNT" "{{device}}"

    # Terminate any stale background builds for this host to prevent Nix store lock deadlocks
    if pgrep -f "nix build .#nixosConfigurations.{{host}}" >/dev/null; then
        echo "🧹 Terminating stale background builds for {{host}} to free store locks..."
        pkill -f "nix build .#nixosConfigurations.{{host}}" || true
        sleep 1
    fi

    echo "🏗️ Building {{host}} closure (using local emulation for small derivations)..."
    nix build .#nixosConfigurations.{{host}}.config.system.build.toplevel \
        --option sandbox false \
        --option builders "" \
        --out-link /tmp/{{host}}-system

    SYSTEM="$(readlink /tmp/{{host}}-system)"

    echo "💿 Installing closure (skipping bootloader — done host-side below)..."
    sudo nixos-install --root "$MNT" --system "${SYSTEM}" --no-root-passwd --no-bootloader

    echo "💾 Installing Pi 5 firmware config to ESP (direct kernel boot)..."
    ESP="$MNT/boot"
    sudo mkdir -p "${ESP}/nixos"
    
    KERNEL="$(realpath "${SYSTEM}/kernel")"
    INITRD="$(realpath "${SYSTEM}/initrd")"
    DTBS="$(realpath "${SYSTEM}/dtbs")"
    
    K_DEST="nixos/$(basename "$KERNEL")"
    I_DEST="nixos/$(basename "$INITRD")"
    D_DEST="nixos/$(basename "$DTBS")-bcm2712-rpi-5-b.dtb"
    
    sudo cp -fL "$KERNEL" "${ESP}/$K_DEST"
    sudo cp -fL "$INITRD" "${ESP}/$I_DEST"
    sudo cp -fL "$DTBS/broadcom/bcm2712-rpi-5-b.dtb" "${ESP}/$D_DEST"
    # CRITICAL: embed boot.initrd.secrets or the boot drops to emergency mode.
    pc_append_initrd_secrets "{{host}}" "${ESP}/$I_DEST"

    PARAMS="$(cat "${SYSTEM}/kernel-params")"
    echo "init=${SYSTEM}/init $PARAMS" | sudo tee "${ESP}/cmdline.txt" > /dev/null
    
    printf "[all]\nkernel=%s\ninitramfs %s followkernel\ncmdline=cmdline.txt\narm_64bit=1\nupstream_kernel=1\ndevice_tree=%s\ndtparam=pciex1_gen=3\ndisable_splash=1\nhdmi_force_hotplug=1\nos_check=0\n" \
        "$K_DEST" "$I_DEST" "$D_DEST" | sudo tee "${ESP}/config.txt" > /dev/null

    rm -f /tmp/{{host}}-system

    echo "🔌 Unmounting..."
    sudo umount -l "$MNT/boot" 2>/dev/null || true
    sudo umount -l "$MNT/nix/persist" 2>/dev/null || true
    sudo umount -l "$MNT/nix" 2>/dev/null || true
    sudo cryptsetup close "$CRYPT_NAME" || true
    echo "✅ In-place update complete — put the SSD in the Pi and boot."


# --- Router LXC ---


[group("Router")]
router-provision:
    @echo "⚙️  Provisioning OpenWrt routers via Ansible..."
    @cd "{{META}}/openwrt-config" && just provision


[group("Provisioning")]
[doc("Re-bind the LUKS volume on an installed core-pi SSD to the Tang cluster and refresh its initrd JWE.")]
core-rebind-tang device="/dev/sdf":
    #!/usr/bin/env bash
    set -euo pipefail
    source .just/lib/provision-common.sh
    
    # Prompt for sudo upfront and keep it alive in the background
    sudo -v
    while true; do sudo -n true; sleep 60; kill -0 "$$" || exit; done 2>/dev/null &
    
    echo "🔓 Mounting existing SSD via disko (enter the Pi LUKS passphrase when prompted)..."
    sudo nix run github:nix-community/disko -- \
        --mode mount \
        --argstr device {{device}} \
        --argstr luksName core_crypt \
        --root-mountpoint /mnt/core-pi \
        ./modules/nixos/rpi5-disko.nix
        
    pc_assert_luks_on_target core_crypt "{{device}}" /mnt/core-pi
    LUKS_DEV=$(sudo cryptsetup status core_crypt | awk '/device:/ {print $2}')
    if [ -n "$LUKS_DEV" ]; then
        echo "⚠️ Unbinding old Tang key..."
        sudo clevis luks unbind -d "$LUKS_DEV" -s 1 || echo "No old key in slot 1 or failed to unbind."
        echo "🔗 Binding LUKS partition to Tang CLUSTER for silent boot..."
        echo "Will prompt for LUKS password to authorize Tang cluster binding..."
        sudo clevis luks bind -y -d "$LUKS_DEV" sss "$(bash scripts/tang-config.sh core-pi)"
    else
        echo "⚠️ Could not find mapped device core_crypt for Tang binding."
    fi
    
    echo "🔌 Unmounting..."
    sudo umount -l /mnt/core-pi/boot 2>/dev/null || true
    sudo umount -l /mnt/core-pi/nix/persist 2>/dev/null || true
    sudo umount -l /mnt/core-pi/nix 2>/dev/null || true
    sudo cryptsetup close core_crypt || true
    echo "🔑 Refreshing initrd Tang JWE (kleinbem-secrets/initrd/cryptroot_core-pi.jwe)..."
    ./scripts/generate-jwe.sh core-pi
    echo "✅ Tang Cluster Re-binding complete."
