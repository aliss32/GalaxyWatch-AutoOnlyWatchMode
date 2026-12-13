#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "============================================================"
echo "  WatchOnlyAuto - Galaxy Watch Kurulum ve Izin Scripti"
echo "============================================================"
echo

# 1. ADB aracini bul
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
    echo "[HATA] adb bulunamadi!"
    echo "Android Platform Tools kurun ve tekrar deneyin:"
    echo "  https://developer.android.com/tools/releases/platform-tools"
    exit 1
fi
echo "[OK] ADB: $ADB"

# 2. APK dosyasini bul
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
    echo "[BILGI] APK dosyasi otomatik bulunamadi (WatchOnlyAuto.apk veya app-debug.apk)."
    read -r -p "APK dosya yolunu girin: " APK_PATH
    APK_PATH="${APK_PATH%\"}"
    APK_PATH="${APK_PATH#\"}"
    APK_PATH="${APK_PATH%\'}"
    APK_PATH="${APK_PATH#\'}"
fi

if [ ! -f "$APK_PATH" ]; then
    echo "[HATA] APK dosyasi bulunamadi: $APK_PATH"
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
        echo "[BILGI] Birden fazla ADB cihazi bagli:" >&2
        "$ADB" devices >&2
        read -r -p "Saatin cihaz kimligini (sol sutun) girin: " serial
    fi
    printf '%s' "$serial"
}

# 3. Kablosuz hata ayiklama bilgileri
echo "Saatte: Ayarlar > Gelistirici secenekleri > Kablosuz hata ayiklama"
echo 'Ilk kez baglaniyorsaniz "Yeni cihaz esle" ekranindaki IP, Port ve Kodu girin.'
echo
read -r -p "Saat IP veya Pair IP:Port (orn: 192.168.1.26 veya 192.168.1.26:40041) [zaten bagliysa bos Enter]: " WATCH_IP

SERIAL=""
if [ -n "$WATCH_IP" ]; then
    PAIR_PORT=""
    if [[ "$WATCH_IP" == *:* ]]; then
        PAIR_PORT="${WATCH_IP#*:}"
        WATCH_IP="${WATCH_IP%%:*}"
    else
        read -r -p "Eslestirme (Pair) Portu (orn: 40041) [zaten esliyse bos Enter]: " PAIR_PORT
    fi
    if [ -n "$PAIR_PORT" ]; then
        read -r -p "6 haneli Eslestirme Kodu (orn: 444040): " PAIR_CODE
        if [ -z "$PAIR_CODE" ]; then
            echo "[HATA] Eslestirme kodu bos olamaz."
            exit 1
        fi
        echo
        echo "[*] Eslestiriliyor: ${WATCH_IP}:${PAIR_PORT} ..."
        "$ADB" pair "${WATCH_IP}:${PAIR_PORT}" "$PAIR_CODE"
        echo "[OK] Eslestirme basarili! Otomatik baglanti bekleniyor..."
        sleep 3
    fi

    SERIAL="$(find_watch_serial "$WATCH_IP")"

    if [ -z "$SERIAL" ]; then
        echo "[*] mDNS uzerinden saat portu araniyor..."
        MDNS_ADDR="$("$ADB" mdns services 2>/dev/null | tr -d '\r' | awk -v ip="${WATCH_IP}:" '$2 ~ /_adb-tls-connect\._tcp/ && index($3, ip) == 1 { print $3; exit }')"
        if [ -n "$MDNS_ADDR" ]; then
            echo "[*] Bulundu: $MDNS_ADDR - baglaniliyor..."
            "$ADB" connect "$MDNS_ADDR" || true
            sleep 2
            SERIAL="$(find_watch_serial "$WATCH_IP")"
        fi
    fi

    if [ -z "$SERIAL" ]; then
        echo
        echo "[BILGI] Otomatik baglanti kurulamadi (agda mDNS engelli olabilir)."
        read -r -p "Kablosuz hata ayiklama ana ekranindaki Baglanti Portunu girin (orn: 36925): " CONN_PORT
        if [ -z "$CONN_PORT" ]; then
            echo "[HATA] Baglanti portu girilmedi."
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
    echo "[HATA] Bagli saat bulunamadi. 'adb devices' ciktisi:"
    "$ADB" devices
    exit 1
fi

echo
echo "[OK] Secilen cihaz: $SERIAL"
echo

# 4. APK Kurulumu
echo "[*] APK kuruluyor..."
"$ADB" -s "$SERIAL" install -r "$APK_PATH"

# 5. Gerekli izinler ve Doze beyaz listesi
echo "[*] Gerekli izinler veriliyor..."
"$ADB" -s "$SERIAL" shell dumpsys deviceidle whitelist +com.woauto
"$ADB" -s "$SERIAL" shell appops set com.woauto SYSTEM_ALERT_WINDOW allow
"$ADB" -s "$SERIAL" shell appops set com.woauto SCHEDULE_EXACT_ALARM allow

# 6. Erisilebilirlik servisini mevcut servisleri bozmadan etkinlestir
echo "[*] Erisilebilirlik servisi etkinlestiriliyor..."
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

# 7. Dogrulama
sleep 2
echo
echo "==================== DOGRULAMA ===================="
"$ADB" -s "$SERIAL" shell appops get com.woauto SCHEDULE_EXACT_ALARM
"$ADB" -s "$SERIAL" shell appops get com.woauto SYSTEM_ALERT_WINDOW
echo "Erisilebilirlik:"
"$ADB" -s "$SERIAL" shell settings get secure enabled_accessibility_services
"$ADB" -s "$SERIAL" shell am broadcast -a com.woauto.STATUS -p com.woauto >/dev/null 2>&1 || true
sleep 1
echo "Servis loglari (WOAuto):"
"$ADB" -s "$SERIAL" logcat -d -t 10 -s WOAuto:V || true
echo "==================================================="
echo
echo "[TAMAMLANDI] Kurulum ve izinler basariyla tamamlandi!"
echo "Not: Otomatik Sadece Saat modu icin saatte PIN/Desen kilidi kapali olmalidir."
