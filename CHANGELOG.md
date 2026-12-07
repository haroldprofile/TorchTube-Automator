# Changelog

All notable changes to **TorchTube Automator** are documented in this file.

## [2.7.1] - 2026-12-07
### Added
- **Multi-Size & Multi-Style Android Widgets (1×1, 2×1, 2×2):**
  - Added 3 dedicated widget sizes in the Android widget picker (`TorchTube ON/OFF (1×1)`, `2×1`, and `2×2`) plus automatic responsive layout adaptation when resized on the home screen.
  - Added **Dark Mode**, **Light Mode**, and **Glassmorphism** widget visual themes with distinct 3D sculpted power buttons and container surfaces.
  - Added a per-widget configuration screen (`WidgetConfigureActivity`) with live wallpaper-backed preview when placing a widget or long-pressing to reconfigure (`reconfigurable`).

## [2.7.0] - 2026-12-06
### Added
- **Modern 3D Power ON/OFF Home Screen (Android & iOS):** Added a dedicated **Home** opening tab featuring a centered sculpted 3D tactile circular power button with extruded bevel shadow, press depression physics, haptic feedback, animated breathing amber glow halo when active, and live mode/playlist status subtitle.
- **Android Home-Screen ON/OFF Widget (`TorchTubeWidgetProvider`):** Added a resizable 2×2 home-screen widget with a matching 3D circular ON/OFF button that toggles the full routine (respecting the selected Routine Action Mode) in one tap and automatically syncs state whenever the routine starts or stops from anywhere in the app, schedules, claps, voice, or remote.

## [2.6.0] - 2026-12-04
### Added
- **Multiple Named Playlists (Android & iOS):** Create, switch, rename, and delete named playlists via horizontal scrollable pill chips (`[Default (n)]`, `[+ New]`) and an overflow `⋯` options menu. Existing tracks migrate seamlessly into `"Default"`, and offline cache files are only deleted when no other playlist references them.
- **Drag-to-Reorder Track Sequence (Android & iOS):** Added dedicated drag handles (`≡`) with haptic feedback and smooth elevation lift (`RecyclerView` + `ItemTouchHelper` on Android; SwiftUI `.onDrag`/`.onDrop` `DropDelegate` on iOS). Reordering while playing seamlessly tracks the currently playing song in its new index.
- **Upgraded Playlist Track UI:** Redesigned track rows as rounded Material 3 / SwiftUI cards showing track order, platform source badge, subtitle, tap-to-play support, and a live `"PLAYING"` accent highlight on the active song.

## [2.5.0] - 2026-12-04
### Added
- **Inline Cache Download Progress Animation (`CacheDownloadState`):** Added a non-blocking Material 3 `CircularProgressIndicator` inline beside the cache status text during offline caching, stopping cleanly on completion, cancellation, or error.
- **Playlist Platform Source Icons:** Added distinct 24dp vector source badges for **YouTube**, **Spotify**, **TikTok**, **Dailymotion**, and **Facebook** playlist items, plus a **Local** fallback icon for local files and legacy untagged tracks (`PlaylistSerializer` 2/3-column backward compatibility).
- **TikTok, Dailymotion & Facebook Playback + Offline Caching + In-App Sign-In:**
  - Extended `UrlValidator` and `MediaPlaybackRouter` for TikTok, Dailymotion, and Facebook URLs.
  - Added `SocialMediaExtractor` for progressive stream extraction on public links with `CookieManager` session forwarding and clear typed errors (`SignInRequiredException`, `PlatformBlockedException`, `MediaUnavailableException`).
  - Added native `InAppWebActivity` (`WebView` + `CookieManager` with **Clear Session**) so users can sign in inside the app for login-gated videos and retry playback/offline download seamlessly.

### Fixed
- Rejected `facebook.com/login?v=...` and blocked non-video segments before checking query params in `UrlValidator.isFacebookUrl`.

