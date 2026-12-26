#!/usr/bin/env bash
set -e

# SOURCE OF TRUTH: nix-config/scripts/launch-nested.sh
# This script launches a nested lightweight Wayland session (Sway)
# for the user 'dhirujaan' in a window.

TARGET_USER="dhirujaan"

echo "🚀 Preparing nested session for $TARGET_USER..."

# 1. Grant X11 access only to TARGET_USER, refcounted per (DISPLAY, TARGET_USER)
# so overlapping sessions keep the grant until the last one exits and pre-existing
# grants are preserved.
XHOST_ENTRY="SI:localuser:$TARGET_USER"
DISPLAY_KEY="$(printf '%s' "${DISPLAY:-none}" | tr -c 'A-Za-z0-9._-' '_')"
if [ "$(id -u)" -eq 0 ]; then
  STATE_DIR="/run/launch-nested"
else
  STATE_DIR="${XDG_RUNTIME_DIR:-$HOME/.local/state/launch-nested}"
fi
install -d -m 0700 "$STATE_DIR"
STATE_BASE="${STATE_DIR}/launch-nested-${TARGET_USER}-${DISPLAY_KEY}"
LOCK_FILE="${STATE_BASE}.lock"
COUNT_FILE="${STATE_BASE}.count"
OWNED_FILE="${STATE_BASE}.owned"

acquire_xhost() {
  (
    umask 077
    exec 9>"$LOCK_FILE"
    flock -x 9
    count=0
    [ -f "$COUNT_FILE" ] && count=$(cat "$COUNT_FILE" 2>/dev/null || echo 0)
    [[ $count =~ ^[0-9]+$ ]] || count=0
    if [ "$count" -eq 0 ] && ! xhost 2>/dev/null | grep -Fqx "$XHOST_ENTRY"; then
      xhost "+si:localuser:$TARGET_USER" >/dev/null
      : >"$OWNED_FILE"
    fi
    printf '%d\n' "$((count + 1))" >"$COUNT_FILE"
  )
}
cleanup() {
  (
    umask 077
    exec 9>"$LOCK_FILE"
    flock -x 9
    count=0
    [ -f "$COUNT_FILE" ] && count=$(cat "$COUNT_FILE" 2>/dev/null || echo 0)
    [[ $count =~ ^[0-9]+$ ]] || count=0
    if [ "$count" -gt 1 ]; then
      printf '%d\n' "$((count - 1))" >"$COUNT_FILE"
    else
      if [ -f "$OWNED_FILE" ]; then
        xhost "-si:localuser:$TARGET_USER" >/dev/null 2>&1 || true
        rm -f "$OWNED_FILE"
      fi
      rm -f "$COUNT_FILE"
    fi
  ) || true
}
acquire_xhost
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# 2. Launch the nested session
# We use sudo to switch user, and dbus-run-session to ensure a fresh D-Bus bus
# The '--unsupported-gpu' flag for sway is sometimes needed in VMs/Nested,
# but usually not on bare metal.
sudo -u "$TARGET_USER" -i \
  WAYLAND_DISPLAY="$WAYLAND_DISPLAY" \
  DISPLAY="$DISPLAY" \
  dbus-run-session -- sway

echo "✅ Session closed."
