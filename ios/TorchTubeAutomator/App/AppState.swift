import AVFoundation
import Combine
import Foundation
import Speech
import SwiftUI
import UserNotifications

#if canImport(UIKit)
import UIKit
#endif

public enum MainTab: String, CaseIterable, Identifiable {
    case home
    case control
    case media
    case remote

    public var id: String { rawValue }
}

public enum PermissionStatus: Equatable {
    case granted
    case notDetermined
    case denied

    public var isGranted: Bool { self == .granted }
}

public enum OnboardingPermissionKind: String, CaseIterable, Identifiable {
    case camera
    case microphone
    case speech
    case notifications

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .camera: return "Camera (Flashlight & QR)"
        case .microphone: return "Microphone (3-Clap & Voice)"
        case .speech: return "Speech Recognition"
        case .notifications: return "Notifications (Schedule Alerts)"
        }
    }

    public var description: String {
        switch self {
        case .camera:
            return "Controls hardware torch brightness and scans pairing QR codes"
        case .microphone:
            return "Listens for 3-clap transients and offline voice triggers"
        case .speech:
            return "Recognizes spoken start, stop, volume, and brightness commands"
        case .notifications:
            return "Delivers scheduled START / STOP reminders when the app is closed"
        }
    }
}

public struct InAppWebSessionRequest: Identifiable, Equatable {
    public enum Mode: Equatable {
        case signIn
        case playback
    }

    public let id = UUID()
    public let platform: MediaPlatform
    public let url: URL
    public let mode: Mode
    public let retryCacheOnDone: Bool
}

@MainActor
public final class AppState: NSObject, ObservableObject {
    public static let appVersion = "2.7.0"

    public static var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    // Core dependencies
    public let routineExecutor: RoutineExecutor
    public let prefs: Prefs
    public let remoteServer: RemoteServer
    public let remoteClient: RemoteClient
    public let alarmScheduler: AlarmScheduler

    // Navigation & Theme
    @Published public var selectedTab: MainTab = .home
    @Published public var themeMode: AppThemeMode

    // Routine / Playback mirror state (forwarded from RoutineExecutor)
    @Published public var isRoutineRunning: Bool = false
    @Published public var isTorchOn: Bool = false
    @Published public var torchBrightness: Int = 5
    @Published public var currentTrackTitle: String = ""

    // Onboarding permissions
    @Published public var cameraPermission: PermissionStatus = .notDetermined
    @Published public var microphonePermission: PermissionStatus = .notDetermined
    @Published public var speechPermission: PermissionStatus = .notDetermined
    @Published public var notificationPermission: PermissionStatus = .notDetermined

    // Listener
    @Published public var isListenerEnabled: Bool = false
    @Published public var listenerStatusText: String = "Background Listener Service"

    // Offline caching
    @Published public var cacheUiState: CacheDownloadUiState = CacheDownloadReducer.initial()

    // Modals / Sheets / Alerts
    @Published public var inAppWebRequest: InAppWebSessionRequest?
    @Published public var showQrScanner: Bool = false
    @Published public var showShareAppDialog: Bool = false
    @Published public var toastMessage: String?

    // Updater
    @Published public var updateStatusText: String = ""
    @Published public var isCheckingUpdates: Bool = false
    @Published public var availableRelease: ReleaseInfo?
    @Published public var showUpdatePrompt: Bool = false
    @Published public var showUpdatingDialog: Bool = false
    @Published public var updateDownloadPercent: Int = -1
    @Published public var updateDialogTitle: String = "Updating TorchTube..."
    @Published public var updateDialogStatus: String = "Connecting..."
    @Published public var downloadedIpaShareUrl: URL?

    // Remote Host & Controller
    @Published public var isRemoteHostRunning: Bool = false
    @Published public var hostWifiIp: String = "Unavailable"
    @Published public var hostBleAdvertising: Bool = false
    @Published public var remoteTargetPort: Int = RemoteProtocol.wifiHttpPort
    @Published public var discoveredWifiHosts: [RemoteDevice] = []
    @Published public var isDiscoveringWifi: Bool = false
    @Published public var discoveredBleDevices: [DiscoveredBleDevice] = []
    @Published public var isScanningBle: Bool = false
    @Published public var remoteStatusText: String = "Select Wi-Fi or Bluetooth and tap Test Connection."
    @Published public var remoteLiveStatusText: String = "Host Status: Tap Refresh to sync"
    @Published public var remoteVolumePercent: Int = 70
    @Published public var selectedRemoteBleId: UUID?