## [2.4.4] - 2026-12-03
### Fixed
- **YouTube `"The page needs to be reloaded."` Error Across All Audio Paths:** Upgraded `NewPipeExtractor` from `v0.24.8` to `v0.27.1` (and `desugar_jdk_libs_nio` to `2.1.5`) so single videos, playlists, direct background streaming, and **Cache Offline** downloads resolve cleanly without YouTube reload failures.
- **Downloader, Stream Selection & Caller Resilience:** Hardened `OkHttpNewPipeDownloader` (Firefox ESR default User-Agent when absent, `Accept-Language`, `POST` `Content-Type` preservation, HTTP `429 -> ReCaptchaException`), restricted audio selection to `DeliveryMethod.PROGRESSIVE_HTTP` with progressive muxed fallback, added `.tmp` cleanup in `finally`, supported `file:/` and `file:///` safely, added `/watch?v=...&list=...` single-video caching fallback when playlist lookup fails, and hardened `RoutineExecutor` `MediaPlayer` queue/stream headers.

### Tests
- Expanded `YouTubeAudioExtractorTest` to 18 tests (17 offline JVM tests + 1 `-Dtorchtube.liveYoutubeTest=true` live YouTube verification test).

## [2.4.3] - 2026-12-03
### Added
- **Share App QR Code Modal (`dialog_share_app.xml`):** Added a **Share App** button in the **About** card beside **Check Updates** that generates a scannable QR code pointing to the direct latest-APK download URL (`TorchTubeAutomator-latest.apk`), plus **Copy Link** and Android **Share Link** buttons.
- **Stable Latest APK Release Asset (`.github/workflows/release.yml`):** Every GitHub Release now also attaches `TorchTubeAutomator-latest.apk` so scanned QR codes and shared download links always point to the newest version automatically.

### Changed
- **Remote Control Volume Symbols:** Simplified the 3D remote volume buttons from `Vol -` / `Vol +` to bold `−` and `+` symbols.

## [2.4.2] - 2026-12-03
### Added
- **Animated Update Modal (`dialog_updating.xml`):** Downloading an app update now presents a live animated modal featuring a rotating gradient orbit halo, radiating telemetry pulse rings, floating TorchTube badge, live percentage progress bar, and a celebratory spring bounce before launching the Android installer.
- **3D Tactile Remote Control Buttons:** Upgraded the Remote Control Pad buttons (`START`, `STOP`, `Prev`, `Next`, `Torch ON`, `Torch OFF`, `Vol -`, `Vol +`) with layered 3D extruded bevels (`bg_remote_3d_primary`, `bg_remote_3d_danger`, `bg_remote_3d_surface`), spring-overshoot press depression, and crisp virtual-key haptic feedback.

## [2.4.1] - 2026-12-03
### Changed
- **Minimalist Dark-Mode App Icon:** Replaced launcher icon (`ic_launcher_foreground`) and in-app brand emblem (`ic_brand_logo`) with the new amber play-flame + electric-cyan wireless wave emblem on a seamless dark-navy (`#141B29`) adaptive icon background (`ic_launcher_bg`).

## [2.4.0] - 2026-12-03
### Fixed
- **Cleartext LAN HTTP Fix:** Enabled `android:usesCleartextTraffic="true"` in `AndroidManifest.xml` so Same Wi-Fi remote requests to local IP addresses (e.g., `http://172.107.15.184:8765`) work without `ERR:CLEARTEXT HTTP traffic not permitted`.

