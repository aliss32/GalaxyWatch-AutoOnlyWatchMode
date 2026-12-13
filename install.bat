@echo off
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 >nul 2>&1

echo ============================================================
echo   WatchOnlyAuto - Galaxy Watch Kurulum ve Izin Scripti
echo ============================================================
echo.

:: 1. ADB aracini bul
set "ADB="
where adb >nul 2>&1 && set "ADB=adb"
if not defined ADB if exist "%~dp0adb.exe" set "ADB=%~dp0adb.exe"
if not defined ADB if exist "%~dp0platform-tools\adb.exe" set "ADB=%~dp0platform-tools\adb.exe"
if not defined ADB if exist "%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe" set "ADB=%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe"

if not defined ADB (
    echo [HATA] adb.exe bulunamadi!
    echo Android Platform Tools indirin ve adb.exe'yi PATH'e veya bu klasore koyun:
    echo   https://developer.android.com/tools/releases/platform-tools
    echo.
    pause
    exit /b 1
)
echo [OK] ADB: %ADB%

:: 2. APK dosyasini bul
set "APK_PATH="
if not "%~1"=="" if exist "%~1" set "APK_PATH=%~1"
if not defined APK_PATH if exist "%~dp0WatchOnlyAuto.apk" set "APK_PATH=%~dp0WatchOnlyAuto.apk"
if not defined APK_PATH if exist "%~dp0app-debug.apk" set "APK_PATH=%~dp0app-debug.apk"
if not defined APK_PATH if exist "%~dp0app\build\outputs\apk\debug\app-debug.apk" set "APK_PATH=%~dp0app\build\outputs\apk\debug\app-debug.apk"

if not defined APK_PATH (
    echo.
    echo [BILGI] APK dosyasi otomatik bulunamadi ^(WatchOnlyAuto.apk veya app-debug.apk^).
    set /p "APK_PATH=APK dosya yolunu girin veya pencereye surukleyip Enter'a basin: "
    set "APK_PATH=!APK_PATH:"=!"
)
if not exist "!APK_PATH!" (
    echo [HATA] APK dosyasi bulunamadi: !APK_PATH!
    pause
    exit /b 1
)
echo [OK] APK: !APK_PATH!
echo.

:: 3. Kablosuz hata ayiklama bilgileri
echo Saatte: Ayarlar ^> Gelistirici secenekleri ^> Kablosuz hata ayiklama
echo Ilk kez baglaniyorsaniz "Yeni cihaz esle" ekranindaki IP, Port ve Kodu girin.
echo.
set "WATCH_IP="
set "PAIR_PORT="
set /p "WATCH_IP=Saat IP veya Pair IP:Port (orn: 192.168.1.26 veya 192.168.1.26:40041) [zaten bagliysa bos Enter]: "

if defined WATCH_IP (
    echo !WATCH_IP! | findstr ":" >nul && (
        for /f "tokens=1,2 delims=:" %%I in ("!WATCH_IP!") do (
            set "WATCH_IP=%%I"
            set "PAIR_PORT=%%J"
        )
    )
    if not defined PAIR_PORT (
        set /p "PAIR_PORT=Eslestirme (Pair) Portu (orn: 40041) [zaten esliyse bos Enter]: "
    )
    if defined PAIR_PORT (
        set "PAIR_CODE="
        set /p "PAIR_CODE=6 haneli Eslestirme Kodu (orn: 444040): "
        if not defined PAIR_CODE (
            echo [HATA] Eslestirme kodu bos olamaz.
            pause
            exit /b 1
        )
        echo.
        echo [*] Eslestiriliyor: !WATCH_IP!:!PAIR_PORT! ...
        "%ADB%" pair "!WATCH_IP!:!PAIR_PORT!" "!PAIR_CODE!"
        if errorlevel 1 (
            echo [HATA] Eslestirme basarisiz oldu. IP, port ve kodu kontrol edip tekrar deneyin.
            pause
            exit /b 1
        )
        echo [OK] Eslestirme basarili! Otomatik baglanti bekleniyor...
        timeout /t 3 /nobreak >nul
    )

    :: Otomatik baglantiyi kontrol et (mDNS ile kendiliginden baglanmis olabilir)
    call :FIND_WATCH_SERIAL "!WATCH_IP!"

    :: Henuz bagli degilse mDNS servislerinden portu cekip baglanmayi dene
    if not defined SERIAL (
        echo [*] mDNS uzerinden saat portu araniyor...
        set "MDNS_ADDR="
        for /f "tokens=1,2,3" %%A in ('"%ADB%" mdns services 2^>nul') do (
            echo %%B | findstr /i "_adb-tls-connect._tcp" >nul && (
                echo %%C | findstr /b /c:"!WATCH_IP!:" >nul && set "MDNS_ADDR=%%C"
            )
        )
        if defined MDNS_ADDR (
            echo [*] Bulundu: !MDNS_ADDR! - baglaniliyor...
            "%ADB%" connect "!MDNS_ADDR!"
            timeout /t 2 /nobreak >nul
            call :FIND_WATCH_SERIAL "!WATCH_IP!"
        )
    )

    :: Hala baglanamadiysa ana ekrandaki baglanti portunu iste
    if not defined SERIAL (
        echo.
        echo [BILGI] Otomatik baglanti kurulamadi ^(agda mDNS engelli olabilir^).
        set "CONN_PORT="
        set /p "CONN_PORT=Kablosuz hata ayiklama ana ekranindaki Baglanti Portunu girin (orn: 36925): "
        if not defined CONN_PORT (
            echo [HATA] Baglanti portu girilmedi.
            pause
            exit /b 1
        )
        "%ADB%" connect "!WATCH_IP!:!CONN_PORT!"
        if errorlevel 1 (
            echo [HATA] Baglanti kurulamadi.
            pause
            exit /b 1
        )
        timeout /t 2 /nobreak >nul
        call :FIND_WATCH_SERIAL "!WATCH_IP!"
    )
) else (
    call :FIND_WATCH_SERIAL ""
)

