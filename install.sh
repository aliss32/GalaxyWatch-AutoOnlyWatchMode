#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "============================================================"
echo "  WatchOnlyAuto - Galaxy Watch Installer and Setup Script"
echo "============================================================"
echo

# 1. Locate ADB
ADB=""
if command -v adb >/dev/null 2>&1; then
    ADB="$(command -v adb)"
elif [ -x "$SCRIPT_DIR/adb" ]; then
    ADB="$SCRIPT_DIR/adb"
elif [ -x "$SCRIPT_DIR/platform-tools/adb" ]; then
    ADB="$SCRIPT_DIR/platform-tools/adb"
elif [ -x "${HOME}/Android/Sdk/platform-tools/adb" ]; then
    ADB="${HOME}/Android/Sdk/platform-tools/adb"
elif [ -x "${HOME}/Library/Android/sdk/platform-tools/adb" ]; then
    ADB="${HOME}/Library/Android/sdk/platform-tools/adb"
fi

if [ -z "$ADB" ]; then
    echo "[ERROR] adb not found."
    echo "Please install Android Platform Tools and try again:"
    echo "  https://developer.android.com/tools/releases/platform-tools"
    exit 1
fi
echo "[OK] ADB: $ADB"

# 2. Locate APK
APK_PATH=""
if [ "${1:-}" != "" ] && [ -f "${1:-}" ]; then
    APK_PATH="$1"
elif [ -f "$SCRIPT_DIR/WatchOnlyAuto.apk" ]; then
    APK_PATH="$SCRIPT_DIR/WatchOnlyAuto.apk"
elif [ -f "$SCRIPT_DIR/app-debug.apk" ]; then
    APK_PATH="$SCRIPT_DIR/app-debug.apk"
elif [ -f "$SCRIPT_DIR/app/build/outputs/apk/debug/app-debug.apk" ]; then
    APK_PATH="$SCRIPT_DIR/app/build/outputs/apk/debug/app-debug.apk"
else
    echo
    echo "[INFO] APK not found automatically (WatchOnlyAuto.apk or app-debug.apk)."
    read -r -p "Enter APK file path: " APK_PATH
    APK_PATH="${APK_PATH%\"}"
    APK_PATH="${APK_PATH#\"}"
    APK_PATH="${APK_PATH%\'}"
    APK_PATH="${APK_PATH#\'}"
fi

if [ ! -f "$APK_PATH" ]; then
    echo "[ERROR] APK file not found: $APK_PATH"
    exit 1
fi
echo "[OK] APK: $APK_PATH"
echo

find_watch_serial() {
    local target_ip="${1:-}"
    local serial=""
    local ip_dev=""
    local tls_dev=""
    local last_dev=""
    local count=0

    while read -r dev state _; do
        [ "$state" = "device" ] || continue
        count=$((count + 1))
        last_dev="$dev"
        case "$dev" in
            *_adb-tls-connect._tcp*) tls_dev="$dev" ;;
        esac
        if [ -n "$target_ip" ]; then
            case "$dev" in
                "${target_ip}:"*) ip_dev="$dev" ;;
            esac
        fi
    done < <("$ADB" devices | tail -n +2 | tr -d '\r')

    if [ -n "$ip_dev" ]; then
        serial="$ip_dev"
    elif [ -n "$tls_dev" ]; then
        serial="$tls_dev"
    elif [ "$count" -eq 1 ]; then
        serial="$last_dev"
    elif [ "$count" -gt 1 ]; then
        echo >&2
        echo "[INFO] Multiple ADB devices detected:" >&2
        "$ADB" devices >&2
        read -r -p "Enter the watch device serial (left column): " serial
    fi
    printf '%s' "$serial"
}

# 3. Wireless Debugging pairing and auto-connect
echo "On your watch: Settings > Developer options > Wireless debugging"
echo 'If pairing for the first time, open "Pair new device" and enter IP, Port, and Code below.'
echo
read -r -p "Watch IP or Pair IP:Port (e.g. 192.168.1.26 or 192.168.1.26:40041) [leave blank if already connected]: " WATCH_IP

