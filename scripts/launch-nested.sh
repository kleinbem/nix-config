#!/usr/bin/env bash
set -euo pipefail

# SOURCE OF TRUTH: nix-config/scripts/launch-nested.sh
# Launches a nested lightweight Wayland session (Sway) for 'dhirujaan' in a
# window. Access to the parent Wayland compositor is granted via refcounted
# POSIX ACLs: traverse-only (--x) on the caller's XDG_RUNTIME_DIR and rw only
# on the parent compositor socket, passed as an absolute WAYLAND_DISPLAY path
# so the target user keeps its own XDG_RUNTIME_DIR. Grants are revoked when
# the last nested session exits.

TARGET_USER="dhirujaan"

if [ -z "${WAYLAND_DISPLAY:-}" ]; then
  echo "ERROR: WAYLAND_DISPLAY is not set." >&2
  exit 1
fi

if [[ $WAYLAND_DISPLAY == /* ]]; then
  PARENT_SOCKET="$WAYLAND_DISPLAY"
  PARENT_RUNTIME_DIR="$(dirname "$PARENT_SOCKET")"
else
  if [ -z "${XDG_RUNTIME_DIR:-}" ]; then
    echo "ERROR: XDG_RUNTIME_DIR is not set for relative WAYLAND_DISPLAY ($WAYLAND_DISPLAY)." >&2
    exit 1
  fi
  PARENT_RUNTIME_DIR="$XDG_RUNTIME_DIR"
  PARENT_SOCKET="${XDG_RUNTIME_DIR}/${WAYLAND_DISPLAY}"
fi

if [ ! -S "$PARENT_SOCKET" ]; then
  echo "ERROR: Parent Wayland socket not found at $PARENT_SOCKET." >&2
  exit 1
fi

echo "🚀 Preparing nested session for $TARGET_USER..."

# 1. Grant scoped Wayland socket ACLs + X11 access only to TARGET_USER,
# refcounted per (DISPLAY, WAYLAND_DISPLAY, TARGET_USER) so overlapping
# sessions keep grants until the last one exits and pre-existing grants are
# preserved.
XHOST_ENTRY="SI:localuser:$TARGET_USER"
DISPLAY_KEY="$(printf '%s_%s' "${DISPLAY:-none}" "$PARENT_SOCKET" | tr -c 'A-Za-z0-9._-' '_')"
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
OWNED_DIR_ACL_FILE="${STATE_BASE}.owned-dir-acl"
OWNED_SOCK_ACL_FILE="${STATE_BASE}.owned-sock-acl"

acquire_access() {
  (
    umask 077
    exec 9>"$LOCK_FILE"
    flock -x 9
    count=0
    [ -f "$COUNT_FILE" ] && count=$(cat "$COUNT_FILE" 2>/dev/null || echo 0)
    [[ $count =~ ^[0-9]+$ ]] || count=0
    if [ "$count" -eq 0 ]; then
      if [ -n "${DISPLAY:-}" ] && command -v xhost >/dev/null 2>&1 &&
        ! xhost 2>/dev/null | grep -Fqx "$XHOST_ENTRY"; then
        xhost "+si:localuser:$TARGET_USER" >/dev/null
        : >"$OWNED_FILE"
      fi
      if ! getfacl -p "$PARENT_RUNTIME_DIR" 2>/dev/null | grep -Fq "user:${TARGET_USER}:"; then
        setfacl -m "u:${TARGET_USER}:--x" "$PARENT_RUNTIME_DIR"
        : >"$OWNED_DIR_ACL_FILE"
      fi
      if ! getfacl -p "$PARENT_SOCKET" 2>/dev/null | grep -Fq "user:${TARGET_USER}:"; then
        setfacl -m "u:${TARGET_USER}:rw" "$PARENT_SOCKET"
        : >"$OWNED_SOCK_ACL_FILE"
      fi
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
      if [ -f "$OWNED_SOCK_ACL_FILE" ]; then
        setfacl -x "u:${TARGET_USER}" "$PARENT_SOCKET" 2>/dev/null || true
        rm -f "$OWNED_SOCK_ACL_FILE"
      fi
      if [ -f "$OWNED_DIR_ACL_FILE" ]; then
        setfacl -x "u:${TARGET_USER}" "$PARENT_RUNTIME_DIR" 2>/dev/null || true
        rm -f "$OWNED_DIR_ACL_FILE"
      fi
      if [ -f "$OWNED_FILE" ]; then
        xhost "-si:localuser:$TARGET_USER" >/dev/null 2>&1 || true
        rm -f "$OWNED_FILE"
      fi
      rm -f "$COUNT_FILE"
    fi
  ) || true
}
acquire_access
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# 2. Launch the nested session with an absolute WAYLAND_DISPLAY path so
# libwayland connects directly to the caller's compositor while TARGET_USER
# keeps its own XDG_RUNTIME_DIR.
sudo -u "$TARGET_USER" -i \
  WAYLAND_DISPLAY="$PARENT_SOCKET" \
  DISPLAY="${DISPLAY:-}" \
  dbus-run-session -- sway

echo "✅ Session closed."
