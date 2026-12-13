@echo off
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 >nul 2>&1

echo ============================================================
echo   WatchOnlyAuto - Galaxy Watch Installer and Setup Script
echo ============================================================
echo.

set "TMP_DEV=%TEMP%\woauto_dev_%RANDOM%.tmp"
set "TMP_MDNS=%TEMP%\woauto_mdns_%RANDOM%.tmp"
set "TMP_A11Y=%TEMP%\woauto_a11y_%RANDOM%.tmp"

:: 1. Locate ADB
set "ADB="
where adb >nul 2>&1 && set "ADB=adb"
if not defined ADB if exist "%~dp0adb.exe" set "ADB=%~dp0adb.exe"
if not defined ADB if exist "%~dp0platform-tools\adb.exe" set "ADB=%~dp0platform-tools\adb.exe"
if not defined ADB if exist "%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe" set "ADB=%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe"

if not defined ADB (
    echo [ERROR] adb.exe not found.
    echo Please download Android Platform Tools and place adb.exe in PATH or in this folder:
    echo   https://developer.android.com/tools/releases/platform-tools
    echo.
    goto :FAIL
)
echo [OK] ADB: %ADB%

:: 2. Locate APK
set "APK_PATH="
if not "%~1"=="" if exist "%~1" set "APK_PATH=%~1"
if not defined APK_PATH if exist "%~dp0WatchOnlyAuto.apk" set "APK_PATH=%~dp0WatchOnlyAuto.apk"
if not defined APK_PATH if exist "%~dp0app-debug.apk" set "APK_PATH=%~dp0app-debug.apk"
if not defined APK_PATH if exist "%~dp0app\build\outputs\apk\debug\app-debug.apk" set "APK_PATH=%~dp0app\build\outputs\apk\debug\app-debug.apk"

if not defined APK_PATH (
    echo.
    echo [INFO] APK not found automatically ^(WatchOnlyAuto.apk or app-debug.apk^).
    set /p "APK_PATH=Enter APK path or drag and drop the APK here, then press Enter: "
    set "APK_PATH=!APK_PATH:"=!"
)
if not exist "!APK_PATH!" (
    echo [ERROR] APK file not found: !APK_PATH!
    goto :FAIL
)
echo [OK] APK: !APK_PATH!
echo.

:: 3. Wireless Debugging pairing and auto-connect
echo On your watch: Settings ^> Developer options ^> Wireless debugging
echo If pairing for the first time, open "Pair new device" and enter IP, Port, and Code below.
echo.
set "WATCH_IP="
set "PAIR_PORT="
set /p "WATCH_IP=Watch IP or Pair IP:Port (e.g. 192.168.1.26 or 192.168.1.26:40041) [leave blank if already connected]: "

if defined WATCH_IP (
    echo !WATCH_IP! | findstr ":" >nul && (
        for /f "tokens=1,2 delims=:" %%I in ("!WATCH_IP!") do (
            set "WATCH_IP=%%I"
            set "PAIR_PORT=%%J"
        )
    )
    if not defined PAIR_PORT (
        set /p "PAIR_PORT=Pairing Port (e.g. 40041) [leave blank if already paired]: "
    )
    if defined PAIR_PORT (
        set "PAIR_CODE="
        set /p "PAIR_CODE=6-digit Pairing Code (e.g. 444040): "
        if not defined PAIR_CODE (
            echo [ERROR] Pairing code cannot be empty.
            goto :FAIL
        )
        echo.
        echo [*] Pairing with !WATCH_IP!:!PAIR_PORT! ...
        "%ADB%" pair "!WATCH_IP!:!PAIR_PORT!" "!PAIR_CODE!"
        if errorlevel 1 (
            echo [ERROR] Pairing failed. Check the IP, port, and code and try again.
            goto :FAIL
        )
        echo [OK] Paired successfully. Waiting for automatic connection...
        timeout /t 3 /nobreak >nul
    )

    :: Check if watch auto-connected via mDNS
    call :FIND_WATCH_SERIAL "!WATCH_IP!"

    :: If not yet listed in adb devices, look up the TLS connect port via mDNS
    if not defined SERIAL (
        echo [*] Discovering watch port via mDNS...
        "%ADB%" mdns services > "%TMP_MDNS%" 2>nul
        set "MDNS_ADDR="
        for /f "usebackq tokens=1,2,3" %%A in ("%TMP_MDNS%") do (
            echo %%B | findstr /i "_adb-tls-connect._tcp" >nul && (
                echo %%C | findstr /b /c:"!WATCH_IP!:" >nul && set "MDNS_ADDR=%%C"
            )
        )
        if defined MDNS_ADDR (
            echo [*] Found !MDNS_ADDR! - connecting...
            "%ADB%" connect "!MDNS_ADDR!"
            timeout /t 2 /nobreak >nul
            call :FIND_WATCH_SERIAL "!WATCH_IP!"
        )
    )

    :: Fallback: ask for the main Wireless Debugging connection port
    if not defined SERIAL (
        echo.
        echo [INFO] Automatic mDNS connection was not detected.
        set "CONN_PORT="
        set /p "CONN_PORT=Enter the Connection Port shown on the main Wireless debugging screen (e.g. 36925): "
        if not defined CONN_PORT (
            echo [ERROR] Connection port cannot be empty.
            goto :FAIL
        )
        "%ADB%" connect "!WATCH_IP!:!CONN_PORT!"
        if errorlevel 1 (
            echo [ERROR] Failed to connect to !WATCH_IP!:!CONN_PORT!.
            goto :FAIL
        )
        timeout /t 2 /nobreak >nul
        call :FIND_WATCH_SERIAL "!WATCH_IP!"
    )
) else (
    call :FIND_WATCH_SERIAL ""
)