### Added
- **Display Themes (`Dark` / `Light` / `Pink`):** Added a compact Theme Bar in the **Control** tab switching seamlessly between Dark Slate, Light Porcelain, and **Soft Rose Pink** Material 3 themes (`AppThemeMode` persisted across restarts).
- **Bluetooth Auto-Enable & Scan-to-Pair:** Added automatic Bluetooth enable prompts (`ACTION_REQUEST_ENABLE`), **Make BT Discoverable** on the Host card, and live **Scan & Pair BT** (`startDiscovery()` + `createBond()` tap-to-pair) with Android 10 `ACCESS_FINE_LOCATION` support.
- **Enhanced Smart Remote Pad:** Added Live Host Status banner (`STATUS` command + **Refresh**), **Prev / Next Track** (`PREV_TRACK` / `NEXT_TRACK`), direct **Remote Volume Slider** (`SET_VOL` 0–100%), and full **Start + Stop Schedule Sync**.
- **Unit Tests:** Expanded `RemoteProtocolTest` for `STATUS` reply parsing, `SET_VOL`, and `NEXT_TRACK`.

## [2.3.0] - 2026-12-03
### Added
- **In-App Self-Updater (`AppUpdater` + `FileProvider`):** Automatically checks GitHub Releases on launch (throttled to once every 12 hours) plus a manual **Check for Updates** button in the **About** card. Prompts with release notes, downloads the APK with live progress, and launches Android's native installer directly.
- **GitHub Actions Release Pipeline (`.github/workflows/release.yml`):** Pushing any `v*` tag automatically runs unit tests, builds the APK (with optional permanent release keystore signing via GitHub Secrets), and publishes a GitHub Release with the APK attached.
- **Unit Tests:** Added `AppUpdaterTest` covering semver comparisons and GitHub Release JSON parsing.

## [2.2.0] - 2026-12-03
### Added
- **YouTube Audio-Only Mode (Meld-style):** Added a toggle (`Play YouTube as background audio`) powered by `NewPipeExtractor` + built-in `MediaPlayer` (`PARTIAL_WAKE_LOCK`) to play YouTube video and playlist audio streams directly in the background even while the phone is locked.
- **Offline YouTube Caching (Unified with Local Playlist):** Added **Cache Offline** + live progress/cancel controls for single YouTube videos and playlists (up to 20 tracks per playlist). Downloaded audio is saved privately in `filesDir/offline_audio/` and automatically added to the **Local Music Playlist** for Loop, Shuffle, Prev/Next, and offline locked playback; deleting tracks cleans up cached files automatically.
- **Unit Tests:** Added `YouTubeAudioExtractorTest` covering stream format selection, filename sanitization, playlist deduplication/capping, and playlist URL detection.

## [2.1.0] - 2026-12-03
### Added
- **Spotify Link & Playlist Support:** Accepts `open.spotify.com/...` (tracks, playlists, albums, artists, episodes), `spotify.link/...`, and `spotify:...` URIs alongside YouTube links, launching `com.spotify.music` directly with browser fallback.
- **QR Code Pairing for Remote Control:** Enabling **Remote Host** now generates a scannable pairing QR code (`torchtube://pair?ip=...&port=...&pin=...`) with your local IP and PIN, and the **Remote** tab includes a **Scan QR** camera button (`zxing-android-embedded`) to pair and ping in one step.
- **Unit Tests:** Expanded `UrlValidatorTest` for Spotify links/URIs and `RemoteProtocolTest` for QR pairing payload encoding/decoding.

## [2.0.0] - 2026-12-03
### Added
- **Modernized 3-Tab Material 3 UI:** Redesigned dark slate (`#0B101B`) + torch amber (`#FF9F1C`) + gear cyan (`#38BDF8`) interface with a top hero bar, live status pill, and 3-tab bottom navigation (`Control`, `Media & Sched`, `Remote`).
- **Custom App Logo:** Cropped and centered the uploaded TorchTube Automator emblem into the adaptive launcher icon (`mipmap-xxxhdpi/ic_launcher_foreground.png`), in-app hero header, and About card (`drawable-nodpi/ic_brand_logo.png`).
- **Local Music Playlist:** Pick multiple audio files at once (`OpenMultipleDocuments`), remove individual tracks or clear the playlist, toggle **Loop** and **Shuffle**, and step with **Prev / Next** controls while playing sequentially in the background (even when locked).
- **Built-in Wi-Fi & Bluetooth Remote Control:** Run one phone as a **Remote Host** (with 4-digit PIN) and control it from another TorchTube phone over **Same Wi-Fi** (UDP auto-discovery + HTTP) or **paired Bluetooth Classic (RFCOMM)** — trigger START/STOP, Torch ON/OFF, Volume +/-, switch Routine Mode, and sync remote Start schedules.
- **Unit Tests:** Added `PlaylistNavigatorTest` and `RemoteProtocolTest`.

