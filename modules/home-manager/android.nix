{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.modules.android;

  matepadBin = pkgs.writeShellScriptBin "matepad" ''
    set -euo pipefail

    SERIAL="QBK6R20825000010"
    ADB="${pkgs.android-tools}/bin/adb -s ''${SERIAL}"

    check_device() {
      if ! ${pkgs.android-tools}/bin/adb devices | grep -q "''${SERIAL}.*device"; then
        echo "Error: Tablet ''${SERIAL} is not connected or unauthorized." >&2
        ${pkgs.android-tools}/bin/adb devices
        exit 1
      fi
    }

    cmd_status() {
      check_device
      echo "=== Huawei MatePad Pro (MRX-W09) Status ==="
      
      echo -e "\n[Battery & Power]"
      $ADB shell dumpsys battery | awk '
        !seen_level && /level:/ { lvl=$2; seen_level=1 }
        !seen_temp && /temperature:/ { temp=$2/10; seen_temp=1 }
        !seen_ac && /AC powered:/ { ac=$3; seen_ac=1 }
        !seen_usb && /USB powered:/ { usb=$3; seen_usb=1 }
        !seen_status && /status:/ { st=($2==5?"Full":( $2==2?"Charging":"Discharging" )); seen_status=1 }
        END { printf "  Status: %s (Level: %s%%, Temp: %.1f°C, AC: %s, USB: %s)\n", st, lvl, temp, ac, usb }
      '
      
      echo -e "\n[ADB Reverse Tunnels]"
      local tunnels
      tunnels=$($ADB reverse --list)
      if [ -n "$tunnels" ]; then
        echo "$tunnels" | sed 's/^/  /'
      else
        echo "  (No reverse tunnels active)"
      fi
      
      echo -e "\n[Shizuku Daemon]"
      if [ -n "$(shizuku_pid)" ]; then
        local pid
        pid=$(shizuku_pid)
        echo "  Running (PID: ''${pid})"
      else
        echo "  Stopped (Run 'matepad shizuku' or 'just android::start-shizuku' to start)"
      fi
      
      echo -e "\n[Power Safety Guardrail]"
      if $ADB shell pm list packages -d | grep -q "com.google.android.googlequicksearchbox"; then
        echo "  OK: Google Search spinloop is disabled"
      else
        echo "  WARNING: Google Search is ENABLED! Risk of 100% CPU battery drain!"
        echo "  Fix with: adb shell pm disable-user --user 0 com.google.android.googlequicksearchbox"
      fi
      
      echo -e "\n[Foreground Window]"
      local fg
      fg=$($ADB shell "dumpsys window | grep -E 'mCurrentFocus' | tail -n 1" | sed 's/^[[:space:]]*//')
      echo "  ''${fg}"
    }

    cmd_tunnels() {
      check_device
      echo "Ensuring ADB tunnels..."
      $ADB forward tcp:4747 tcp:4747
      $ADB reverse tcp:1701 tcp:1701
      $ADB reverse tcp:3389 tcp:3389
      echo "Reverse tunnels active:"
      $ADB reverse --list | sed 's/^/  /'
      echo "Forward tunnels active:"
      $ADB forward --list | sed 's/^/  /'
    }

    # Not `ps | grep -q`: grep exits on the first match, ps dies of SIGPIPE, and
    # pipefail turns a running server into "stopped".
    shizuku_pid() {
      ($ADB shell ps -ef 2>/dev/null || true) | awk '/[s]hizuku_server/ { print $2; exit }'
    }

    cmd_shizuku() {
      check_device
      if [ -n "$(shizuku_pid)" ]; then
        echo "Shizuku server is already running."
      else
        echo "Starting Shizuku server..."
        $ADB shell '
          APK_PATH=$(pm path moe.shizuku.privileged.api 2>/dev/null | cut -d: -f2 | head -n 1)
          if [ -n "$APK_PATH" ]; then
            LIB_DIR="$(dirname "$APK_PATH")/lib/arm64"
            if [ -f "$LIB_DIR/libshizuku.so" ]; then
              "$LIB_DIR/libshizuku.so"
            fi
          fi
        '
        sleep 1
        if [ -n "$(shizuku_pid)" ]; then
          echo "Shizuku server successfully started."
        else
          echo "Failed to start Shizuku server." >&2
          exit 1
        fi
      fi
    }

    cmd_install() {
      check_device
      local target="''${1:-}"
      if [ -z "$target" ]; then
        echo "Usage: matepad install <file.apk | package_id>" >&2
        exit 1
      fi
      
      if [ -f "$target" ]; then
        echo "Installing local APK: $target"
        $ADB install -r -d "$target"
        echo "Installation complete!"
      else
        echo "Treating '$target' as package ID. Fetching via apkeep..."
        local cache_dir="''${XDG_CACHE_HOME:-$HOME/.cache}/apkeep"
        mkdir -p "$cache_dir"
        local dl_dir
        dl_dir=$(mktemp -d "$cache_dir/dl.XXXXXX")
        # shellcheck disable=SC2064
        trap "rm -rf $(printf '%q' "$dl_dir")" EXIT RETURN
        local apk_file="" apkeep_out="" apkeep_rc=0

        apkeep_out=$(${pkgs.apkeep}/bin/apkeep -d f-droid -a "$target" "$dl_dir" 2>&1) || apkeep_rc=$?
        if grep -qi "sha256sum does not match" <<<"$apkeep_out"; then
          echo "ERROR: F-Droid SHA-256 verification failed for $target; refusing to install." >&2
          echo "$apkeep_out" >&2
          rm -rf "$dl_dir"
          exit 1
        fi
        if [ "$apkeep_rc" -eq 0 ]; then
          apk_file=$(find "$dl_dir" -maxdepth 1 -type f -name "''${target}*.apk" -print -quit)
          if [ -n "$apk_file" ]; then
            if ! grep -qF "downloaded successfully!" <<<"$apkeep_out"; then
              echo "ERROR: F-Droid download for $target did not confirm checksum verification; refusing to install." >&2
              echo "$apkeep_out" >&2
              rm -rf "$dl_dir"
              exit 1
            fi
            echo "Downloaded and verified from F-Droid."
          fi
        fi

        if [ -z "$apk_file" ]; then
          rm -rf "''${dl_dir:?}"/*
          apkeep_rc=0
          apkeep_out=$(${pkgs.apkeep}/bin/apkeep -d apk-pure -a "$target" -o "acknowledge_dangers=true" "$dl_dir" 2>&1) || apkeep_rc=$?
          if grep -qiE "sha256sum does not match|invalid checksum" <<<"$apkeep_out"; then
            echo "ERROR: APKPure checksum verification failed for $target; refusing to install." >&2
            echo "$apkeep_out" >&2
            rm -rf "$dl_dir"
            exit 1
          fi
          if [ "$apkeep_rc" -eq 0 ]; then
            apk_file=$(find "$dl_dir" -maxdepth 1 -type f -name "''${target}*.apk" -print -quit)
            if [ -n "$apk_file" ]; then
              echo "Downloaded from APKPure."
            fi
          fi
        fi

        if [ -n "$apk_file" ] && [ -f "$apk_file" ]; then
          echo "Installing $apk_file..."
          $ADB install -r -d "$apk_file"
          echo "Installation complete!"
          rm -rf "$dl_dir"
        else
          rm -rf "$dl_dir"
          echo "Failed to download $target via apkeep. Provide APK file or download via Aurora Store." >&2
          exit 1
        fi
      fi
    }

    cmd_devcheck() {
      check_device
      echo "Granting DevCheck elevated permissions..."
      $ADB shell pm grant flar2.devcheck android.permission.BATTERY_STATS || true
      $ADB shell pm grant flar2.devcheck android.permission.DUMP || true
      $ADB shell pm grant flar2.devcheck android.permission.PACKAGE_USAGE_STATS || true
      $ADB shell cmd appops set flar2.devcheck moe.shizuku.manager.permission.API_V23 allow || true
      echo "Launching DevCheck..."
      $ADB shell monkey -p flar2.devcheck -c android.intent.category.LAUNCHER 1 >/dev/null
      echo "DevCheck running."
    }

    case "''${1:-status}" in
      status) cmd_status ;;
      tunnels) cmd_tunnels ;;
      shizuku) cmd_shizuku ;;
      install) shift; cmd_install "$@" ;;
      devcheck) cmd_devcheck ;;
      help|--help|-h)
        echo "Usage: matepad <command>"
        echo "Commands:"
        echo "  status     - Show tablet battery, thermals, reverse tunnels, and Shizuku status"
        echo "  tunnels    - Ensure reverse tunnels (1701 Weylus, 3389 RDP, 4747 DroidCam) are active"
        echo "  shizuku    - Verify or start the Shizuku privilege server"
        echo "  install    - Headless APK install from local file or package ID via apkeep"
        echo "  devcheck   - Grant diagnostics permissions and launch DevCheck"
        ;;
      *)
        echo "Unknown command: $1. Run 'matepad help' for usage." >&2
        exit 1
        ;;
    esac
  '';

  phoneBin = pkgs.writeShellScriptBin "phone" ''
    set -euo pipefail

    USB_SERIAL="R5CX31EERDT"
    FALLBACK_IP="10.0.0.8"
    IP_CACHE="''${XDG_CACHE_HOME:-$HOME/.cache}/phone-wifi-ip"
    ADB_BIN="${pkgs.android-tools}/bin/adb"
    SERIAL=""

    adb_phone() {
      "$ADB_BIN" -s "$SERIAL" "$@"
    }

    cache_endpoint_ip() {
      local ep="$1"
      local host="''${ep%:*}"
      if [[ "$ep" == *:* && "$host" != *:* ]]; then
        mkdir -p "$(dirname "$IP_CACHE")"
        printf '%s\n' "$host" >"$IP_CACHE"
      fi
    }

    # nixpkgs android-tools builds adb without openscreen mDNS, so query Avahi directly.
    # no-link: nixpkgs android-tools omits the optional openscreen mDNS backend.
    discover_mdns_endpoint() {
      local service="$1"
      local match="''${2:-}"
      (${pkgs.coreutils}/bin/timeout 3 ${pkgs.avahi}/bin/avahi-browse -rpt "$service" 2>/dev/null || true) | awk -F';' -v m="$match" '
        $1 == "=" && (m == "" || index($4, m) > 0) {
          addr = $8
          port = $9
          if (addr != "" && port != "") {
            if (addr !~ /:/) {
              ipv4 = addr ":" port
              exit
            } else if (addr !~ /^fe80:/i && ipv6 == "") {
              ipv6 = "[" addr "]:" port
            }
          }
        }
        END {
          if (ipv4 != "") print ipv4
          else if (ipv6 != "") print ipv6
        }
      '
    }

    check_device() {
      local connected
      connected=$( ("$ADB_BIN" devices 2>/dev/null || true) | awk 'NR > 1 && $2 == "device" { print $1 }' )

      if [ -n "$connected" ] && printf '%s\n' "$connected" | grep -qxF -- "$USB_SERIAL"; then
        SERIAL="$USB_SERIAL"
        return 0
      fi

      local cand dev_serial
      while IFS= read -r cand; do
        [ -n "$cand" ] || continue
        dev_serial=$( (${pkgs.coreutils}/bin/timeout 2 "$ADB_BIN" -s "$cand" shell getprop ro.serialno 2>/dev/null || true) | tr -d '\r\n' )
        if [ "$dev_serial" = "$USB_SERIAL" ]; then
          SERIAL="$cand"
          cache_endpoint_ip "$cand"
          return 0
        fi
      done <<<"$connected"

      local endpoint
      endpoint=$(discover_mdns_endpoint "_adb-tls-connect._tcp" "$USB_SERIAL")
      if [ -n "$endpoint" ] && { [ -z "$connected" ] || ! printf '%s\n' "$connected" | grep -qxF -- "$endpoint"; }; then
        local host="''${endpoint%:*}"
        local stale
        while IFS= read -r stale; do
          [ -n "$stale" ] || continue
          "$ADB_BIN" disconnect "$stale" >/dev/null 2>&1 || true
        done < <( ("$ADB_BIN" devices 2>/dev/null || true) | awk -v h="$host:" 'NR > 1 && $2 == "offline" && index($1, h) == 1 { print $1 }' )

        local connect_out
        connect_out=$(${pkgs.coreutils}/bin/timeout 5 "$ADB_BIN" connect "$endpoint" 2>&1 || true)
        if [[ "$connect_out" == *"connected to "* ]] &&
          ${pkgs.coreutils}/bin/timeout 5 "$ADB_BIN" -s "$endpoint" wait-for-device >/dev/null 2>&1; then
          SERIAL="$endpoint"
          cache_endpoint_ip "$endpoint"
          return 0
        fi
        "$ADB_BIN" disconnect "$endpoint" >/dev/null 2>&1 || true
        if [ -n "$connect_out" ]; then
          echo "$connect_out" >&2
        fi
      fi

      local cached_ip=""
      if [ -r "$IP_CACHE" ]; then
        cached_ip=$(tr -d '\r\n' <"$IP_CACHE" || true)
        [[ "$cached_ip" =~ ^[0-9.]+$ ]] || cached_ip=""
      fi
      local candidates=("$FALLBACK_IP")
      if [ -n "$cached_ip" ] && [ "$cached_ip" != "$FALLBACK_IP" ]; then
        candidates=("$cached_ip" "$FALLBACK_IP")
      fi
      local ip tcp_out
      for ip in "''${candidates[@]}"; do
        if [ -n "$connected" ] && printf '%s\n' "$connected" | grep -qxF -- "$ip:5555"; then
          continue
        fi
        # shellcheck disable=SC2016
        if ${pkgs.coreutils}/bin/timeout 1 ${pkgs.bash}/bin/bash -c 'exec 3<>"/dev/tcp/$1/5555"' _ "$ip" 2>/dev/null; then
          if ("$ADB_BIN" devices 2>/dev/null || true) | awk -v ep="$ip:5555" 'NR > 1 && $1 == ep && $2 == "offline" { found = 1 } END { exit !found }'; then
            "$ADB_BIN" disconnect "$ip:5555" >/dev/null 2>&1 || true
          fi
          tcp_out=$(${pkgs.coreutils}/bin/timeout 5 "$ADB_BIN" connect "$ip:5555" 2>&1 || true)
          if [[ "$tcp_out" == *"connected to "* ]] &&
            ${pkgs.coreutils}/bin/timeout 3 "$ADB_BIN" -s "$ip:5555" wait-for-device >/dev/null 2>&1; then
            dev_serial=$( (${pkgs.coreutils}/bin/timeout 2 "$ADB_BIN" -s "$ip:5555" shell getprop ro.serialno 2>/dev/null || true) | tr -d '\r\n' )
            if [ "$dev_serial" = "$USB_SERIAL" ]; then
              SERIAL="$ip:5555"
              cache_endpoint_ip "$SERIAL"
              return 0
            fi
          fi
          "$ADB_BIN" disconnect "$ip:5555" >/dev/null 2>&1 || true
        fi
      done

      echo "Error: Phone (''${USB_SERIAL}) is not connected via USB or Wi-Fi Wireless Debugging." >&2
      echo "Enable Wireless debugging on the phone (first time: 'phone pair <code>'), or connect USB." >&2
      "$ADB_BIN" devices >&2 || true
      exit 1
    }

    cmd_pair() {
      local arg1="''${1:-}"
      local arg2="''${2:-}"
      if [[ "$arg1" == *:* ]]; then
        "$ADB_BIN" pair "$arg1" ''${arg2:+"$arg2"}
        return 0
      fi

      local endpoint
      endpoint=$(discover_mdns_endpoint "_adb-tls-pairing._tcp" "")
      if [ -z "$endpoint" ]; then
        echo "Error: No Wireless Debugging pairing service found on Wi-Fi." >&2
        echo "Open 'Pair device with pairing code' on the phone, or run: phone pair <ip>:<port> [code]" >&2
        exit 1
      fi
      echo "Pairing with ''${endpoint}..."
      "$ADB_BIN" pair "$endpoint" ''${arg1:+"$arg1"}
    }

    cmd_status() {
      check_device
      local model
      model=$( (adb_phone shell getprop ro.product.model 2>/dev/null || true) | tr -d '\r\n' )
      [ -n "$model" ] || model="$USB_SERIAL"
      echo "=== Samsung Galaxy (''${model} @ ''${SERIAL}) Status ==="

      echo -e "\n[Battery & Power]"
      adb_phone shell dumpsys battery | tr -d '\r' | awk '
        !seen_level && /level:/ { lvl=$2; seen_level=1 }
        !seen_temp && /temperature:/ { temp=$2/10; seen_temp=1 }
        !seen_ac && /AC powered:/ { ac=$3; seen_ac=1 }
        !seen_usb && /USB powered:/ { usb=$3; seen_usb=1 }
        !seen_status && /status:/ { st=($2==5?"Full":( $2==2?"Charging":"Discharging" )); seen_status=1 }
        END { printf "  Status: %s (Level: %s%%, Temp: %.1f°C, AC: %s, USB: %s)\n", st, lvl, temp, ac, usb }
      '

      echo -e "\n[Shizuku Daemon]"
      local pid
      pid=$( (adb_phone shell ps -ef 2>/dev/null || true) | awk '/[s]hizuku_server/ { print $2; exit }' )
      if [ -n "$pid" ]; then
        echo "  Running (PID: ''${pid})"
      else
        echo "  Stopped (Run 'phone shizuku' to start)"
      fi

      echo -e "\n[Foreground Window]"
      local fg
      fg=$( (adb_phone shell "dumpsys window | grep -E 'mCurrentFocus' | tail -n 1" 2>/dev/null || true) | tr -d '\r' | sed 's/^[[:space:]]*//' )
      echo "  ''${fg}"
    }

    cmd_shizuku() {
      check_device
      if [ -n "$( (adb_phone shell ps -ef 2>/dev/null || true) | awk '/[s]hizuku_server/ { print $2; exit }' )" ]; then
        echo "Shizuku server is already running."
      else
        echo "Starting Shizuku server..."
        # shellcheck disable=SC2016
        adb_phone shell '
          APK_PATH=$(pm path moe.shizuku.privileged.api 2>/dev/null | cut -d: -f2 | head -n 1)
          if [ -n "$APK_PATH" ]; then
            LIB_DIR="$(dirname "$APK_PATH")/lib/arm64"
            if [ -f "$LIB_DIR/libshizuku.so" ]; then
              "$LIB_DIR/libshizuku.so"
            fi
          fi
        '
        sleep 1
        if [ -n "$( (adb_phone shell ps -ef 2>/dev/null || true) | awk '/[s]hizuku_server/ { print $2; exit }' )" ]; then
          echo "Shizuku server successfully started."
        else
          echo "Failed to start Shizuku server." >&2
          exit 1
        fi
      fi
    }

    cmd_install() {
      check_device
      local target="''${1:-}"
      if [ -z "$target" ]; then
        echo "Usage: phone install <file.apk | package_id>" >&2
        exit 1
      fi

      if [ -f "$target" ]; then
        echo "Installing local APK: $target"
        adb_phone install -r -d "$target"
        echo "Installation complete!"
      else
        echo "Treating '$target' as package ID. Fetching via apkeep..."
        local cache_dir="''${XDG_CACHE_HOME:-$HOME/.cache}/apkeep"
        mkdir -p "$cache_dir"
        local dl_dir
        dl_dir=$(mktemp -d "$cache_dir/dl.XXXXXX")
        # shellcheck disable=SC2064
        trap "rm -rf $(printf '%q' "$dl_dir")" EXIT RETURN
        local apk_file="" apkeep_out="" apkeep_rc=0

        apkeep_out=$(${pkgs.apkeep}/bin/apkeep -d f-droid -a "$target" "$dl_dir" 2>&1) || apkeep_rc=$?
        if grep -qi "sha256sum does not match" <<<"$apkeep_out"; then
          echo "ERROR: F-Droid SHA-256 verification failed for $target; refusing to install." >&2
          echo "$apkeep_out" >&2
          rm -rf "$dl_dir"
          exit 1
        fi
        if [ "$apkeep_rc" -eq 0 ]; then
          apk_file=$(find "$dl_dir" -maxdepth 1 -type f -name "''${target}*.apk" -print -quit)
          if [ -n "$apk_file" ]; then
            if ! grep -qF "downloaded successfully!" <<<"$apkeep_out"; then
              echo "ERROR: F-Droid download for $target did not confirm checksum verification; refusing to install." >&2
              echo "$apkeep_out" >&2
              rm -rf "$dl_dir"
              exit 1
            fi
            echo "Downloaded and verified from F-Droid."
          fi
        fi

        if [ -z "$apk_file" ]; then
          rm -rf "''${dl_dir:?}"/*
          apkeep_rc=0
          apkeep_out=$(${pkgs.apkeep}/bin/apkeep -d apk-pure -a "$target" -o "acknowledge_dangers=true" "$dl_dir" 2>&1) || apkeep_rc=$?
          if grep -qiE "sha256sum does not match|invalid checksum" <<<"$apkeep_out"; then
            echo "ERROR: APKPure checksum verification failed for $target; refusing to install." >&2
            echo "$apkeep_out" >&2
            rm -rf "$dl_dir"
            exit 1
          fi
          if [ "$apkeep_rc" -eq 0 ]; then
            apk_file=$(find "$dl_dir" -maxdepth 1 -type f -name "''${target}*.apk" -print -quit)
            if [ -n "$apk_file" ]; then
              echo "Downloaded from APKPure."
            fi
          fi
        fi

        if [ -n "$apk_file" ] && [ -f "$apk_file" ]; then
          echo "Installing $apk_file..."
          adb_phone install -r -d "$apk_file"
          echo "Installation complete!"
          rm -rf "$dl_dir"
        else
          rm -rf "$dl_dir"
          echo "Failed to download $target via apkeep." >&2
          exit 1
        fi
      fi
    }

    cmd_scrcpy() {
      check_device
      echo "Launching scrcpy for Phone (''${SERIAL})..."
      ${pkgs.scrcpy}/bin/scrcpy -s "''${SERIAL}" --max-fps 60 --video-bit-rate 16M --stay-awake "$@"
    }

    cmd_webcam() {
      check_device
      if [ ! -e /dev/video10 ]; then
        echo "Error: /dev/video10 not found (enable v4l2loopback / webcam module)." >&2
        exit 1
      fi
      echo "Streaming Phone (''${SERIAL}) camera to /dev/video10 (DroidCam)..."
      ${pkgs.scrcpy}/bin/scrcpy -s "''${SERIAL}" \
        --v4l2-sink=/dev/video10 \
        --video-source=camera \
        --camera-facing=front \
        --camera-size=1920x1080 \
        --no-audio \
        --no-window \
        "$@"
    }

    cmd_devcheck() {
      check_device
      echo "Granting DevCheck elevated permissions..."
      adb_phone shell pm grant flar2.devcheck android.permission.BATTERY_STATS || true
      adb_phone shell pm grant flar2.devcheck android.permission.DUMP || true
      adb_phone shell pm grant flar2.devcheck android.permission.PACKAGE_USAGE_STATS || true
      adb_phone shell cmd appops set flar2.devcheck moe.shizuku.manager.permission.API_V23 allow || true
      echo "Launching DevCheck..."
      adb_phone shell monkey -p flar2.devcheck -c android.intent.category.LAUNCHER 1 >/dev/null
      echo "DevCheck running."
    }

    case "''${1:-status}" in
      status) cmd_status ;;
      pair) shift; cmd_pair "$@" ;;
      shizuku) cmd_shizuku ;;
      install) shift; cmd_install "$@" ;;
      scrcpy) shift; cmd_scrcpy "$@" ;;
      webcam) shift; cmd_webcam "$@" ;;
      devcheck) cmd_devcheck ;;
      help|--help|-h)
        echo "Usage: phone <command>"
        echo "Commands:"
        echo "  status     - Show phone battery, thermals, Shizuku, and foreground app"
        echo "  pair       - Pair Android Wireless Debugging via mDNS ([code] or <ip:port> [code])"
        echo "  shizuku    - Verify or start the Shizuku privilege server"
        echo "  install    - Headless APK install from local file or package ID via apkeep"
        echo "  scrcpy     - Launch scrcpy screen mirror"
        echo "  webcam     - Stream phone front camera to /dev/video10 (DroidCam)"
        echo "  devcheck   - Grant diagnostics permissions and launch DevCheck"
        ;;
      *)
        echo "Unknown command: $1. Run 'phone help' for usage." >&2
        exit 1
        ;;
    esac
  '';
in
{
  options.modules.android = {
    enable = lib.mkEnableOption "Android user tools (apkeep, matepad/phone CLIs, mobile fleet management)";
  };

  config = lib.mkIf cfg.enable {
    home = {
      packages = [
        pkgs.apkeep
        matepadBin
        phoneBin
      ];

      shellAliases = {
        tablet-status = "matepad status";
        phone-status = "phone status";
      };
    };
  };
}