    private final class AtomicCancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return value
        }

        func set(_ newValue: Bool) {
            lock.lock()
            value = newValue
            lock.unlock()
        }
    }

    private var clapDetector: ClapDetector?
    private var voiceListener: VoiceListener?
    private var cacheTask: Task<Void, Never>?
    private var activeCacheCancelFlag: AtomicCancelFlag?
    private var ipaDownloadTask: Task<Void, Never>?
    private var pendingSignInRetryUrl: String = ""
    private var toastDismissTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []

    public override init() {
        let executor = RoutineExecutor.shared
        self.routineExecutor = executor
        self.prefs = executor.prefs
        self.alarmScheduler = AlarmScheduler.shared
        self.remoteClient = RemoteClient.shared
        self.themeMode = executor.prefs.themeMode
        self.remoteServer = RemoteServer(prefs: executor.prefs, dispatchDelegateOnMain: true)

        super.init()

        self.remoteServer.delegate = self

        // Cold Launch State Sync: iOS terminates sockets & audio taps on app kill,
        // so reset persisted active flags cleanly instead of lying in the UI.
        if !Self.isRunningUnitTests {
            if prefs.listenerEnabled {
                prefs.listenerEnabled = false
            }
            if prefs.remoteHostEnabled {
                prefs.remoteHostEnabled = false
            }
        }

        bindObservables()
        wireExecutorCallbacks()

        if !Self.isRunningUnitTests {
            UNUserNotificationCenter.current().delegate = self
            alarmScheduler.registerNotificationCategories()
            alarmScheduler.startInAppTimer(
                prefs: prefs,
                onTriggerStart: { [weak self] in
                    self?.startRoutine()
                },
                onTriggerStop: { [weak self] in
                    self?.stopRoutine()
                }
            )
            refreshPermissions()
            hostWifiIp = RemoteServer.getLocalWifiIp()
            autoCheckForUpdatesIfNeeded()
        }
    }

    // MARK: - Bindings & Lifecycle

    private func bindObservables() {
        prefs.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.objectWillChange.send()
                if self.themeMode != self.prefs.themeMode {
                    self.themeMode = self.prefs.themeMode
                }
            }
            .store(in: &cancellables)

        routineExecutor.$isRunning
            .receive(on: RunLoop.main)
            .sink { [weak self] val in self?.isRoutineRunning = val }
            .store(in: &cancellables)

        routineExecutor.$isTorchOn
            .receive(on: RunLoop.main)
            .sink { [weak self] val in self?.isTorchOn = val }
            .store(in: &cancellables)

        routineExecutor.$torchBrightness
            .receive(on: RunLoop.main)
            .sink { [weak self] val in self?.torchBrightness = val }
            .store(in: &cancellables)

        routineExecutor.$currentTrackTitle
            .receive(on: RunLoop.main)
            .sink { [weak self] val in self?.currentTrackTitle = val }
            .store(in: &cancellables)

        remoteServer.$isRunning
            .receive(on: RunLoop.main)
            .sink { [weak self] val in self?.isRemoteHostRunning = val }
            .store(in: &cancellables)

        remoteServer.$localWifiIp
            .receive(on: RunLoop.main)
            .sink { [weak self] val in self?.hostWifiIp = val }
            .store(in: &cancellables)

        remoteServer.$bleAdvertising
            .receive(on: RunLoop.main)
            .sink { [weak self] val in self?.hostBleAdvertising = val }
            .store(in: &cancellables)

        remoteClient.$discoveredBleDevices
            .receive(on: RunLoop.main)
            .sink { [weak self] devices in
                guard let self else { return }
                self.discoveredBleDevices = devices
                if self.selectedRemoteBleId == nil, let first = devices.first {
                    self.selectedRemoteBleId = first.id
                    self.prefs.remoteBtAddress = first.id.uuidString
                }
            }
            .store(in: &cancellables)

        remoteClient.$isScanningBle
            .receive(on: RunLoop.main)
            .sink { [weak self] val in self?.isScanningBle = val }
            .store(in: &cancellables)

        remoteClient.$bleStatusMessage
            .receive(on: RunLoop.main)
            .sink { [weak self] msg in
                if let msg, !msg.isEmpty {
                    self?.remoteStatusText = msg
                }
            }
            .store(in: &cancellables)
    }

    private func wireExecutorCallbacks() {
        routineExecutor.onOpenInAppWeb = { [weak self] platform, url in
            self?.inAppWebRequest = InAppWebSessionRequest(
                platform: platform,
                url: url,
                mode: .playback,
                retryCacheOnDone: false
            )
        }
        routineExecutor.onToastMessage = { [weak self] msg in
            self?.showToast(msg)
        }
    }

    public var themePalette: ThemePalette {
        themeMode.palette
    }

    public func setThemeMode(_ mode: AppThemeMode) {
        prefs.themeMode = mode
        themeMode = mode
    }

    public func onSceneDidBecomeActive() {
        guard !Self.isRunningUnitTests else { return }
        routineExecutor.reapplyTorchOnForegroundIfNeeded()
        remoteServer.refreshLocalIp()
        refreshPermissions()
    }

    public func showToast(_ message: String) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        toastMessage = trimmed
        toastDismissTask?.cancel()
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    // MARK: - Deep Link Handling

    public func handleIncomingURL(_ url: URL) {
        let raw = url.absoluteString
        guard let payload = RemoteProtocol.parsePairingQr(raw) else {
            return
        }
        applyQrPairing(payload)
    }

    public func applyQrPairing(_ payload: QrPairingPayload) {
        selectedTab = .remote
        prefs.remoteUseBluetooth = false
        prefs.remoteTargetIp = payload.ip
        prefs.remoteTargetPin = payload.pin
        remoteTargetPort = payload.port
        remoteStatusText = "Paired via QR (\(payload.ip):\(payload.port)). Testing connection..."
        sendRemoteCommand(RemoteProtocol.cmdPing)
    }

    // MARK: - Onboarding Permissions

    public var needsOnboarding: Bool {
        !(cameraPermission.isGranted
            && microphonePermission.isGranted
            && speechPermission.isGranted
            && notificationPermission.isGranted)
    }

    public var hasAnyDeniedPermission: Bool {
        cameraPermission == .denied
            || microphonePermission == .denied
            || speechPermission == .denied
            || notificationPermission == .denied
    }

    public func permissionStatus(for kind: OnboardingPermissionKind) -> PermissionStatus {
        switch kind {
        case .camera: return cameraPermission
        case .microphone: return microphonePermission
        case .speech: return speechPermission
        case .notifications: return notificationPermission
        }
    }

    public func refreshPermissions() {
        guard !Self.isRunningUnitTests else { return }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            cameraPermission = .granted
        case .notDetermined:
            cameraPermission = .notDetermined
        case .denied, .restricted:
            cameraPermission = .denied
        @unknown default:
            cameraPermission = .denied
        }

        switch AVAudioSession.sharedInstance().recordPermission {
        case .granted:
            microphonePermission = .granted
        case .undetermined:
            microphonePermission = .notDetermined
        case .denied:
            microphonePermission = .denied
        @unknown default:
            microphonePermission = .denied
        }

        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            speechPermission = .granted
        case .notDetermined:
            speechPermission = .notDetermined
        case .denied, .restricted:
            speechPermission = .denied
        @unknown default:
            speechPermission = .denied
        }

        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let status: PermissionStatus
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                status = .granted
            case .notDetermined:
                status = .notDetermined
            case .denied:
                status = .denied
            @unknown default:
                status = .denied
            }
            Task { @MainActor [weak self] in
                self?.notificationPermission = status
            }
        }
    }

    public func requestPermission(_ kind: OnboardingPermissionKind) {
        switch kind {
        case .camera:
            let current = AVCaptureDevice.authorizationStatus(for: .video)
            if current == .denied || current == .restricted {
                openAppSettings()
                return
            }
            AVCaptureDevice.requestAccess(for: .video) { [weak self] _ in
                Task { @MainActor [weak self] in self?.refreshPermissions() }
            }

        case .microphone:
            let current = AVAudioSession.sharedInstance().recordPermission
            if current == .denied {
                openAppSettings()
                return
            }
            AVAudioSession.sharedInstance().requestRecordPermission { [weak self] _ in
                Task { @MainActor [weak self] in self?.refreshPermissions() }
            }

        case .speech:
            let current = SFSpeechRecognizer.authorizationStatus()
            if current == .denied || current == .restricted {
                openAppSettings()
                return
            }
            SFSpeechRecognizer.requestAuthorization { [weak self] _ in
                Task { @MainActor [weak self] in self?.refreshPermissions() }
            }

        case .notifications:
            if notificationPermission == .denied {
                openAppSettings()
                return
            }
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.refreshPermissions() }
            }
        }
    }

    public func openAppSettings() {
        #if canImport(UIKit)
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
        #endif
    }

    // MARK: - Routine & Hardware Controls

    public var heroStatusText: String {
        var badges: [String] = [isTorchOn ? "Torch ON" : "Torch OFF"]
        if isListenerEnabled {
            badges.append(prefs.listenerMode == .clap ? "3-Clap Active" : "Voice Active")
        }
        if isRemoteHostRunning {
            badges.append("Remote Host")
        }
        return badges.joined(separator: " • ")
    }

    public var nowPlayingSummary: String {
        if !currentTrackTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Playing: \(currentTrackTitle)"
        }
        let count = prefs.localPlaylist.count
        if count > 0 {
            return "Playlist ready (\(count) track\(count == 1 ? "" : "s"))"
        }
        return "Playlist ready"
    }

    public func startRoutine() {
        routineExecutor.startRoutine()
        if let err = routineExecutor.lastError {
            showToast(err)
        }
    }

    public func stopRoutine() {
        routineExecutor.stopRoutine()
    }

    public func toggleRoutine() {
        routineExecutor.toggleRoutine()
    }

    public func setTorch(_ enabled: Bool) {
        let ok = routineExecutor.setTorch(on: enabled)
        if !ok && enabled {
            showToast(routineExecutor.lastError ?? "Flashlight unavailable on this device.")
        }
    }

    public func setTorchBrightness(_ level: Int) {
        _ = routineExecutor.setBrightness(level)
    }

    public func setVolumePercent(_ percent: Int) {
        routineExecutor.applyVolumePercent(percent)
    }

    public func nextTrack() {
        if !routineExecutor.nextTrack() {
            showToast("No playable tracks in playlist.")
        }
    }

    public func previousTrack() {
        if !routineExecutor.previousTrack() {
            showToast("No playable tracks in playlist.")
        }
    }

    public func testMediaLink() {
        let trimmed = prefs.youtubeUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UrlValidator.isValidMediaUrl(trimmed) else {
            showToast("Enter a valid YouTube, Spotify, TikTok, Dailymotion, or Facebook URL.")
            return
        }
        prefs.youtubeUrl = trimmed
        if !routineExecutor.launchMediaUrl(trimmed) {
            showToast("Unable to open media link.")
        }
    }

    public func playMediaInApp() {
        let trimmed = prefs.youtubeUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let platform = UrlValidator.detectPlatform(trimmed) else {
            showToast("Enter a valid YouTube, Spotify, TikTok, Dailymotion, or Facebook URL.")
            return
        }
        prefs.youtubeUrl = trimmed
        if platform == .spotify {
            showToast("Spotify playback opens via the Spotify app.")
            _ = routineExecutor.launchMediaUrl(trimmed)
        } else {
            let normalized = UrlValidator.normalizeShareUrl(trimmed)
            if let url = MediaPlaybackRouter.webFallbackUrl(for: platform, normalizedUrl: normalized) {
                inAppWebRequest = InAppWebSessionRequest(
                    platform: platform,
                    url: url,
                    mode: .playback,
                    retryCacheOnDone: false
                )
            }
        }
    }

    public func openSignInSheet(for platform: MediaPlatform, retryCache: Bool = false) {
        guard let url = URL(string: MediaPlaybackRouter.signInUrlFor(platform: platform)) else { return }
        if retryCache {
            pendingSignInRetryUrl = prefs.youtubeUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            pendingSignInRetryUrl = ""
        }
        inAppWebRequest = InAppWebSessionRequest(
            platform: platform,
            url: url,
            mode: .signIn,
            retryCacheOnDone: retryCache
        )
    }

    public func handleInAppWebDone(request: InAppWebSessionRequest) {
        inAppWebRequest = nil
        if request.retryCacheOnDone {
            let retryUrl = pendingSignInRetryUrl.isEmpty ? prefs.youtubeUrl : pendingSignInRetryUrl
            pendingSignInRetryUrl = ""
            if MediaPlaybackRouter.supportsOfflineCache(platform: request.platform) &&
                UrlValidator.isValidMediaUrl(retryUrl) {
                prefs.youtubeUrl = retryUrl
                startOfflineCache()
                return
            }
        }
        pendingSignInRetryUrl = ""
        showToast("In-app session updated.")
    }

    // MARK: - Acoustic & Voice Listener

    public func setListenerEnabled(_ enabled: Bool) {
        if enabled {
            if prefs.listenerMode == .clap {
                ensureMicPermissionThen { [weak self] in
                    self?.startActiveListener()
                }
            } else {
                ensureMicAndSpeechPermissionsThen { [weak self] in
                    self?.startActiveListener()
                }
            }
        } else {
            stopActiveListener()
        }
    }

    public func setListenerMode(_ mode: ListenerMode) {
        prefs.listenerMode = mode
        if isListenerEnabled {
            stopActiveListener()
            setListenerEnabled(true)
        } else {
            updateListenerStatusText()
        }
    }

    private func startActiveListener() {
        stopActiveListener(updatePrefs: false)
        prefs.listenerEnabled = true
        isListenerEnabled = true
        routineExecutor.isAudioListenerActive = true

        if prefs.listenerMode == .clap {
            let detector = ClapDetector(
                sensitivityProvider: { [weak self] in
                    self?.prefs.clapSensitivity ?? 60
                },
                onTripleClap: { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.toggleRoutine()
                    }
                }
            )
            clapDetector = detector
            detector.start()
        } else {
            let listener = VoiceListener(
                phraseProvider: { [weak self] in
                    self?.prefs.voicePhrase ?? Prefs.defaultVoicePhrase
                },
                onCommand: { [weak self] command in
                    Task { @MainActor [weak self] in
                        self?.handleVoiceCommand(command)
                    }
                }
            )
            voiceListener = listener
            listener.start()
        }
        updateListenerStatusText()
    }

    private func stopActiveListener(updatePrefs: Bool = true) {
        clapDetector?.stop()
        clapDetector = nil
        voiceListener?.stop()
        voiceListener = nil
        if updatePrefs {
            prefs.listenerEnabled = false
        }
        isListenerEnabled = false
        routineExecutor.isAudioListenerActive = false
        updateListenerStatusText()
    }

    private func updateListenerStatusText() {
        if isListenerEnabled {
            if prefs.listenerMode == .clap {
                listenerStatusText = "Active: Listening for 3 claps"
            } else {
                listenerStatusText = "Active: Listening for \"\(prefs.voicePhrase)\""
            }
        } else {
            listenerStatusText = "Background Listener Service"
        }
    }

    private func handleVoiceCommand(_ command: VoiceCommand) {
        switch command {
        case .start:
            startRoutine()
        case .stop:
            stopRoutine()
        case .volumeUp:
            let next = routineExecutor.adjustVolume(raise: true)
            showToast("Volume: \(next)%")
        case .volumeDown:
            let next = routineExecutor.adjustVolume(raise: false)
            showToast("Volume: \(next)%")
        case .torchBrighter:
            _ = routineExecutor.adjustTorchBrightness(brighter: true)
        case .torchDimmer:
            _ = routineExecutor.adjustTorchBrightness(brighter: false)
        }
    }

    private func ensureMicPermissionThen(_ action: @escaping () -> Void) {
        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .granted:
            action()
        case .undetermined:
            session.requestRecordPermission { [weak self] granted in
                Task { @MainActor [weak self] in
                    self?.refreshPermissions()
                    if granted {
                        action()
                    } else {
                        self?.prefs.listenerEnabled = false
                        self?.isListenerEnabled = false
                        self?.showToast("Microphone permission is required for Acoustic Listener.")
                    }
                }
            }
        case .denied:
            prefs.listenerEnabled = false
            isListenerEnabled = false
            showToast("Enable Microphone permission in Settings.")
        @unknown default:
            break
        }
    }

    private func ensureMicAndSpeechPermissionsThen(_ action: @escaping () -> Void) {
        ensureMicPermissionThen { [weak self] in
            guard let self else { return }
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized:
                action()
            case .notDetermined:
                SFSpeechRecognizer.requestAuthorization { [weak self] status in
                    Task { @MainActor [weak self] in
                        self?.refreshPermissions()
                        if status == .authorized {
                            action()
                        } else {
                            self?.prefs.listenerEnabled = false
                            self?.isListenerEnabled = false
                            self?.showToast("Speech Recognition permission is required for Voice Mode.")
                        }
                    }
                }
            case .denied, .restricted:
                self.prefs.listenerEnabled = false
                self.isListenerEnabled = false
                self.showToast("Enable Speech Recognition in Settings.")
            @unknown default:
                break
            }
        }
    }

    // MARK: - Offline Caching

    public func startOfflineCache() {
        let rawUrl = prefs.youtubeUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let platform = UrlValidator.detectPlatform(rawUrl) else {
            showToast("Enter a valid YouTube, TikTok, Dailymotion, or Facebook link.")
            return
        }
        guard MediaPlaybackRouter.supportsOfflineCache(platform: platform) else {
            showToast("Spotify links cannot be cached offline (DRM). Use Test Link to open Spotify.")
            return
        }

        prefs.youtubeUrl = rawUrl
        activeCacheCancelFlag?.set(true)
        cacheTask?.cancel()
        let cancelFlag = AtomicCancelFlag()
        activeCacheCancelFlag = cancelFlag
        cacheUiState = CacheDownloadReducer.onStart(platform: platform)

        cacheTask = Task { [weak self] in
            guard let self else { return }
            var addedCount = 0
            var existingCount = 0
            var failedCount = 0
            var firstError: Error?

            do {
                if platform == .youtube {
                    let urls: [String]
                    if YouTubeAudioExtractor.isYouTubePlaylistUrl(rawUrl) {
                        do {
                            let items = try await YouTubeAudioExtractor.extractPlaylistItems(for: rawUrl)
                            if items.isEmpty {
                                urls = YouTubeAudioExtractor.hasWatchVideoId(rawUrl) ? [rawUrl] : []
                            } else {
                                urls = items.map { $0.url }
                            }
                        } catch {
                            if YouTubeAudioExtractor.hasWatchVideoId(rawUrl) {
                                urls = [rawUrl]
                            } else {
                                throw error
                            }
                        }
                    } else {
                        urls = [rawUrl]
                    }

                    guard !urls.isEmpty else {
                        throw YouTubeExtractorError.videoUnavailable("No tracks found in link")
                    }

                    for (idx, videoUrl) in urls.enumerated() {
                        if cancelFlag.isCancelled || Task.isCancelled { break }
                        do {
                            self.cacheUiState = CacheDownloadReducer.onResolvingItem(
                                currentIndex: idx,
                                totalCount: urls.count,
                                platform: .youtube
                            )
                            let extracted = try await YouTubeAudioExtractor.extractAudio(
                                for: videoUrl,
                                allowHLS: false
                            )
                            if cancelFlag.isCancelled || Task.isCancelled { break }

                            self.cacheUiState = CacheDownloadReducer.onDownloading(
                                title: extracted.title,
                                currentIndex: idx,
                                totalCount: urls.count
                            )
                            let track = try await YouTubeAudioExtractor.cacheTrackOffline(
                                extracted: extracted,
                                isCancelled: { cancelFlag.isCancelled }
                            )
                            if self.appendTrackIfNew(track) {
                                addedCount += 1
                            } else {
                                existingCount += 1
                            }
                        } catch is CancellationError {
                            break
                        } catch YouTubeExtractorError.cancelled {
                            break
                        } catch {
                            if cancelFlag.isCancelled || Task.isCancelled { break }
                            failedCount += 1
                            if firstError == nil { firstError = error }
                        }
                    }

                    if !cancelFlag.isCancelled && !Task.isCancelled &&
                        addedCount == 0 && existingCount == 0 && failedCount > 0 {
                        throw (firstError ?? YouTubeExtractorError.videoUnavailable("No tracks cached"))
                    }
                } else {
                    let extracted = try await SocialMediaExtractor.resolveMedia(
                        rawUrl: rawUrl,
                        platform: platform,
                        isCancelled: { cancelFlag.isCancelled }
                    )
                    if cancelFlag.isCancelled || Task.isCancelled {
                        throw CancellationError()
                    }
                    self.cacheUiState = CacheDownloadReducer.onDownloading(
                        title: extracted.title,
                        currentIndex: 0,
                        totalCount: 1
                    )
                    let track = try await SocialMediaExtractor.cacheSocialMediaOffline(
                        extracted: extracted,
                        isCancelled: { cancelFlag.isCancelled }
                    )
                    if self.appendTrackIfNew(track) {
                        addedCount += 1
                    } else {
                        existingCount += 1
                    }
                }

                if cancelFlag.isCancelled || Task.isCancelled {
                    self.cacheUiState = CacheDownloadReducer.onCancelled(addedCount: addedCount)
                } else {
                    self.cacheUiState = CacheDownloadReducer.onCompleted(
                        addedCount: addedCount,
                        existingCount: existingCount,
                        failedCount: failedCount,
                        firstErrorMessage: firstError?.localizedDescription
                    )
                }
            } catch is CancellationError {
                self.cacheUiState = CacheDownloadReducer.onCancelled(addedCount: addedCount)
            } catch YouTubeExtractorError.cancelled {
                self.cacheUiState = CacheDownloadReducer.onCancelled(addedCount: addedCount)
            } catch SocialMediaExtractorError.cancelled {
                self.cacheUiState = CacheDownloadReducer.onCancelled(addedCount: addedCount)
            } catch let socialErr as SocialMediaExtractorError {
                if cancelFlag.isCancelled || Task.isCancelled {
                    self.cacheUiState = CacheDownloadReducer.onCancelled(addedCount: addedCount)
                } else if case let .signInRequired(signInPlatform, message) = socialErr {
                    self.cacheUiState = CacheDownloadReducer.onFailed(
                        message: message,
                        requiresSignIn: true,
                        signInPlatform: signInPlatform
                    )
                } else {
                    self.cacheUiState = CacheDownloadReducer.onFailed(
                        message: socialErr.localizedDescription
                    )
                }
            } catch {
                if cancelFlag.isCancelled || Task.isCancelled {
                    self.cacheUiState = CacheDownloadReducer.onCancelled(addedCount: addedCount)
                } else {
                    self.cacheUiState = CacheDownloadReducer.onFailed(
                        message: error.localizedDescription
                    )
                }
            }
        }
    }

    public func cancelOfflineCache() {
        activeCacheCancelFlag?.set(true)
        cacheTask?.cancel()
        cacheUiState = CacheDownloadReducer.onCancelling()
    }

    public func openCacheSignIn() {
        let platform = cacheUiState.signInPlatform
            ?? UrlValidator.detectPlatform(prefs.youtubeUrl)
        guard let platform else { return }
        openSignInSheet(for: platform, retryCache: true)
    }

    @discardableResult
    private func appendTrackIfNew(_ track: AudioTrack) -> Bool {
        var current = prefs.localPlaylist
        guard !current.contains(where: { $0.uri == track.uri }) else {
            return false
        }
        current.append(track)
        prefs.localPlaylist = current
        routineExecutor.invalidatePlaylist()
        return true
    }

    // MARK: - Local Audio Playlist Management

    public func importLocalAudioFiles(urls: [URL]) {
        guard !urls.isEmpty else { return }
        let fm = FileManager.default
        let importedDir = OfflineAudioPathResolver.importedAudioDirectory(fileManager: fm)
        var current = prefs.localPlaylist
        var existingUris = Set(current.map { $0.uri })
        var added = 0

        for sourceUrl in urls {
            let scoped = sourceUrl.startAccessingSecurityScopedResource()
            defer {
                if scoped {
                    sourceUrl.stopAccessingSecurityScopedResource()
                }
            }

            let baseName = sourceUrl.lastPathComponent.isEmpty ? "LocalTrack.m4a" : sourceUrl.lastPathComponent
            let destUrl = uniqueDestinationUrl(in: importedDir, fileName: baseName, fileManager: fm)
            do {
                if fm.fileExists(atPath: destUrl.path) {
                    try fm.removeItem(at: destUrl)
                }
                try fm.copyItem(at: sourceUrl, to: destUrl)
                let uri = destUrl.absoluteString
                if existingUris.insert(uri).inserted {
                    let displayName = sourceUrl.deletingPathExtension().lastPathComponent
                    current.append(
                        AudioTrack(
                            uri: uri,
                            name: displayName.isEmpty ? baseName : displayName,
                            source: PlaylistSource.local.rawValue
                        )
                    )
                    added += 1
                }
            } catch {
                showToast("Failed to import \(baseName): \(error.localizedDescription)")
            }
        }

        if added > 0 {
            prefs.localPlaylist = current
            routineExecutor.invalidatePlaylist()
            showToast("Added \(added) track(s) to Local Playlist.")
        }
    }

    private func uniqueDestinationUrl(in dir: URL, fileName: String, fileManager: FileManager) -> URL {
        let candidate = dir.appendingPathComponent(fileName)
        if !fileManager.fileExists(atPath: candidate.path) {
            return candidate
        }
        let stem = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        let suffix = String(UUID().uuidString.prefix(6))
        let renamed = ext.isEmpty ? "\(stem)_\(suffix)" : "\(stem)_\(suffix).\(ext)"
        return dir.appendingPathComponent(renamed)
    }

    public func createPlaylist(name: String) {
        let created = prefs.createPlaylist(name: name)
        routineExecutor.invalidatePlaylist()
        showToast("Created playlist \"\(created.name)\"")
    }

    public func renameActivePlaylist(to newName: String) {
        let active = prefs.activePlaylist()
        prefs.renamePlaylist(id: active.id, newName: newName)
    }

    public func selectPlaylist(id: String) {
        guard prefs.activePlaylistId != id else { return }
        prefs.activePlaylistId = id
        routineExecutor.invalidatePlaylist()
    }

    public func deleteActivePlaylist() {
        let active = prefs.activePlaylist()
        let orphans = prefs.deletePlaylist(id: active.id)
        for track in orphans {
            YouTubeAudioExtractor.deleteIfPrivateCacheFile(uriString: track.uri)
        }
        routineExecutor.invalidatePlaylist()
        routineExecutor.stopLocalMediaPlayer()
        showToast("Deleted \"\(active.name)\"")
    }

    public func movePlaylistTrack(from fromIndex: Int, to toIndex: Int) {
        if prefs.moveTrackInActivePlaylist(from: fromIndex, to: toIndex) {
            routineExecutor.onPlaylistReordered(from: fromIndex, to: toIndex)
        }
    }

    public func playPlaylistTrack(at index: Int) {
        _ = routineExecutor.playTrack(at: index)
    }

    public func removePlaylistTrack(at index: Int) {
        let activeId = prefs.activePlaylist().id
        var updated = prefs.localPlaylist
        guard updated.indices.contains(index) else { return }
        let removed = updated.remove(at: index)
        prefs.localPlaylist = updated
        if !prefs.isTrackReferencedInOtherPlaylist(uri: removed.uri, excludingPlaylistId: activeId) {
            YouTubeAudioExtractor.deleteIfPrivateCacheFile(uriString: removed.uri)
        }
        routineExecutor.invalidatePlaylist()
    }

    public func clearPlaylist() {
        let activeId = prefs.activePlaylist().id
        let currentTracks = prefs.localPlaylist
        prefs.localPlaylist = []
        for track in currentTracks {
            if !prefs.isTrackReferencedInOtherPlaylist(uri: track.uri, excludingPlaylistId: activeId) {
                YouTubeAudioExtractor.deleteIfPrivateCacheFile(uriString: track.uri)
            }
        }
        routineExecutor.invalidatePlaylist()
        routineExecutor.stopLocalMediaPlayer()
    }

    // MARK: - Schedule Management

    public func syncSchedule() {
        guard !Self.isRunningUnitTests else { return }
        alarmScheduler.scheduleAll(prefs: prefs)
    }

    public func setStartScheduleEnabled(_ enabled: Bool) {
        prefs.startEnabled = enabled
        if enabled && notificationPermission == .notDetermined && !Self.isRunningUnitTests {
            requestPermission(.notifications)
        }
        syncSchedule()
    }

    public func setStopScheduleEnabled(_ enabled: Bool) {
        prefs.stopEnabled = enabled
        syncSchedule()
    }

    public func scheduleSummaryText() -> String {
        var parts: [String] = []
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE HH:mm"
        let now = Date()

        if prefs.startEnabled {
            let nextStart = AlarmScheduler.computeNextTriggerDate(
                hour: prefs.startHour,
                minute: prefs.startMinute,
                repeatDays: prefs.repeatDays,
                shiftDaysByOne: false,
                now: now
            )
            parts.append("Next Start: \(formatter.string(from: nextStart))")
        }

        if prefs.stopEnabled {
            let shift = AlarmScheduler.shouldShiftStopDay(
                startEnabled: prefs.startEnabled,
                stopEnabled: true,
                startHour: prefs.startHour,
                startMinute: prefs.startMinute,
                stopHour: prefs.stopHour,
                stopMinute: prefs.stopMinute,
                repeatDays: prefs.repeatDays
            )
            let nextStop = AlarmScheduler.computeNextTriggerDate(
                hour: prefs.stopHour,
                minute: prefs.stopMinute,
                repeatDays: prefs.repeatDays,
                shiftDaysByOne: shift,
                now: now
            )
            let rolloverNote = shift ? " (overnight)" : ""
            parts.append("Next Stop: \(formatter.string(from: nextStop))\(rolloverNote)")
        }

        return parts.isEmpty ? "No active schedule." : parts.joined(separator: "  •  ")
    }

    // MARK: - Updater Flow

    private func autoCheckForUpdatesIfNeeded() {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        if nowMs - prefs.lastUpdateCheckMs >= AppUpdater.autoCheckIntervalMs {
            checkForUpdates(manual: false)
        }
    }

    public func checkForUpdates(manual: Bool) {
        guard !Self.isRunningUnitTests else { return }
        if manual {
            isCheckingUpdates = true
            updateStatusText = "Checking GitHub Releases..."
        }

        Task { [weak self] in
            guard let self else { return }
            let result = await AppUpdater.fetchLatestRelease(currentVersion: Self.appVersion)
            if manual {
                self.isCheckingUpdates = false
            }
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)

            switch result {
            case .updateAvailable(let release):
                self.prefs.lastUpdateCheckMs = nowMs
                if manual {
                    self.updateStatusText = "Update available: \(release.tagName)"
                }
                self.availableRelease = release
                self.showUpdatePrompt = true

            case .upToDate(let currentVersion):
                self.prefs.lastUpdateCheckMs = nowMs
                if manual {
                    self.updateStatusText = "Up to date (v\(currentVersion))"
                }

            case .error(let message):
                if manual {
                    self.updateStatusText = message
                }
            }
        }
    }

    public var canOpenAltStore: Bool {
        #if canImport(UIKit)
        return AppUpdater.canOpenAltStore()
        #else
        return false
        #endif
    }

    public func openUpdateInAltStore(_ release: ReleaseInfo) {
        #if canImport(UIKit)
        let targetIpa = release.ipaDownloadUrl ?? AppUpdater.directIpaDownloadUrl
        if let altUrl = AppUpdater.altStoreInstallURL(for: targetIpa) {
            UIApplication.shared.open(altUrl, options: [:], completionHandler: nil)
        }
        #endif
    }

    public func cancelIpaDownload() {
        ipaDownloadTask?.cancel()
        ipaDownloadTask = nil
        showUpdatingDialog = false
        updateStatusText = "Update download cancelled."
    }

    public func startIpaDownload(_ release: ReleaseInfo) {
        ipaDownloadTask?.cancel()
        ipaDownloadTask = nil

        guard let ipaUrl = release.ipaDownloadUrl else {
            #if canImport(UIKit)
            if let webUrl = URL(string: release.htmlUrl) {
                UIApplication.shared.open(webUrl, options: [:], completionHandler: nil)
            }
            #endif
            return
        }

        updateDialogTitle = "Updating TorchTube..."
        updateDialogStatus = "Connecting..."
        updateDownloadPercent = -1
        showUpdatingDialog = true
        updateStatusText = "Downloading update v\(release.versionName)..."

        ipaDownloadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let fileUrl = try await AppUpdater.downloadIpa(
                    from: ipaUrl,
                    versionName: release.versionName
                ) { pct in
                    Task { @MainActor [weak self] in
                        guard let self, self.showUpdatingDialog else { return }
                        self.updateDownloadPercent = pct
                        if pct >= 0 {
                            self.updateDialogStatus = "\(pct)%"
                            self.updateStatusText = "Downloading update: \(pct)%"
                        } else {
                            self.updateDialogStatus = "Downloading..."
                            self.updateStatusText = "Downloading update..."
                        }
                    }
                }
                guard !Task.isCancelled && self.showUpdatingDialog else { return }

                self.updateDownloadPercent = 100
                self.updateDialogTitle = "Update Ready!"
                self.updateDialogStatus = "Opening share sheet..."
                self.updateStatusText = "Ready to install v\(release.versionName)"

                try await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled && self.showUpdatingDialog else { return }

                self.ipaDownloadTask = nil
                self.showUpdatingDialog = false
                self.downloadedIpaShareUrl = fileUrl
            } catch is CancellationError {
                self.ipaDownloadTask = nil
            } catch {
                if Task.isCancelled {
                    self.ipaDownloadTask = nil
                    return
                }
                self.ipaDownloadTask = nil
                self.showUpdatingDialog = false
                self.updateStatusText = "Download failed: \(error.localizedDescription)"
                self.showToast(self.updateStatusText)
            }
        }
    }

    // MARK: - Remote Host & Controller

    public func setRemoteHostEnabled(_ enabled: Bool) {
        if Self.isRunningUnitTests {
            prefs.remoteHostEnabled = enabled
            isRemoteHostRunning = enabled
            return
        }
        prefs.remoteHostEnabled = enabled
        if enabled {
            remoteServer.start()
        } else {
            remoteServer.stop()
        }
    }

    public var hostQrPayload: String? {
        guard isRemoteHostRunning,
              hostWifiIp != "Unavailable",
              !hostWifiIp.isEmpty else {
            return nil
        }
        return RemoteProtocol.buildPairingQr(
            ip: hostWifiIp,
            port: RemoteProtocol.wifiHttpPort,
            pin: prefs.remotePin
        )
    }

    public func discoverWifiHosts() {
        isDiscoveringWifi = true
        remoteStatusText = "Scanning same Wi-Fi network..."
        Task { [weak self] in
            guard let self else { return }
            let hosts = await RemoteClient.discoverWifiHosts(timeout: 1.8)
            self.isDiscoveringWifi = false
            self.discoveredWifiHosts = hosts
            if let first = hosts.first {
                self.prefs.remoteTargetIp = first.ip
                self.remoteTargetPort = first.port
                self.remoteStatusText = "Found \(hosts.count) host(s): \(first.name) (\(first.ip))"
            } else {
                self.remoteStatusText = "No hosts found. Ensure Host is enabled on the other phone."
            }
        }
    }

    public func scanBleHosts() {
        remoteClient.startBleScan(timeout: 6.0)
    }

    public func stopBleScan() {
        remoteClient.stopBleScan()
    }

    public func sendRemoteCommand(_ cmd: String, params: [String: String] = [:]) {
        let trimmedPin = prefs.remoteTargetPin.trimmingCharacters(in: .whitespacesAndNewlines)
        let pin = trimmedPin.isEmpty ? Prefs.defaultRemotePin : trimmedPin
        let request = RemoteRequest(pin: pin, cmd: cmd, params: params)
        let useBt = prefs.remoteUseBluetooth
        let targetIp = prefs.remoteTargetIp.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = remoteTargetPort
        let bleId = selectedRemoteBleId ?? UUID(uuidString: prefs.remoteBtAddress)

        remoteStatusText = "Sending \(cmd)..."
        Task { [weak self] in
            guard let self else { return }
            let response: String
            if useBt {
                guard let bleId else {
                    self.remoteStatusText = "ERR:Select a discovered BLE device first"
                    return
                }
                response = await self.remoteClient.sendBle(peripheralId: bleId, request: request)
            } else {
                response = await RemoteClient.sendWifi(ip: targetIp, request: request, port: port)
            }

            self.remoteStatusText = "Host reply: \(response)"
            if let status = RemoteProtocol.parseStatusResponse(response) {
                let torchStr = status.torchOn ? "ON" : "OFF"
                self.remoteLiveStatusText =
                    "Torch: \(torchStr) • Vol: \(status.volumePercent)% • Mode: \(status.mode) • \(status.playing)"
                let snapped = ((min(max(status.volumePercent, 0), 100) + 2) / 5) * 5
                self.remoteVolumePercent = min(max(snapped, 0), 100)
            }
        }
    }
}