if not defined SERIAL (
    echo [ERROR] No connected watch found. Output of "adb devices":
    "%ADB%" devices
    goto :FAIL
)

echo.
echo [OK] Target device: !SERIAL!
echo.

:: 4. Clear logcat and install APK
"%ADB%" -s "!SERIAL!" logcat -c >nul 2>&1
echo [*] Installing APK...
"%ADB%" -s "!SERIAL!" install -r "!APK_PATH!"
if errorlevel 1 (
    echo [ERROR] APK installation failed.
    goto :FAIL
)

:: 5. Grant permissions and Doze whitelist
echo [*] Granting required permissions...
"%ADB%" -s "!SERIAL!" shell dumpsys deviceidle whitelist +com.woauto
if errorlevel 1 (
    echo [ERROR] Failed to add package to Doze whitelist.
    goto :FAIL
)
"%ADB%" -s "!SERIAL!" shell appops set com.woauto SYSTEM_ALERT_WINDOW allow
if errorlevel 1 (
    echo [ERROR] Failed to grant SYSTEM_ALERT_WINDOW.
    goto :FAIL
)
"%ADB%" -s "!SERIAL!" shell appops set com.woauto SCHEDULE_EXACT_ALARM allow
if errorlevel 1 (
    echo [ERROR] Failed to grant SCHEDULE_EXACT_ALARM.
    goto :FAIL
)

:: 6. Enable Accessibility Service without overwriting existing services
echo [*] Enabling Accessibility Service...
set "SVC=com.woauto/com.woauto.WoService"
set "CUR_A11Y="
"%ADB%" -s "!SERIAL!" shell settings get secure enabled_accessibility_services > "%TMP_A11Y%" 2>nul
if exist "%TMP_A11Y%" (
    for /f "usebackq delims=" %%A in ("%TMP_A11Y%") do (
        if not defined CUR_A11Y set "CUR_A11Y=%%A"
    )
)
if not defined CUR_A11Y set "CUR_A11Y=null"

if /i "!CUR_A11Y!"=="null" (
    set "NEW_A11Y=%SVC%"
) else (
    echo !CUR_A11Y! | findstr /i /c:"%SVC%" >nul
    if errorlevel 1 (
        set "NEW_A11Y=!CUR_A11Y!:%SVC%"
    ) else (
        set "NEW_A11Y=!CUR_A11Y!"
    )
)
"%ADB%" -s "!SERIAL!" shell settings put secure enabled_accessibility_services "!NEW_A11Y!"
if errorlevel 1 (
    echo [ERROR] Failed to update enabled_accessibility_services.
    goto :FAIL
)
"%ADB%" -s "!SERIAL!" shell settings put secure accessibility_enabled 1
if errorlevel 1 (
    echo [ERROR] Failed to enable accessibility_enabled.
    goto :FAIL
)

:: 7. Verify installation and live service status
timeout /t 2 /nobreak >nul
echo.
echo ==================== VERIFICATION ====================
"%ADB%" -s "!SERIAL!" shell appops get com.woauto SCHEDULE_EXACT_ALARM
"%ADB%" -s "!SERIAL!" shell appops get com.woauto SYSTEM_ALERT_WINDOW
echo Enabled accessibility services:
"%ADB%" -s "!SERIAL!" shell settings get secure enabled_accessibility_services
"%ADB%" -s "!SERIAL!" shell am broadcast -a com.woauto.STATUS -p com.woauto >nul 2>&1
timeout /t 1 /nobreak >nul
echo Service logs ^(WOAuto^):
"%ADB%" -s "!SERIAL!" logcat -d -s WOAuto:V
echo ======================================================
echo.
echo [DONE] Installation and permissions completed successfully.
echo Note: Disable PIN/Pattern lock on the watch for automatic Watch Only mode.
echo.
call :CLEANUP
pause
exit /b 0

:FAIL
call :CLEANUP
echo.
pause
exit /b 1

:CLEANUP
if exist "%TMP_DEV%" del /f /q "%TMP_DEV%" >nul 2>&1
if exist "%TMP_MDNS%" del /f /q "%TMP_MDNS%" >nul 2>&1
if exist "%TMP_A11Y%" del /f /q "%TMP_A11Y%" >nul 2>&1
goto :eof

:: ------------------------------------------------------------
:: Helper: Find connected watch serial
:: ------------------------------------------------------------
:FIND_WATCH_SERIAL
set "TARGET_IP=%~1"
set "SERIAL="
set "DEV_COUNT=0"
set "LAST_DEV="
set "TLS_DEV="
set "IP_DEV="

"%ADB%" devices > "%TMP_DEV%" 2>nul
for /f "usebackq skip=1 tokens=1,2" %%A in ("%TMP_DEV%") do (
    if "%%B"=="device" (
        set /a DEV_COUNT+=1
        set "LAST_DEV=%%A"
        echo %%A | findstr /i "_adb-tls-connect._tcp" >nul && set "TLS_DEV=%%A"
        if defined TARGET_IP (
            echo %%A | findstr /b /c:"!TARGET_IP!:" >nul && set "IP_DEV=%%A"
        )
    )
)

if defined IP_DEV (
    set "SERIAL=!IP_DEV!"
    goto :eof
)
if defined TLS_DEV (
    set "SERIAL=!TLS_DEV!"
    goto :eof
)
if !DEV_COUNT! EQU 1 (
    set "SERIAL=!LAST_DEV!"
    goto :eof
)
if !DEV_COUNT! GTR 1 (
    echo.
    echo [INFO] Multiple ADB devices detected:
    "%ADB%" devices
    set /p "SERIAL=Enter the watch device serial ^(left column^): "
)
goto :eof
