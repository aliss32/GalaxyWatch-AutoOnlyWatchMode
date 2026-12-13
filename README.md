# GalaxyWatch-AutoOnlyWatchMode (WatchOnlyAuto)

Automatically switches a Samsung Galaxy Watch (Wear OS) into **Watch Only** mode **60 minutes** after you take it off your wrist.

## How It Works

- **Off-body wrist detection:** Listens to the hardware wake-up off-body sensor (`Sensor.TYPE_LOW_LATENCY_OFFBODY_DETECT`, no runtime permission required).
- **Strap-shift protection (debounce):** Waits **5 seconds** after detecting removal before arming the timer so brief looseness while wearing the watch never triggers a false countdown.
- **Exact scheduling:** Uses `AlarmManager.setExactAndAllowWhileIdle` (`SCHEDULE_EXACT_ALARM`) so the countdown fires accurately at **60 minutes** even in Doze mode.
- **Charging awareness:** Automatically cancels any pending countdown when placed on a charger, and starts the 60-minute countdown if removed from the charger while remaining off-wrist.
- **Automatic activation:** At 60 minutes, wakes the screen, opens Samsung's Watch Only screen (`com.samsung.android.watch.ACTION_WATCH_ONLY`), scrolls down, and taps the apply button (`btn_apply`) through an Android Accessibility Service.
- **Exiting Watch Only mode:** Press and hold the watch's Home button or place the watch on its charger (standard Galaxy Watch behavior).

## Requirements

- Samsung Galaxy Watch running Wear OS (Android 11 / API 30+, tested on Galaxy Watch7 `SM-L310`).
- **PIN / Pattern screen lock disabled** on the watch (the Accessibility Service cannot click the Watch Only confirmation behind a locked screen).
- [Android Platform Tools (`adb`)](https://developer.android.com/tools/releases/platform-tools) on Windows, macOS, or Linux for one-time setup.

## Quick Installation (Recommended)

1. Download **`WatchOnlyAuto.apk`** and the setup script for your OS from the [Releases](https://github.com/aliss32/GalaxyWatch-AutoOnlyWatchMode/releases) page into the same folder:
   - Windows: **`install.bat`**
   - Linux / macOS: **`install.sh`**
2. On your watch:
   - Disable PIN / Pattern lock (**Settings → Security and privacy → Lock type → None**).
   - Enable Developer options (**Settings → About watch → Software information → tap Software version 7 times**).
   - Open **Settings → Developer options → Wireless debugging**, enable it, and tap **Pair new device**.
3. Run the installer script:
   - **Windows:** Double-click `install.bat` (or run it in Command Prompt).
   - **Linux / macOS:**
     ```bash
     chmod +x install.sh
     ./install.sh
     ```
4. Enter the **IP:Port** (or IP and Pairing Port separately) and the **6-digit Pairing Code** shown on the watch.

The script will automatically:
- Pair and connect to the watch over Wireless ADB (via mDNS, with a manual connection-port fallback if mDNS is blocked on your network),
- Install `WatchOnlyAuto.apk`,
- Whitelist `com.woauto` from Doze battery optimization,
- Grant `SYSTEM_ALERT_WINDOW` and `SCHEDULE_EXACT_ALARM`,
- Enable `com.woauto/com.woauto.WoService` in Accessibility Services without overwriting existing services,
- Print live verification logs (`WOAuto`).

## Manual ADB Setup

If you prefer running the commands yourself after connecting your watch via `adb`:

```bash
adb install -r WatchOnlyAuto.apk
adb shell dumpsys deviceidle whitelist +com.woauto
adb shell appops set com.woauto SYSTEM_ALERT_WINDOW allow
adb shell appops set com.woauto SCHEDULE_EXACT_ALARM allow

# Enable Accessibility Service (preserve any existing services if already set)
adb shell settings put secure enabled_accessibility_services com.woauto/com.woauto.WoService
adb shell settings put secure accessibility_enabled 1
```

## Checking Status & Testing

- **On the watch:** Open the **WatchOnlyAuto** app to see live status (`Service`, `Wrist`, `Exact alarm`, `Delay`).
- **Via ADB:**
  ```bash
  # Log current service and sensor state
  adb shell am broadcast -a com.woauto.STATUS -p com.woauto
  adb logcat -d -s WOAuto:V

  # Test with a 60-second timer (only fires if off-wrist and not charging)
  adb shell am broadcast -a com.woauto.TEST -p com.woauto --ei s 60

  # Test with a 15-second timer even while wearing the watch
  adb shell am broadcast -a com.woauto.TEST -p com.woauto --ei s 15 --ez force true

  # Trigger Watch Only mode immediately
  adb shell am broadcast -a com.woauto.TEST -p com.woauto
  ```

## Customizing the Delay / Building from Source

The countdown duration is controlled by `DELAY_MS` in [`app/src/main/java/com/woauto/WoService.kt`](app/src/main/java/com/woauto/WoService.kt):

```kotlin
const val DELAY_MS = 60L * 60 * 1000L
const val DEBOUNCE_MS = 5L * 1000L
```

Build locally with JDK 17 + Android SDK + Gradle 8.9:

```bash
gradle assembleDebug --no-daemon
```

Or push/dispatch the included GitHub Actions workflow (`.github/workflows/build.yml`) to build `app-debug.apk` automatically.

## Uninstall

```bash
adb uninstall com.woauto
```