## [1.2.1] - 2026-12-02
### Added
- **About Card:** Added an About section at the bottom of the main screen displaying the app version and developer credit (`Developed by Harold Trinidad`).

## [1.2.0] - 2026-12-02
### Added
- **Routine Action Mode (`Both` / `Media Only` / `Flashlight`):** Choose whether START/STOP triggers control both flashlight and media, media/YouTube only, or flashlight only. STOP routines cleanly match the selected mode.
- **Custom Media Volume Control:** Live 0–100% Media Volume slider for immediate adjustment plus an optional **"Apply this volume on START routine"** toggle.
- **Custom Manual Flashlight Control:** Independent manual Flashlight ON/OFF switch plus a Torch Brightness slider (enabled on Android 13+ hardware; clearly labeled ON/OFF-only on Android 10 Galaxy Note 9).
- **Unit Tests:** Added `RoutineControlsTest` covering volume percentage mapping and `RoutineActionMode` target flags.

## [1.1.0] - 2026-12-02
### Fixed
- **YouTube background link redirection:** Added `FLAG_ACTIVITY_CLEAR_TOP | FLAG_ACTIVITY_CLEAR_TASK` when launching `com.google.android.youtube` so triggering a routine while YouTube is already open in the background forces it to navigate to and play the configured URL instead of resuming the previous screen.

### Added
- **Local Music Fallback & Lockscreen Playback:** Pick any local audio file (MP3/M4A/WAV) and choose between the **Built-in Background Player** (uses `MediaPlayer` + `PARTIAL_WAKE_LOCK` to play even while the phone screen is off and locked) or any installed music app.
- **Smart Auto-Fallback:** Automatically plays the configured local music file when the device is offline, YouTube is unavailable, the phone is securely locked, or when **"Always use local music"** is enabled.
- **Voice Volume Commands:** Added `"volume up"` / `"louder"` / `"increase volume"` and `"volume down"` / `"quieter"` / `"lower volume"` voice commands (steps media volume by 20% with system UI indicator).
- **Voice Flashlight Brightness Commands:** Added `"flashlight brighter"` / `"increase brightness"` and `"flashlight dimmer"` / `"torch dimmer"` voice commands (uses Camera2 `turnOnTorchWithStrengthLevel` on Android 13+; displays a clear hardware/OS notice on Android 10–12 devices like Galaxy Note 9 where Camera2 only supports ON/OFF).
- **App Version Badge & Changelog:** Displayed `v1.1.0` in the main header and added versioned APK artifacts (`dist/TorchTubeAutomator-v1.1.0.apk`).

## [1.0.0] - 2026-12-02
### Added
- Initial release of **TorchTube Automator** (`minSdk 26`, `targetSdk 33`, `compileSdk 34`).
- Rear camera flashlight (`CameraManager.setTorchMode`) synchronized with YouTube URL launcher (`WakeAndLaunchActivity`).
- Exact `AlarmManager.setExactAndAllowWhileIdle()` Start/Stop scheduler with repeat days, overnight stop rollover, and `BOOT_COMPLETED` rescheduling.
- Persistent microphone `ForegroundService` with **3-Clap Mode** (16 kHz PCM transient detector, toggle with 2s cooldown) and offline-first **Voice Command Mode** (`SpeechRecognizer`).
- Guided Samsung Android 10 onboarding card for Overlay and Battery Optimization exemptions, plus 1-click Windows ADB installer (`install-note9.bat`).