// MARK: - UNUserNotificationCenterDelegate

extension AppState: UNUserNotificationCenterDelegate {
    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let actionId = response.actionIdentifier
        let userInfoAction = response.notification.request.content.userInfo["action"] as? String

        Task { @MainActor [weak self] in
            guard let self else { return }
            if actionId == AlarmScheduler.startActionIdentifier ||
                (actionId == UNNotificationDefaultActionIdentifier && userInfoAction == AlarmScheduler.startActionIdentifier) {
                self.startRoutine()
            } else if actionId == AlarmScheduler.stopActionIdentifier ||
                (actionId == UNNotificationDefaultActionIdentifier && userInfoAction == AlarmScheduler.stopActionIdentifier) {
                self.stopRoutine()
            }
        }
        completionHandler()
    }
}

// MARK: - RemoteHostDelegate

extension AppState: RemoteHostDelegate {
    private nonisolated func runOnMain<T>(_ work: @MainActor () -> T) -> T {
        if Thread.isMainThread {
            return MainActor.assumeIsolated(work)
        }
        return DispatchQueue.main.sync {
            MainActor.assumeIsolated(work)
        }
    }

    nonisolated public func remoteHostCurrentStatus() -> RemoteHostStatus {
        runOnMain {
            let playing = routineExecutor.currentTrackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            return RemoteHostStatus(
                isTorchOn: routineExecutor.isTorchOn,
                volumePercent: prefs.targetVolumePercent,
                routineActionMode: prefs.routineActionMode,
                nowPlayingTitle: playing.isEmpty ? "Idle" : playing
            )
        }
    }