SERIAL=""
if [ -n "$WATCH_IP" ]; then
    PAIR_PORT=""
    if [[ "$WATCH_IP" == *:* ]]; then
        PAIR_PORT="${WATCH_IP#*:}"
        WATCH_IP="${WATCH_IP%%:*}"
    else
        read -r -p "Pairing Port (e.g. 40041) [leave blank if already paired]: " PAIR_PORT
    fi

    if [ -n "$PAIR_PORT" ]; then
        read -r -p "6-digit Pairing Code (e.g. 444040): " PAIR_CODE
        if [ -z "$PAIR_CODE" ]; then
            echo "[ERROR] Pairing code cannot be empty."
            exit 1
        fi
        echo
        echo "[*] Pairing with ${WATCH_IP}:${PAIR_PORT} ..."
        "$ADB" pair "${WATCH_IP}:${PAIR_PORT}" "$PAIR_CODE"
        echo "[OK] Paired successfully. Waiting for automatic connection..."
        sleep 3
    fi

    SERIAL="$(find_watch_serial "$WATCH_IP")"

    if [ -z "$SERIAL" ]; then
        echo "[*] Discovering watch port via mDNS..."
        MDNS_ADDR="$("$ADB" mdns services 2>/dev/null | tr -d '\r' | awk -v ip="${WATCH_IP}:" '$2 ~ /_adb-tls-connect\._tcp/ && index($3, ip) == 1 { print $3; exit }')"
        if [ -n "$MDNS_ADDR" ]; then
            echo "[*] Found $MDNS_ADDR - connecting..."
            "$ADB" connect "$MDNS_ADDR" || true
            sleep 2
            SERIAL="$(find_watch_serial "$WATCH_IP")"
        fi
    fi

    if [ -z "$SERIAL" ]; then
        echo
        echo "[INFO] Automatic mDNS connection was not detected."
        read -r -p "Enter the Connection Port shown on the main Wireless debugging screen (e.g. 36925): " CONN_PORT
        if [ -z "$CONN_PORT" ]; then
            echo "[ERROR] Connection port cannot be empty."
            exit 1
        fi
        "$ADB" connect "${WATCH_IP}:${CONN_PORT}"
        sleep 2
        SERIAL="$(find_watch_serial "$WATCH_IP")"
    fi
else
    SERIAL="$(find_watch_serial "")"
fi

if [ -z "$SERIAL" ]; then
    echo "[ERROR] No connected watch found. Output of 'adb devices':"
    "$ADB" devices
    exit 1
fi

echo
echo "[OK] Target device: $SERIAL"
echo

# 4. Clear logcat and install APK
"$ADB" -s "$SERIAL" logcat -c >/dev/null 2>&1 || true
echo "[*] Installing APK..."
"$ADB" -s "$SERIAL" install -r "$APK_PATH"

# 5. Grant permissions and Doze whitelist
echo "[*] Granting required permissions..."
"$ADB" -s "$SERIAL" shell dumpsys deviceidle whitelist +com.woauto
"$ADB" -s "$SERIAL" shell appops set com.woauto SYSTEM_ALERT_WINDOW allow
"$ADB" -s "$SERIAL" shell appops set com.woauto SCHEDULE_EXACT_ALARM allow

# 6. Enable Accessibility Service without overwriting existing services
echo "[*] Enabling Accessibility Service..."
SVC="com.woauto/com.woauto.WoService"
CUR_A11Y="$("$ADB" -s "$SERIAL" shell settings get secure enabled_accessibility_services | tr -d '\r')"

if [ -z "$CUR_A11Y" ] || [ "$CUR_A11Y" = "null" ]; then
    NEW_A11Y="$SVC"
elif [[ "$CUR_A11Y" == *"$SVC"* ]]; then
    NEW_A11Y="$CUR_A11Y"
else
    NEW_A11Y="${CUR_A11Y}:${SVC}"
fi
"$ADB" -s "$SERIAL" shell settings put secure enabled_accessibility_services "$NEW_A11Y"
"$ADB" -s "$SERIAL" shell settings put secure accessibility_enabled 1

# 7. Verify installation and live service status
sleep 2
echo
echo "==================== VERIFICATION ===================="
"$ADB" -s "$SERIAL" shell appops get com.woauto SCHEDULE_EXACT_ALARM
"$ADB" -s "$SERIAL" shell appops get com.woauto SYSTEM_ALERT_WINDOW
echo "Enabled accessibility services:"
"$ADB" -s "$SERIAL" shell settings get secure enabled_accessibility_services
"$ADB" -s "$SERIAL" shell am broadcast -a com.woauto.STATUS -p com.woauto >/dev/null 2>&1 || true
sleep 1
echo "Service logs (WOAuto):"
"$ADB" -s "$SERIAL" logcat -d -s WOAuto:V || true
echo "======================================================"
echo
echo "[DONE] Installation and permissions completed successfully."
echo "Note: Disable PIN/Pattern lock on the watch for automatic Watch Only mode."
