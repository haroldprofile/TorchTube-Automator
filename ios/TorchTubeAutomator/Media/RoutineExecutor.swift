import AVFoundation
import Combine
import Foundation
import MediaPlayer
#if canImport(UIKit)
import UIKit
#endif

public enum RoutineControls {
    public static func percentToStreamVolume(_ percent: Int, maxVolume: Int) -> Int {
        guard maxVolume > 0 else { return 0 }
        let clamped = min(max(percent, 0), 100)
        let scaled = ((Double(clamped) / 100.0) * Double(maxVolume)).rounded()
        return min(max(Int(scaled), 0), maxVolume)
    }

    public static func streamVolumeToPercent(_ current: Int, maxVolume: Int) -> Int {
        guard maxVolume > 0 else { return 0 }
        let scaled = ((Double(current) / Double(maxVolume)) * 100.0).rounded()
        return min(max(Int(scaled), 0), 100)
    }

    public static func isMediaIncluded(_ mode: RoutineActionMode) -> Bool {
        mode.includesMedia
    }

    public static func isTorchIncluded(_ mode: RoutineActionMode) -> Bool {
        mode.includesTorch
    }

    public static func clampBrightness(_ level: Int) -> Int {
        min(max(level, 1), 5)
    }

    public static func brightnessToTorchLevel(_ level: Int) -> Float {
        switch clampBrightness(level) {
        case 1: return 0.2
        case 2: return 0.4
        case 3: return 0.6
        case 4: return 0.8
        default: return 1.0
        }
    }
}

@MainActor
public final class RoutineExecutor: ObservableObject {
    public static let shared = RoutineExecutor()

    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var isTorchOn: Bool = false
    @Published public private(set) var torchBrightness: Int = 5
    @Published public private(set) var currentTrackTitle: String = ""
    @Published public private(set) var currentPlayingUri: String = ""
    @Published public private(set) var lastError: String?

    public let prefs: Prefs
    public var isAudioListenerActive: Bool = false
    public var onOpenInAppWeb: ((MediaPlatform, URL) -> Void)?
    public var onToastMessage: ((String) -> Void)?

    private var player: AVPlayer?
    private let endObserverBox = ObserverTokenBox()
    private var navigator: PlaylistNavigator?
    private var playbackTask: Task<Void, Never>?
    private var sessionToken: Int = 0
    private var currentVolumePercent: Int
    private var remoteCommandsConfigured = false
    private var activeYouTubeQueue: [String] = []
    private var activeYouTubeIndex: Int = 0

    public init(prefs: Prefs = Prefs()) {
        self.prefs = prefs
        self.currentVolumePercent = prefs.targetVolumePercent
    }

    // MARK: - Static Parity Helpers

    public nonisolated static func percentToStreamVolume(_ percent: Int, maxVolume: Int) -> Int {
        RoutineControls.percentToStreamVolume(percent, maxVolume: maxVolume)
    }

    public nonisolated static func streamVolumeToPercent(_ current: Int, maxVolume: Int) -> Int {
        RoutineControls.streamVolumeToPercent(current, maxVolume: maxVolume)
    }

    // MARK: - Routine Lifecycle

    public func startRoutine() {
        lastError = nil
        let mode = prefs.routineActionMode

        if mode.includesTorch {
            _ = setTorch(on: true, brightness: torchBrightness)
        }

        isRunning = true
        guard mode.includesMedia else { return }

        configureAudioSessionIfNeeded()
        setupRemoteCommandsIfNeeded()

        if prefs.applyVolumeOnStart {
            applyVolumePercent(prefs.targetVolumePercent)
        }

        let playlist = prefs.localPlaylist
        if shouldUseLocalMusic(playlist: playlist) {
            navigator = PlaylistNavigator(
                trackCount: playlist.sizeOrCount,
                loop: prefs.loopPlaylist,
                shuffle: prefs.shufflePlaylist
            )
            if playCurrentPlaylistTrack(playlist: playlist) {
                return
            }
        }

        let rawUrl = prefs.youtubeUrl
        let normalized = UrlValidator.normalizeShareUrl(rawUrl)
        guard let platform = UrlValidator.detectPlatform(normalized) else {
            lastError = "Invalid media URL configured."
            return
        }

        if prefs.youtubeAudioOnlyMode && platform != .spotify {
            if platform == .youtube {
                playYouTubeAudioOnly(urlString: normalized)
            } else {
                playSocialMediaAudioOnly(urlString: normalized, platform: platform)
            }
            return
        }

        _ = launchMediaUrl(normalized)
    }