    nonisolated public func remoteHostStartRoutine() {
        runOnMain {
            startRoutine()
        }
    }

    nonisolated public func remoteHostStopRoutine() {
        runOnMain {
            stopRoutine()
        }
    }

    nonisolated public func remoteHostSetTorch(_ enabled: Bool) -> Bool {
        runOnMain {
            routineExecutor.setTorch(on: enabled)
        }
    }

    nonisolated public func remoteHostAdjustVolume(raise: Bool) -> Int {
        runOnMain {
            routineExecutor.adjustVolume(raise: raise)
        }
    }

    nonisolated public func remoteHostSetVolumePercent(_ percent: Int) -> Int {
        runOnMain {
            routineExecutor.applyVolumePercent(percent)
            return prefs.targetVolumePercent
        }
    }

    nonisolated public func remoteHostPreviousTrack() -> String? {
        runOnMain {
            guard routineExecutor.previousTrack() else { return nil }
            let title = routineExecutor.currentTrackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            return title.isEmpty ? "Previous" : title
        }
    }

    nonisolated public func remoteHostNextTrack() -> String? {
        runOnMain {
            guard routineExecutor.nextTrack() else { return nil }
            let title = routineExecutor.currentTrackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            return title.isEmpty ? "Next" : title
        }
    }

    nonisolated public func remoteHostSetMode(_ mode: RoutineActionMode) {
        runOnMain {
            prefs.routineActionMode = mode
        }
    }

    nonisolated public func remoteHostUpdateSchedule(_ update: RemoteScheduleUpdate) {
        runOnMain {
            if let v = update.startEnabled { prefs.startEnabled = v }
            if let h = update.startHour { prefs.startHour = min(max(h, 0), 23) }
            if let m = update.startMinute { prefs.startMinute = min(max(m, 0), 59) }
            if let v = update.stopEnabled { prefs.stopEnabled = v }
            if let h = update.stopHour { prefs.stopHour = min(max(h, 0), 23) }
            if let m = update.stopMinute { prefs.stopMinute = min(max(m, 0), 59) }
            syncSchedule()
        }
    }
}
