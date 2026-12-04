@echo off
setlocal
title TorchTube Automator v2.5.0 - Galaxy Note 9 Installer

echo ========================================================
echo   TorchTube Automator v2.5.0 - Galaxy Note 9 Installer
echo ========================================================
echo.

:: Locate adb.exe
set "ADB_EXE="
where adb >nul 2>&1
if %errorlevel%==0 (
    for /f "delims=" %%I in ('where adb') do (
        set "ADB_EXE=%%I"
        goto :found_adb
    )
)
if exist "%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe" (
    set "ADB_EXE=%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe"
    goto :found_adb
)

echo [ERROR] adb.exe not found in PATH or "%LOCALAPPDATA%\Android\Sdk\platform-tools\".
echo Please install Android Platform Tools or check your Android SDK path.
pause
exit /b 1

:found_adb
echo [OK] Using ADB: "%ADB_EXE%"

:: Locate APK (prefer versioned v2.5.0 APK)
set "SCRIPT_DIR=%~dp0"
set "APK_PATH=%SCRIPT_DIR%dist\TorchTubeAutomator-v2.5.0.apk"
if not exist "%APK_PATH%" (
    set "APK_PATH=%SCRIPT_DIR%dist\TorchTubeAutomator.apk"
)
if not exist "%APK_PATH%" (
    set "APK_PATH=%SCRIPT_DIR%app\build\outputs\apk\debug\app-debug.apk"
)
if not exist "%APK_PATH%" (
    echo [ERROR] APK not found in dist\ or app\build\outputs\apk\debug\.
    pause
    exit /b 1
)
echo [OK] APK: "%APK_PATH%"
echo.

:: Check connected & authorized device
set "DEVICE_FOUND="
for /f "usebackq skip=1 tokens=1,2" %%A in (`"%ADB_EXE%" devices`) do (
    if "%%B"=="device" set "DEVICE_FOUND=%%A"
    if "%%B"=="unauthorized" (
        echo [ERROR] Device %%A is unauthorized. Unlock your Note 9 and accept the USB Debugging prompt.
        pause
        exit /b 1
    )
)
if not defined DEVICE_FOUND (
    echo [ERROR] No authorized Android device detected.
    echo 1. Enable USB debugging in Settings -^> Developer options on your Note 9.
    echo 2. Connect via USB cable and accept the RSA debugging prompt.
    pause
    exit /b 1
)
echo [OK] Connected device: %DEVICE_FOUND%
echo.

:: Install APK
echo Installing TorchTube Automator v2.4.0...
"%ADB_EXE%" -s %DEVICE_FOUND% install -r "%APK_PATH%"
if errorlevel 1 (
    echo [ERROR] APK installation failed.
    pause
    exit /b 1
)
echo.

:: Pre-grant runtime permissions and Samsung Android 10 background exemptions
echo Granting permissions and background exemptions...
"%ADB_EXE%" -s %DEVICE_FOUND% shell pm grant com.torchtube.automator android.permission.CAMERA 2>nul
"%ADB_EXE%" -s %DEVICE_FOUND% shell pm grant com.torchtube.automator android.permission.RECORD_AUDIO 2>nul
"%ADB_EXE%" -s %DEVICE_FOUND% shell appops set com.torchtube.automator SYSTEM_ALERT_WINDOW allow 2>nul
"%ADB_EXE%" -s %DEVICE_FOUND% shell dumpsys deviceidle whitelist +com.torchtube.automator >nul 2>&1

echo Launching TorchTube Automator v2.4.0...
"%ADB_EXE%" -s %DEVICE_FOUND% shell am start -n com.torchtube.automator/.MainActivity >nul 2>&1

echo.
echo [DONE] TorchTube Automator v2.4.0 installed and launched on %DEVICE_FOUND%!
pause
exit /b 0
