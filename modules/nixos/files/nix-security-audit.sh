#!/usr/bin/env bash
# ==============================================================================
# Unified Security Auditor for NixOS
# ==============================================================================
# Handles: Host Closure (Vulnix/Trivy), Containers, Secrets, and Lynis.
# Supports both background service execution and interactive CLI usage.

set -euo pipefail
# Reports can name secrets and vulnerable paths: no world access.
umask 027

# --- Colors ---
BLUE='\033[0;34m'
CYAN='\033[0;36m'
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
RESET='\033[0m'

# --- Helpers ---
log_info() { echo -e "${BLUE}info${RESET} [audit] $*"; }
log_warn() { echo -e "${YELLOW}warn${RESET} [audit] $*"; }
log_error() { echo -e "${RED}error${RESET} [audit] $*"; }
log_step() { echo -e "${CYAN}==>${RESET} ${YELLOW}$*${RESET}"; }

# --- Configuration ---
REPORT_DIR="/var/log/security-audit"
if ! mkdir -p "$REPORT_DIR" 2>/dev/null || ! [ -w "$REPORT_DIR" ]; then
  REPORT_DIR="/tmp/security-audit"
  mkdir -p "$REPORT_DIR"
  log_warn "Insufficient permissions for /var/log/security-audit, using $REPORT_DIR"
fi

REPORT_HOST="$REPORT_DIR/security-report-host.txt"
REPORT_CONT="$REPORT_DIR/security-report-containers.txt"
REPORT_SECRETS="$REPORT_DIR/security-report-secrets.json"
REPORT_LYNIS="$REPORT_DIR/lynis-report.txt"
STAMP_HOST="$REPORT_DIR/.host-scan.stamp"
STAMP_CONT="$REPORT_DIR/.containers-scan.stamp"
# A failed scan leaves this line in its report; the alert checks match it.
SCAN_FAILED="SCAN-FAILED"
# Counts must be non-zero: a clean scan still prints "Total: 0 (HIGH: 0, CRITICAL: 0)".
ALERT_PATTERN="Total: [1-9]|HIGH: [1-9]|CRITICAL: [1-9]|$SCAN_FAILED"
TRIVY_IGNORE="${TRIVY_IGNORE:-/etc/nixos/nix-config/modules/nixos/.trivyignore}"
WORKSPACE_PATH="/home/martin/Develop/github.com/kleinbem/nix"

write_stamp() {
  local stamp_file="$1" status="$2" tmp
  tmp=$(mktemp "${stamp_file}.XXXXXX")
  printf '%s %s\n' "$(date +%s)" "$status" >"$tmp"
  mv -f "$tmp" "$stamp_file"
}

report_status() {
  local report_file="$1"
  if [ ! -s "$report_file" ] || grep -qF "$SCAN_FAILED" "$report_file"; then
    echo "failed"
  elif grep -qE "$ALERT_PATTERN" "$report_file"; then
    echo "issues"
  else
    echo "ok"
  fi
}

# Check for required tools
for tool in trivy gitleaks lynis; do
  if ! command -v "$tool" &>/dev/null; then
    log_error "Required tool '$tool' not found in PATH."
  fi
done

# --- Functions ---