    public func stopRoutine() {
        let mode = prefs.routineActionMode

        if mode.includesTorch {
            _ = setTorch(on: false)
        }

        isRunning = false
        guard mode.includesMedia else { return }

        stopLocalMediaPlayer()
        deactivateAudioSessionIfIdle()
    }

    public func toggleRoutine() {
        if isRunning {
            stopRoutine()
        } else {
            startRoutine()
        }
    }

    // MARK: - Torch Controls

    @discardableResult
    public func setTorch(on: Bool, brightness: Int? = nil) -> Bool {
        if let brightness = brightness {
            torchBrightness = RoutineControls.clampBrightness(brightness)
        }

        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else {
            isTorchOn = false
            return false
        }

        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }

            if on {
                let level = RoutineControls.brightnessToTorchLevel(torchBrightness)
                try device.setTorchModeOn(level: level)
                isTorchOn = true
            } else {
                device.torchMode = .off
                isTorchOn = false
            }
            return true
        } catch {
            lastError = "Torch error: \(error.localizedDescription)"
            isTorchOn = false
            return false
        }
    }

    @discardableResult
    public func setBrightness(_ level: Int) -> Bool {
        let clamped = RoutineControls.clampBrightness(level)
        torchBrightness = clamped
        if isTorchOn || (isRunning && prefs.routineActionMode.includesTorch) {
            return setTorch(on: true, brightness: clamped)
        }
        return true
    }

    @discardableResult
    public func adjustTorchBrightness(brighter: Bool) -> Bool {
        let next = RoutineControls.clampBrightness(torchBrightness + (brighter ? 1 : -1))
        torchBrightness = next
        let ok = setTorch(on: true, brightness: next)
        onToastMessage?("Flashlight brightness: \(next) / 5")
        return ok
    }

    public func reapplyTorchOnForegroundIfNeeded() {
        guard isRunning && prefs.routineActionMode.includesTorch else { return }
        _ = setTorch(on: true, brightness: torchBrightness)
    }

    // MARK: - Volume & Playlist Navigation

    public func applyVolumePercent(_ percent: Int) {
        let clamped = min(max(percent, 0), 100)
        currentVolumePercent = clamped
        prefs.targetVolumePercent = clamped
        player?.volume = Float(clamped) / 100.0
    }

    @discardableResult
    public func adjustVolume(raise: Bool) -> Int {
        let step = 20
        let next = min(max(currentVolumePercent + (raise ? step : -step), 0), 100)
        applyVolumePercent(next)
        return next
    }

    @discardableResult
    public func nextTrack() -> Bool {
        let playlist = prefs.localPlaylist
        guard !playlist.isEmpty else { return false }
        let nav = ensureNavigator(playlist: playlist)
        guard nav.next() != nil else { return false }
        return playCurrentPlaylistTrack(playlist: playlist)
    }

    @discardableResult
    public func previousTrack() -> Bool {
        let playlist = prefs.localPlaylist
        guard !playlist.isEmpty else { return false }
        let nav = ensureNavigator(playlist: playlist)
        guard nav.previous() != nil else { return false }
        return playCurrentPlaylistTrack(playlist: playlist)
    }

    @discardableResult
    public func playTrack(at index: Int) -> Bool {
        let playlist = prefs.localPlaylist
        guard playlist.indices.contains(index) else { return false }
        let nav = ensureNavigator(playlist: playlist)
        guard nav.selectTrackIndex(index) else { return false }
        return playCurrentPlaylistTrack(playlist: playlist)
    }

    public func onPlaylistReordered(from fromIndex: Int, to toIndex: Int) {
        navigator?.moveTrack(from: fromIndex, to: toIndex)
    }

    public func invalidatePlaylist() {
        navigator = nil
    }

    // MARK: - External & In-App Web Routing

    @discardableResult
    public func launchMediaUrl(_ rawUrl: String, forceInAppWeb: Bool = false) -> Bool {
        let normalized = UrlValidator.normalizeShareUrl(rawUrl)
        guard let platform = UrlValidator.detectPlatform(normalized) else {
            return false
        }

        let hasCookie = SocialMediaExtractor.hasSessionCookie(for: normalized)
        let route = MediaPlaybackRouter.planRoute(
            rawUrl: normalized,
            audioOnlyMode: false,
            hasSessionCookie: hasCookie,
            isAppInstalled: { schemeUrl in
                Self.canOpenExternalURL(schemeUrl)
            }
        )
        guard let planned = route else { return false }

        if (forceInAppWeb || planned.type == .inAppWeb) && platform != .spotify {
            guard let target = planned.webFallbackUrl ?? planned.url else { return false }
            currentTrackTitle = "\(platform.displayName) In-App"
            updateNowPlayingInfo(title: currentTrackTitle, isPlaying: true)
            onOpenInAppWeb?(platform, target)
            return true
        }

        for schemeUrl in planned.appSchemeUrls {
            if Self.canOpenExternalURL(schemeUrl) {
                Self.openExternalURL(schemeUrl)
                currentTrackTitle = platform.displayName
                return true
            }
        }

        if platform == .spotify {
            if let fallback = planned.webFallbackUrl ?? planned.url {
                Self.openExternalURL(fallback)
                currentTrackTitle = platform.displayName
                return true
            }
            return false
        }

        if let webUrl = planned.webFallbackUrl ?? planned.url {
            if platform == .youtube {
                Self.openExternalURL(webUrl)
                currentTrackTitle = platform.displayName
                return true
            }
            currentTrackTitle = "\(platform.displayName) In-App"
            updateNowPlayingInfo(title: currentTrackTitle, isPlaying: true)
            onOpenInAppWeb?(platform, webUrl)
            return true
        }
        return false
    }

    // MARK: - Audio Playback Engine

    public func stopLocalMediaPlayer() {
        sessionToken &+= 1
        playbackTask?.cancel()
        playbackTask = nil
        activeYouTubeQueue = []
        activeYouTubeIndex = 0
        releasePlayer()
    }

    private func releasePlayer() {
        endObserverBox.clear()
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        currentTrackTitle = ""
        currentPlayingUri = ""
        updateNowPlayingInfo(title: "", isPlaying: false)
    }

    private func playCurrentPlaylistTrack(playlist: [AudioTrack]) -> Bool {
        let nav = ensureNavigator(playlist: playlist)
        guard let idx = nav.currentIndex(),
              idx >= 0 && idx < playlist.count else {
            return false
        }
        let track = playlist[idx]
        guard let resolvedUrl = OfflineAudioPathResolver.resolvePlayableURL(for: track.uri) else {
            lastError = "Audio file missing for \(track.name)"
            onToastMessage?("Audio file missing: \(track.name)")
            return false
        }

        sessionToken &+= 1
        let expectedToken = sessionToken
        playbackTask?.cancel()
        playbackTask = nil

        let started = startAVPlayer(
            url: resolvedUrl,
            title: track.name,
            headers: [:],
            expectedToken: expectedToken
        ) { [weak self] in
            guard let self = self, self.sessionToken == expectedToken else { return }
            let latestPlaylist = self.prefs.localPlaylist
            let latestNav = self.ensureNavigator(playlist: latestPlaylist)
            if latestNav.next() != nil {
                _ = self.playCurrentPlaylistTrack(playlist: latestPlaylist)
            } else {
                self.stopLocalMediaPlayer()
            }
        }
        if started {
            currentPlayingUri = track.uri
        }
        return started
    }

    private func playYouTubeAudioOnly(urlString: String) {
        sessionToken &+= 1
        let token = sessionToken
        playbackTask?.cancel()
        currentTrackTitle = "Loading YouTube audio..."

        playbackTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                let queue: [String]
                if YouTubeAudioExtractor.isYouTubePlaylistUrl(urlString) {
                    do {
                        let items = try await YouTubeAudioExtractor.extractPlaylistItems(for: urlString)
                        queue = items.isEmpty ? [urlString] : items.map { $0.url }
                    } catch {
                        if YouTubeAudioExtractor.hasWatchVideoId(urlString) {
                            queue = [urlString]
                        } else {
                            throw error
                        }
                    }
                } else {
                    queue = [urlString]
                }

                guard !Task.isCancelled, self.sessionToken == token else { return }
                self.activeYouTubeQueue = queue
                await self.playYouTubeQueue(at: 0, token: token)
            } catch {
                guard !Task.isCancelled, self.sessionToken == token else { return }
                self.handleAudioFallback(message: "YouTube audio unavailable: \(error.localizedDescription)")
            }
        }
    }

    private func playYouTubeQueue(at startIndex: Int, token: Int) async {
        var index = startIndex
        while !Task.isCancelled && sessionToken == token && index < activeYouTubeQueue.count {
            let videoUrl = activeYouTubeQueue[index]
            do {
                let extracted = try await YouTubeAudioExtractor.extractAudio(for: videoUrl, allowHLS: true)
                guard !Task.isCancelled, sessionToken == token else { return }

                let cachedUrl = YouTubeAudioExtractor.findCachedTrackFile(videoId: extracted.videoId)
                let playbackUrl: URL?
                let headers: [String: String]
                if let cached = cachedUrl {
                    playbackUrl = cached
                    headers = [:]
                } else {
                    playbackUrl = URL(string: extracted.audioUrl)
                    headers = ["User-Agent": YouTubeAudioExtractor.defaultUserAgent]
                }

                guard let finalUrl = playbackUrl else {
                    if index == 0 {
                        throw YouTubeExtractorError.invalidUrl
                    }
                    index += 1
                    continue
                }

                activeYouTubeIndex = index
                let currentIndex = index
                let started = startAVPlayer(
                    url: finalUrl,
                    title: extracted.title,
                    headers: headers,
                    expectedToken: token
                ) { [weak self] in
                    guard let self = self, self.sessionToken == token else { return }
                    self.playbackTask = Task { [weak self] in
                        await self?.playYouTubeQueue(at: currentIndex + 1, token: token)
                    }
                }
                if started {
                    return
                }
                if index == 0 {
                    throw YouTubeExtractorError.noCompatibleStream(extracted.title)
                }
            } catch {
                if index == 0 {
                    handleAudioFallback(message: "YouTube audio unavailable: \(error.localizedDescription)")
                    return
                }
            }
            index += 1
        }
        if sessionToken == token {
            stopLocalMediaPlayer()
        }
    }

    private func playSocialMediaAudioOnly(urlString: String, platform: MediaPlatform) {
        sessionToken &+= 1
        let token = sessionToken
        playbackTask?.cancel()
        currentTrackTitle = "Loading \(platform.displayName) audio..."

        playbackTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                let extracted = try await SocialMediaExtractor.resolveMedia(rawUrl: urlString, platform: platform)
                guard !Task.isCancelled, self.sessionToken == token else { return }

                let cachedUrl = YouTubeAudioExtractor.findCachedTrackFile(videoId: extracted.id)
                let playbackUrl = cachedUrl ?? URL(string: extracted.streamUrl)
                let headers = cachedUrl == nil ? extracted.headers : [:]

                guard let finalUrl = playbackUrl else {
                    throw SocialMediaExtractorError.mediaUnavailable(
                        platform: platform,
                        message: SocialMediaExtractorError.defaultUnavailableMessage(for: platform)
                    )
                }

                let started = self.startAVPlayer(
                    url: finalUrl,
                    title: extracted.title,
                    headers: headers,
                    expectedToken: token
                ) { [weak self] in
                    guard let self = self, self.sessionToken == token else { return }
                    self.stopLocalMediaPlayer()
                }
                if !started {
                    throw SocialMediaExtractorError.mediaUnavailable(
                        platform: platform,
                        message: "Player could not start \(platform.displayName) stream."
                    )
                }
            } catch let socialError as SocialMediaExtractorError {
                guard !Task.isCancelled, self.sessionToken == token else { return }
                if case .signInRequired = socialError {
                    self.currentTrackTitle = ""
                    self.lastError = socialError.localizedDescription
                    self.onToastMessage?(socialError.localizedDescription)
                } else {
                    self.handleAudioFallback(message: socialError.localizedDescription)
                }
            } catch {
                guard !Task.isCancelled, self.sessionToken == token else { return }
                self.handleAudioFallback(message: error.localizedDescription)
            }
        }
    }

    private func handleAudioFallback(message: String) {
        currentTrackTitle = ""
        lastError = message
        let fallback = prefs.localPlaylist
        if !fallback.isEmpty {
            onToastMessage?("\(message); playing local playlist.")
            navigator = PlaylistNavigator(
                trackCount: fallback.count,
                loop: prefs.loopPlaylist,
                shuffle: prefs.shufflePlaylist
            )
            _ = playCurrentPlaylistTrack(playlist: fallback)
        } else {
            onToastMessage?(message)
        }
    }

    @discardableResult
    private func startAVPlayer(
        url: URL,
        title: String,
        headers: [String: String],
        expectedToken: Int,
        onComplete: @escaping @MainActor () -> Void
    ) -> Bool {
        guard sessionToken == expectedToken else { return false }
        releasePlayer()

        configureAudioSessionIfNeeded()
        setupRemoteCommandsIfNeeded()

        let asset: AVURLAsset
        if url.isFileURL {
            asset = AVURLAsset(url: url)
        } else {
            var mergedHeaders = headers
            if !mergedHeaders.keys.contains(where: { $0.lowercased() == "user-agent" }) {
                mergedHeaders["User-Agent"] = YouTubeAudioExtractor.defaultUserAgent
            }
            asset = AVURLAsset(
                url: url,
                options: ["AVURLAssetHTTPHeaderFieldsKey": mergedHeaders]
            )
        }

        let item = AVPlayerItem(asset: asset)
        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.volume = Float(min(max(currentVolumePercent, 0), 100)) / 100.0

        endObserverBox.setToken(
            NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { _ in
                Task { @MainActor in
                    onComplete()
                }
            }
        )

        player = avPlayer
        currentTrackTitle = title
        avPlayer.play()
        updateNowPlayingInfo(title: title, isPlaying: true)
        return true
    }

    // MARK: - Helpers

    private func ensureNavigator(playlist: [AudioTrack]) -> PlaylistNavigator {
        if let current = navigator,
           current.trackCount == playlist.count,
           current.loop == prefs.loopPlaylist,
           current.shuffle == prefs.shufflePlaylist {
            return current
        }
        let created = PlaylistNavigator(
            trackCount: playlist.count,
            loop: prefs.loopPlaylist,
            shuffle: prefs.shufflePlaylist
        )
        navigator = created
        return created
    }

    private func shouldUseLocalMusic(playlist: [AudioTrack]) -> Bool {
        guard !playlist.isEmpty else { return false }
        if prefs.alwaysUseLocalMusic { return true }
        if !UrlValidator.isValidMediaUrl(prefs.youtubeUrl) { return true }
        return false
    }

    private func configureAudioSessionIfNeeded() {
        let session = AVAudioSession.sharedInstance()
        do {
            if isAudioListenerActive {
                try session.setCategory(
                    .playAndRecord,
                    mode: .default,
                    options: [.defaultToSpeaker, .mixWithOthers, .allowBluetooth]
                )
            } else {
                try session.setCategory(.playback, mode: .default, options: [])
            }
            try session.setActive(true)
        } catch {
            // Best effort; simulator or locked test environment may ignore
        }
    }

    private func deactivateAudioSessionIfIdle() {
        guard !isAudioListenerActive else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    private func setupRemoteCommandsIfNeeded() {
        guard !remoteCommandsConfigured else { return }
        remoteCommandsConfigured = true
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                if let player = self.player {
                    player.play()
                    self.updateNowPlayingInfo(title: self.currentTrackTitle, isPlaying: true)
                } else if !self.isRunning {
                    self.startRoutine()
                }
            }
            return .success
        }

        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                self.player?.pause()
                self.updateNowPlayingInfo(title: self.currentTrackTitle, isPlaying: false)
            }
            return .success
        }

        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                _ = self?.nextTrack()
            }
            return .success
        }

        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                _ = self?.previousTrack()
            }
            return .success
        }
    }

    private func updateNowPlayingInfo(title: String, isPlaying: Bool) {
        if title.isEmpty {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "TorchTube Automator",
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
    }

    private static func canOpenExternalURL(_ url: URL) -> Bool {
        #if canImport(UIKit)
        return UIApplication.shared.canOpenURL(url)
        #else
        return false
        #endif
    }

    private static func openExternalURL(_ url: URL) {
        #if canImport(UIKit)
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
        #endif
    }
}

private extension Array {
    var sizeOrCount: Int { count }
}

private final class ObserverTokenBox {
    private var token: NSObjectProtocol?

    func setToken(_ newToken: NSObjectProtocol?) {
        clear()
        token = newToken
    }

    func clear() {
        if let existing = token {
            NotificationCenter.default.removeObserver(existing)
            token = nil
        }
    }

    deinit {
        clear()
    }
}
