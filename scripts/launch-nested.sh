#!/usr/bin/env bash
set -e

# SOURCE OF TRUTH: nix-config/scripts/launch-nested.sh
# This script launches a nested lightweight Wayland session (Sway)
# for the user 'dhirujaan' in a window.

TARGET_USER="dhirujaan"

echo "🚀 Preparing nested session for $TARGET_USER..."

# 1. Grant X11 access only to TARGET_USER and revoke on exit if we added it.
XHOST_ENTRY="SI:localuser:$TARGET_USER"
ADDED_XHOST=0
if ! xhost 2>/dev/null | grep -Fqx "$XHOST_ENTRY"; then
  xhost "+si:localuser:$TARGET_USER" >/dev/null
  ADDED_XHOST=1
fi
cleanup() {
  if [ "$ADDED_XHOST" -eq 1 ]; then
    xhost "-si:localuser:$TARGET_USER" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

# 2. Launch the nested session
# We use sudo to switch user, and dbus-run-session to ensure a fresh D-Bus bus
# The '--unsupported-gpu' flag for sway is sometimes needed in VMs/Nested,
# but usually not on bare metal.
sudo -u "$TARGET_USER" -i \
  WAYLAND_DISPLAY="$WAYLAND_DISPLAY" \
  DISPLAY="$DISPLAY" \
  dbus-run-session -- sway

echo "✅ Session closed."