scan_host() {
  log_step "Scanning NixOS Host Closure..."
  : >"$REPORT_HOST"

  # 1. Enumerate the active NixOS closure and stage real package manifests.
  # Trivy's filesystem walker does not follow symlinks, so scanning
  # /run/current-system directly skips the entire closure and reports 0 pkgs.
  local stage_dir="" closure_out=""
  local -a store_paths=()
  if ! closure_out=$(nix-store -qR /run/current-system 2>>"$REPORT_HOST"); then
    echo "$SCAN_FAILED: nix-store -qR /run/current-system failed" >>"$REPORT_HOST"
    write_stamp "$STAMP_HOST" "failed"
    return 0
  fi
  if [ -n "$closure_out" ]; then
    mapfile -t store_paths <<<"$closure_out"
  fi

  if [ "${#store_paths[@]}" -eq 0 ]; then
    echo "$SCAN_FAILED: NixOS closure enumeration returned 0 store paths" >>"$REPORT_HOST"
    write_stamp "$STAMP_HOST" "failed"
    return 0
  fi

  stage_dir=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "rm -rf $(printf '%q' "$stage_dir")" EXIT RETURN
  local manifest_count=0
  while IFS= read -r -d '' manifest; do
    local rel="${manifest#/nix/store/}"
    mkdir -p "$stage_dir/$(dirname "$rel")"
    cp -L "$manifest" "$stage_dir/$rel" 2>/dev/null || continue
    manifest_count=$((manifest_count + 1))
  done < <(
    printf '%s\0' "${store_paths[@]}" |
      xargs -0 -r -n 200 bash -c '
        find "$@" -maxdepth 7 -type f \( \
          -name "METADATA" -o -name "PKG-INFO" -o \
          -name "package.json" -o -name "package-lock.json" -o \
          -name "Cargo.lock" -o -name "go.mod" \
        \) -print0 2>/dev/null || true
      ' _
  )

  if [ "$manifest_count" -eq 0 ]; then
    rm -rf "$stage_dir"
    echo "$SCAN_FAILED: no package manifests collected from ${#store_paths[@]} closure paths" >>"$REPORT_HOST"
    write_stamp "$STAMP_HOST" "failed"
    return 0
  fi

  log_info "Running Trivy Host FS scan across $manifest_count manifests from ${#store_paths[@]} closure paths..."
  echo "Closure paths: ${#store_paths[@]}, staged manifests: $manifest_count" >>"$REPORT_HOST"
  trivy fs "$stage_dir" \
    --severity HIGH,CRITICAL \
    --ignorefile "$TRIVY_IGNORE" \
    --scanners vuln \
    --format table >>"$REPORT_HOST" 2>&1 ||
    echo "$SCAN_FAILED: trivy host scan exited $?" >>"$REPORT_HOST"

  rm -rf "$stage_dir"
  write_stamp "$STAMP_HOST" "$(report_status "$REPORT_HOST")"
}

scan_containers() {
  log_step "Scanning Container Infrastructure..."

  echo "--- Active Podman Images ---" >"$REPORT_CONT"

  # 1. Image Discovery and Scan
  if command -v podman &>/dev/null; then
    log_info "Discovering active Podman images..."
    IMAGES=$(podman images --format "{{.Repository}}:{{.Tag}}" | grep -v "<none>" || true)

    if [ -n "$IMAGES" ]; then
      for img in $IMAGES; do
        log_info "Scanning image: $img"
        echo -e "\n[IMAGE: $img]" >>"$REPORT_CONT"
        trivy image "$img" \
          --severity HIGH,CRITICAL \
          --ignorefile "$TRIVY_IGNORE" \
          --format table >>"$REPORT_CONT" 2>&1 ||
          echo "$SCAN_FAILED: trivy image scan of $img exited $?" >>"$REPORT_CONT"
      done
    else
      log_warn "No Podman images found."
      echo "No images found to scan." >>"$REPORT_CONT"
    fi
  else
    log_error "Podman not found, skipping image scan."
    echo "Error: Podman missing." >>"$REPORT_CONT"
  fi

  # 2. Data Volumes
  log_info "Scanning persistent data volumes (/var/lib/images)..."
  echo -e "\n[VOLUMES: /var/lib/images]" >>"$REPORT_CONT"
  trivy fs /var/lib/images \
    --severity HIGH,CRITICAL \
    --ignorefile "$TRIVY_IGNORE" \
    --scanners vuln \
    --format table >>"$REPORT_CONT" 2>&1 ||
    echo "$SCAN_FAILED: trivy volume scan exited $?" >>"$REPORT_CONT"

  write_stamp "$STAMP_CONT" "$(report_status "$REPORT_CONT")"
}

scan_secrets() {
  log_step "Scanning Workspace for Secrets..."
  if [ -d "$WORKSPACE_PATH" ]; then
    gitleaks detect \
      --source "$WORKSPACE_PATH" \
      --report-path "$REPORT_SECRETS" \
      --report-format json \
      --redact || true
  else
    log_warn "Workspace path $WORKSPACE_PATH not found, skipping Gitleaks."
  fi
}

