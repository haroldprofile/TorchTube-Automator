# TorchTube Automator (`v2.4.0`)

A native Android utility in **Kotlin** (Material 3 XML Views, `minSdk 26`, `targetSdk 33`, `compileSdk 34`, optimized for **Samsung Galaxy Note 9 / Android 10**) that synchronizes the rear camera flashlight (`CameraManager` torch mode) with YouTube, Spotify, or local background music playback.

Developed by **Harold Trinidad**.

## Features (`v2.4.0`)
- **Display Themes (Dark • Light • Soft Rose Pink):** 1-tap theme switcher in the Control tab.
- **In-App Self-Updater (GitHub Releases):** Auto-checks for new releases (once every 12h) and includes a **Check for Updates** button in **About**, downloading & launching the Android APK installer directly via `FileProvider`.
- **Synchronized Routine Execution (`RoutineExecutor` & `WakeAndLaunchActivity`):**
  - **Routine Action Modes:** Choose **Both**, **Media Only**, or **Flashlight** (`STOP` matches the active mode).
  - **START:** Wakes screen, turns on rear flashlight, applies optional startup media volume, and plays either local playlist / YouTube Audio-Only / YouTube / Spotify.
  - **STOP:** Turns off torch, stops background playback, dispatches `KEYCODE_MEDIA_PAUSE`, and navigates to the Home screen.
- **YouTube Audio-Only Mode & Offline Cache (`NewPipeExtractor` + `MediaPlayer`):**
  - Play single YouTube videos or playlists (up to 20 tracks) as background audio even when the phone is locked.
  - **Cache Offline:** Download YouTube audio into private storage (`filesDir/offline_audio/`) and automatically add tracks to the **Local Music Playlist** with progress & cancellation support.
- **Spotify & Local Music Playlist:**
  - Supports YouTube, YouTube Music, and Spotify (`open.spotify.com/...`, `spotify.link/...`, `spotify:...`) links.
  - Multi-track **Local Music Playlist** with **Loop**, **Shuffle**, **Prev / Next**, built-in lockscreen `MediaPlayer` (`PARTIAL_WAKE_LOCK`), or external music app playback.
- **Exact Time Scheduler (`AlarmManager`):**
  - Doze-proof `setExactAndAllowWhileIdle()` Start/Stop scheduling, Repeat Days (`Mon–Sun` or one-time), overnight Stop rollover, and `BOOT_COMPLETED` rescheduling.
- **3-Clap & Offline-First Voice Listener (`ForegroundService`):**
  - **3-Clap Mode:** 16 kHz 16-bit PCM mono `AudioRecord` transient detector (`< 120ms` spikes, `200–900ms` gaps within `2.5s`, `2s` cooldown toggle).
  - **Voice Command Mode:** Continuous `SpeechRecognizer` loop (`EXTRA_PREFER_OFFLINE = true`) supporting custom start phrase, `"stop routine"` / `"turn off"`, `"volume up"` / `"volume down"`, and `"flashlight brighter"` / `"flashlight dimmer"` (Android 13+).
- **Built-in Wi-Fi & Bluetooth Remote Control:**
  - Run one phone as a PIN-protected **Remote Host** with a scannable **QR code** (`torchtube://pair?...`) and control it from another TorchTube phone via **Same Wi-Fi** (UDP auto-discovery `:8766` + HTTP `:8765`, or **Scan QR**) or paired **Bluetooth Classic (RFCOMM)**.

## Build & Unit Tests
Set `JAVA_HOME` to a JDK 17/21 installation (e.g., Android Studio's bundled JBR) and run:

```powershell
$env:JAVA_HOME = "C:\Program Files\Android\Android Studio\jbr"
.\gradlew.bat testDebugUnitTest assembleDebug
```

- Debug APK output: `app/build/outputs/apk/debug/app-debug.apk`
- Unit tests (`36` tests across 9 suites): `app/src/test/java/com/torchtube/automator/`

## Publishing Releases (CI/CD Best Practice)
Pushing any `v*` tag triggers [`.github/workflows/release.yml`](.github/workflows/release.yml), which runs unit tests, builds the APK, and publishes a GitHub Release so installed apps automatically detect and download the update:

```powershell
git tag -a v2.3.0 -m "Release v2.3.0"
git push origin main --tags
```

### Permanent Release Signing (Recommended for In-Place Updates)
Android only allows in-place updates without uninstalling if every release APK uses the same signing key:
1. Generate a keystore once:
   ```powershell
   keytool -genkeypair -v -keystore release.keystore -alias torchtube -keyalg RSA -keysize 2048 -validity 10000
   ```
2. Base64-encode `release.keystore` (`[Convert]::ToBase64String([IO.File]::ReadAllBytes("release.keystore")) | Set-Clipboard`) and add 4 GitHub Repository Secrets under **Settings → Secrets and variables → Actions**:
   - `KEYSTORE_BASE64`
   - `KEYSTORE_PASSWORD`
   - `KEY_ALIAS` (`torchtube`)
   - `KEY_PASSWORD`

## Sideload onto Samsung Galaxy Note 9
1. Enable **USB debugging** on your Note 9 (**Settings → Developer options**).
2. Connect via USB and run:
   ```powershell
   .\install-note9.bat
   ```
   Or manually via ADB:
   ```powershell
   adb install -r app\build\outputs\apk\debug\app-debug.apk
   ```
3. Complete the in-app **Setup Required** card (Display over other apps + Unrestricted battery usage).

## Changelog
See [CHANGELOG.md](CHANGELOG.md).
