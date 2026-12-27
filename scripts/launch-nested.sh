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
# refcounted independently per Wayland socket and per X11 DISPLAY so
# overlapping sessions with different DISPLAY values never revoke shared
# Wayland ACLs prematurely and pre-existing grants are preserved.
XHOST_ENTRY="SI:localuser:$TARGET_USER"
if [ "$(id -u)" -eq 0 ]; then
  STATE_DIR="/run/launch-nested"
elif [ -n "${XDG_RUNTIME_DIR:-}" ]; then
  # Use a subdirectory so `install -d -m 0700` never modifies $XDG_RUNTIME_DIR's
  # permissions or POSIX ACL mask while another session holds a traverse ACL.
  STATE_DIR="${XDG_RUNTIME_DIR}/launch-nested"
else
  STATE_DIR="$HOME/.local/state/launch-nested"
fi
install -d -m 0700 "$STATE_DIR"

WL_KEY="$(printf '%s' "$PARENT_SOCKET" | tr -c 'A-Za-z0-9._-' '_')"
WL_BASE="${STATE_DIR}/launch-nested-wl-${TARGET_USER}-${WL_KEY}"
WL_LOCK="${WL_BASE}.lock"
WL_COUNT="${WL_BASE}.count"
WL_OWNED_DIR="${WL_BASE}.owned-dir-acl"
WL_OWNED_SOCK="${WL_BASE}.owned-sock-acl"

X11_KEY="$(printf '%s' "${DISPLAY:-none}" | tr -c 'A-Za-z0-9._-' '_')"
X11_BASE="${STATE_DIR}/launch-nested-x11-${TARGET_USER}-${X11_KEY}"
X11_LOCK="${X11_BASE}.lock"
X11_COUNT="${X11_BASE}.count"
X11_OWNED="${X11_BASE}.owned"

ACQUIRED_WL=0
ACQUIRED_X11=0

acquire_wayland() {
  (
    umask 077
    exec 9>"$WL_LOCK"
    flock -x 9
    count=0
    [ -f "$WL_COUNT" ] && count=$(cat "$WL_COUNT" 2>/dev/null || echo 0)
    [[ $count =~ ^[0-9]+$ ]] || count=0
    if [ "$count" -eq 0 ]; then
      if ! getfacl -p "$PARENT_RUNTIME_DIR" 2>/dev/null | grep -E "^user:${TARGET_USER}:" >/dev/null; then
        setfacl -m "u:${TARGET_USER}:--x" "$PARENT_RUNTIME_DIR"
        : >"$WL_OWNED_DIR"
      fi
      if ! getfacl -p "$PARENT_SOCKET" 2>/dev/null | grep -E "^user:${TARGET_USER}:" >/dev/null; then
        if ! setfacl -m "u:${TARGET_USER}:rw" "$PARENT_SOCKET"; then
          if [ -f "$WL_OWNED_DIR" ]; then
            setfacl -x "u:${TARGET_USER}" "$PARENT_RUNTIME_DIR" 2>/dev/null || true
            rm -f "$WL_OWNED_DIR"
          fi
          exit 1
        fi
        : >"$WL_OWNED_SOCK"
      fi
    fi
    printf '%d\n' "$((count + 1))" >"$WL_COUNT"
  )
  ACQUIRED_WL=1
}

acquire_x11() {
  if [ -z "${DISPLAY:-}" ] || ! command -v xhost >/dev/null 2>&1; then
    return 0
  fi
  (
    umask 077
    exec 9>"$X11_LOCK"
    flock -x 9
    count=0
    [ -f "$X11_COUNT" ] && count=$(cat "$X11_COUNT" 2>/dev/null || echo 0)
    [[ $count =~ ^[0-9]+$ ]] || count=0
    if [ "$count" -eq 0 ] && ! xhost 2>/dev/null | grep -Fx "$XHOST_ENTRY" >/dev/null; then
      xhost "+si:localuser:$TARGET_USER" >/dev/null
      : >"$X11_OWNED"
    fi
    printf '%d\n' "$((count + 1))" >"$X11_COUNT"
  )
  ACQUIRED_X11=1
}

cleanup() {
  if [ "$ACQUIRED_X11" -eq 1 ]; then
    (
      umask 077
      exec 9>"$X11_LOCK"
      flock -x 9
      count=0
      [ -f "$X11_COUNT" ] && count=$(cat "$X11_COUNT" 2>/dev/null || echo 0)
      [[ $count =~ ^[0-9]+$ ]] || count=0
      if [ "$count" -gt 1 ]; then
        printf '%d\n' "$((count - 1))" >"$X11_COUNT"
      else
        if [ -f "$X11_OWNED" ]; then
          xhost "-si:localuser:$TARGET_USER" >/dev/null 2>&1 || true
          rm -f "$X11_OWNED"
        fi
        rm -f "$X11_COUNT"
      fi
    ) || true
  fi
  if [ "$ACQUIRED_WL" -eq 1 ]; then
    (
      umask 077
      exec 9>"$WL_LOCK"
      flock -x 9
      count=0
      [ -f "$WL_COUNT" ] && count=$(cat "$WL_COUNT" 2>/dev/null || echo 0)
      [[ $count =~ ^[0-9]+$ ]] || count=0
      if [ "$count" -gt 1 ]; then
        printf '%d\n' "$((count - 1))" >"$WL_COUNT"
      else
        if [ -f "$WL_OWNED_SOCK" ]; then
          setfacl -x "u:${TARGET_USER}" "$PARENT_SOCKET" 2>/dev/null || true
          rm -f "$WL_OWNED_SOCK"
        fi
        if [ -f "$WL_OWNED_DIR" ]; then
          setfacl -x "u:${TARGET_USER}" "$PARENT_RUNTIME_DIR" 2>/dev/null || true
          rm -f "$WL_OWNED_DIR"
        fi
        rm -f "$WL_COUNT"
      fi
    ) || true
  fi
}

trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
acquire_wayland
acquire_x11

# 2. Launch the nested session with an absolute WAYLAND_DISPLAY path so
# libwayland connects directly to the caller's compositor while TARGET_USER
# keeps its own XDG_RUNTIME_DIR.
sudo -u "$TARGET_USER" -i \
  WAYLAND_DISPLAY="$PARENT_SOCKET" \
  DISPLAY="${DISPLAY:-}" \
  dbus-run-session -- sway

echo "✅ Session closed."