scan_lynis() {
  log_step "Running Lynis Infrastructure Audit..."
  # Run audit and capture the full output
  lynis audit system --no-colors >"$REPORT_LYNIS" 2>&1 || true
}

notify_if_needed() {
  # Check if this is running as a service
  if ! [ -t 1 ]; then
    if [ -s "$REPORT_HOST" ] && grep -E "$ALERT_PATTERN" "$REPORT_HOST"; then
      local ESCAPED_HOST
      ESCAPED_HOST=$(systemd-escape "Security-Risks-Detected|Host-vulnerabilities-found|$REPORT_HOST")
      systemctl start "security-notify@$ESCAPED_HOST.service" || true
    fi

    if [ -s "$REPORT_CONT" ] && grep -E "$ALERT_PATTERN" "$REPORT_CONT"; then
      local ESCAPED_CONT
      ESCAPED_CONT=$(systemd-escape "Container-Vulnerabilities-Found|Risks-detected-in-Podman|$REPORT_CONT")
      systemctl start "security-notify@$ESCAPED_CONT.service" || true
    fi
  fi
}

show_summary() {
  log_step "Audit Summary Results"

  # Disable pipefail temporarily to handle 'head' closing pipes on grep
  set +o pipefail

  if [ -f "$REPORT_HOST" ]; then
    # Check for Trivy FS results (if any)
    if grep -q "Total: " "$REPORT_HOST"; then
      echo -e "\n${CYAN}--- Host FS Vulnerabilities (Trivy) ---${RESET}"
      grep -E "Total: |HIGH:|CRITICAL:" "$REPORT_HOST" | tail -n 5 || true
    fi
  fi

  if [ -f "$REPORT_CONT" ]; then
    echo -e "\n${CYAN}--- Container Vulnerabilities ---${RESET}"
    grep -E "Total: |HIGH:|CRITICAL:|\[IMAGE:|\[VOLUMES:" "$REPORT_CONT" | head -n 30 || echo "Containers: No issues detected."
  fi

  if [ -f "$REPORT_SECRETS" ]; then
    echo -e "\n${CYAN}--- Secret Scan ---${RESET}"
    if [ -s "$REPORT_SECRETS" ] && [ "$(jq '. | length' "$REPORT_SECRETS" 2>/dev/null || echo 0)" -gt 0 ]; then
      echo -e "${RED}⚠️  Secrets detected in workspace! Check $REPORT_SECRETS${RESET}"
    else
      echo "No secrets leaked."
    fi
  fi

  # Restore pipefail
  set -o pipefail
}

show_full_logs() {
  log_step "Full Audit Logs"
  for r in "$REPORT_HOST" "$REPORT_CONT" "$REPORT_LYNIS"; do
    if [ -f "$r" ]; then
      echo -e "\n${BLUE}FILE: $r${RESET}"
      echo "--------------------------------------------------------------------------------"
      cat "$r"
      echo "--------------------------------------------------------------------------------"
    fi
  done
}

# --- Main ---

MODE="${1:-all}"

# The timer and manual runs share the Trivy cache and the reports, so runs
# take turns.
exec 9>"$REPORT_DIR/.audit.lock"
flock 9

case "$MODE" in
"host") scan_host ;;
"containers") scan_containers ;;
"secrets") scan_secrets ;;
"lynis") scan_lynis ;;
"all")
  scan_host
  scan_containers
  scan_secrets
  scan_lynis
  ;;
*)
  echo "Usage: $0 [all|host|containers|secrets|lynis]"
  exit 1
  ;;
esac

notify_if_needed

if [ -t 1 ]; then
  show_summary
  echo -e "\n${YELLOW}Would you like to see the full logs? (y/N)${RESET}"
  read -r -n 1 -t 10 REPLY || REPLY="n"
  echo ""
  if [[ $REPLY =~ ^[Yy]$ ]]; then
    show_full_logs
  fi
fi

log_step "Security Audit Complete!"
if [ -t 1 ]; then
  echo -e "${GREEN}Full reports preserved in: $REPORT_DIR/security-report-*${RESET}"
fi