if not defined SERIAL (
    echo [HATA] Bagli saat bulunamadi. "adb devices" ciktisi:
    "%ADB%" devices
    pause
    exit /b 1
)

echo.
echo [OK] Secilen cihaz: !SERIAL!
echo.

:: 4. APK Kurulumu
echo [*] APK kuruluyor...
"%ADB%" -s "!SERIAL!" install -r "!APK_PATH!"
if errorlevel 1 (
    echo [HATA] APK kurulumu basarisiz oldu.
    pause
    exit /b 1
)

:: 5. Gerekli izinler ve Doze beyaz listesi
echo [*] Gerekli izinler veriliyor...
"%ADB%" -s "!SERIAL!" shell dumpsys deviceidle whitelist +com.woauto
"%ADB%" -s "!SERIAL!" shell appops set com.woauto SYSTEM_ALERT_WINDOW allow
"%ADB%" -s "!SERIAL!" shell appops set com.woauto SCHEDULE_EXACT_ALARM allow

:: 6. Erisilebilirlik servisini mevcut servisleri bozmadan etkinlestir
echo [*] Erisilebilirlik servisi etkinlestiriliyor...
set "SVC=com.woauto/com.woauto.WoService"
set "CUR_A11Y="
for /f "usebackq delims=" %%A in (`"%ADB%" -s "!SERIAL!" shell settings get secure enabled_accessibility_services`) do set "CUR_A11Y=%%A"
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
"%ADB%" -s "!SERIAL!" shell settings put secure accessibility_enabled 1

:: 7. Dogrulama
timeout /t 2 /nobreak >nul
echo.
echo ==================== DOGRULAMA ====================
"%ADB%" -s "!SERIAL!" shell appops get com.woauto SCHEDULE_EXACT_ALARM
"%ADB%" -s "!SERIAL!" shell appops get com.woauto SYSTEM_ALERT_WINDOW
echo Erisilebilirlik:
"%ADB%" -s "!SERIAL!" shell settings get secure enabled_accessibility_services
"%ADB%" -s "!SERIAL!" shell am broadcast -a com.woauto.STATUS -p com.woauto >nul 2>&1
timeout /t 1 /nobreak >nul
echo Servis loglari ^(WOAuto^):
"%ADB%" -s "!SERIAL!" logcat -d -t 10 -s WOAuto:V
echo ===================================================
echo.
echo [TAMAMLANDI] Kurulum ve izinler basariyla tamamlandi!
echo Not: Otomatik Sadece Saat modu icin saatte PIN/Desen kilidi kapali olmalidir.
echo.
pause
exit /b 0

:: ------------------------------------------------------------
:: Alt yordam: Bagli saat serialini bul
:: ------------------------------------------------------------
:FIND_WATCH_SERIAL
set "TARGET_IP=%~1"
set "SERIAL="
set "DEV_COUNT=0"
set "LAST_DEV="
set "TLS_DEV="
set "IP_DEV="

for /f "skip=1 tokens=1,2" %%A in ('"%ADB%" devices 2^>nul') do (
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
    echo [BILGI] Birden fazla ADB cihazi bagli:
    "%ADB%" devices
    set /p "SERIAL=Saatin cihaz kimligini ^(sol sutun^) girin: "
)
goto :eof
