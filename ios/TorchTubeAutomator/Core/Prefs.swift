import Foundation
import Combine

public enum ListenerMode: String, CaseIterable, Codable, Sendable {
    case clap = "CLAP"
    case voice = "VOICE"
}

public enum RoutineActionMode: String, CaseIterable, Codable, Sendable {
    case both = "BOTH"
    case mediaOnly = "MEDIA_ONLY"
    case flashlightOnly = "FLASHLIGHT_ONLY"

    public var includesTorch: Bool {
        switch self {
        case .both, .flashlightOnly:
            return true
        case .mediaOnly:
            return false
        }
    }

    public var includesMedia: Bool {
        switch self {
        case .both, .mediaOnly:
            return true
        case .flashlightOnly:
            return false
        }
    }

    public var displayName: String {
        switch self {
        case .both:
            return "Lights + Media"
        case .mediaOnly:
            return "Media Only"
        case .flashlightOnly:
            return "Flashlight Only"
        }
    }
}

public enum AppThemeMode: String, CaseIterable, Codable, Sendable {
    case dark = "DARK"
    case light = "LIGHT"
    case pink = "PINK"

    public var displayName: String {
        switch self {
        case .dark: return "Dark"
        case .light: return "Light"
        case .pink: return "Pink"
        }
    }
}

public enum MediaPlatform: String, CaseIterable, Codable, Sendable {
    case youtube = "YOUTUBE"
    case spotify = "SPOTIFY"
    case tiktok = "TIKTOK"
    case dailymotion = "DAILYMOTION"
    case facebook = "FACEBOOK"

    public var displayName: String {
        switch self {
        case .youtube: return "YouTube"
        case .spotify: return "Spotify"
        case .tiktok: return "TikTok"
        case .dailymotion: return "Dailymotion"
        case .facebook: return "Facebook"
        }
    }
}

public enum PlaylistSource: String, CaseIterable, Codable, Sendable {
    case youtube = "YOUTUBE"
    case spotify = "SPOTIFY"
    case tiktok = "TIKTOK"
    case dailymotion = "DAILYMOTION"
    case facebook = "FACEBOOK"
    case local = "LOCAL"
}

public final class Prefs: ObservableObject {
    public static let defaultUrl = "https://www.youtube.com/watch?v=jfKfPfyJRdk"
    public static let defaultVoicePhrase = "lights and video"
    public static let defaultRemotePin = "1234"

    private static let keyYoutubeUrl = "youtube_url"
    private static let keyStartEnabled = "start_enabled"
    private static let keyStartHour = "start_hour"
    private static let keyStartMinute = "start_minute"
    private static let keyStopEnabled = "stop_enabled"
    private static let keyStopHour = "stop_hour"
    private static let keyStopMinute = "stop_minute"
    private static let keyRepeatDays = "repeat_days"
    private static let keyListenerEnabled = "listener_enabled"
    private static let keyListenerMode = "listener_mode"
    private static let keyClapSensitivity = "clap_sensitivity"
    private static let keyVoicePhrase = "voice_phrase"
    private static let keyLocalAudioUri = "local_audio_uri"
    private static let keyLocalAudioName = "local_audio_name"
    private static let keyLocalPlaylist = "local_playlist"
    private static let keyLoopPlaylist = "loop_playlist"
    private static let keyShufflePlaylist = "shuffle_playlist"
    private static let keyAlwaysLocalMusic = "always_local_music"
    private static let keyPreferredMusicPackage = "preferred_music_package"
    private static let keyRoutineActionMode = "routine_action_mode"
    private static let keyTargetVolumePercent = "target_volume_percent"
    private static let keyApplyVolumeOnStart = "apply_volume_on_start"
    private static let keyRemoteHostEnabled = "remote_host_enabled"
    private static let keyRemotePin = "remote_pin"
    private static let keyRemoteTargetIp = "remote_target_ip"
    private static let keyRemoteTargetPin = "remote_target_pin"
    private static let keyRemoteUseBt = "remote_use_bt"
    private static let keyRemoteBtAddress = "remote_bt_address"
    private static let keyYoutubeAudioOnly = "youtube_audio_only"
    private static let keyLastUpdateCheckMs = "last_update_check_ms"
    private static let keyThemeMode = "theme_mode"

    private let defaults: UserDefaults
    private let lock = NSLock()

    public init(userDefaults: UserDefaults = .standard) {
        self.defaults = userDefaults
    }

    private func notifyChange() {
        if Thread.isMainThread {
            objectWillChange.send()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.objectWillChange.send()
            }
        }
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private func bool(forKey key: String, default defaultValue: Bool) -> Bool {
        withLock {
            if defaults.object(forKey: key) == nil {
                return defaultValue
            }
            return defaults.bool(forKey: key)
        }
    }

    private func int(forKey key: String, default defaultValue: Int) -> Int {
        withLock {
            if defaults.object(forKey: key) == nil {
                return defaultValue
            }
            return defaults.integer(forKey: key)
        }
    }

    private func int64(forKey key: String, default defaultValue: Int64) -> Int64 {
        withLock {
            guard let num = defaults.object(forKey: key) as? NSNumber else {
                return defaultValue
            }
            return num.int64Value
        }
    }

    public var youtubeUrl: String {
        get { withLock { defaults.string(forKey: Self.keyYoutubeUrl) ?? Self.defaultUrl } }
        set {
            withLock { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.keyYoutubeUrl) }
            notifyChange()
        }
    }

    public var startEnabled: Bool {
        get { bool(forKey: Self.keyStartEnabled, default: false) }
        set {
            withLock { defaults.set(newValue, forKey: Self.keyStartEnabled) }
            notifyChange()
        }
    }

    public var startHour: Int {
        get { min(max(int(forKey: Self.keyStartHour, default: 7), 0), 23) }
        set {
            withLock { defaults.set(min(max(newValue, 0), 23), forKey: Self.keyStartHour) }
            notifyChange()
        }
    }

    public var startMinute: Int {
        get { min(max(int(forKey: Self.keyStartMinute, default: 0), 0), 59) }
        set {
            withLock { defaults.set(min(max(newValue, 0), 59), forKey: Self.keyStartMinute) }
            notifyChange()
        }
    }

    public var stopEnabled: Bool {
        get { bool(forKey: Self.keyStopEnabled, default: false) }
        set {
            withLock { defaults.set(newValue, forKey: Self.keyStopEnabled) }
            notifyChange()
        }
    }

    public var stopHour: Int {
        get { min(max(int(forKey: Self.keyStopHour, default: 7), 0), 23) }
        set {
            withLock { defaults.set(min(max(newValue, 0), 23), forKey: Self.keyStopHour) }
            notifyChange()
        }
    }

    public var stopMinute: Int {
        get { min(max(int(forKey: Self.keyStopMinute, default: 30), 0), 59) }
        set {
            withLock { defaults.set(min(max(newValue, 0), 59), forKey: Self.keyStopMinute) }
            notifyChange()
        }
    }

    public var repeatDays: Set<Int> {
        get {
            withLock {
                guard let stored = defaults.stringArray(forKey: Self.keyRepeatDays) else {
                    return []
                }
                return Set(stored.compactMap { Int($0) }.filter { (1...7).contains($0) })
            }
        }
        set {
            let filtered = newValue.filter { (1...7).contains($0) }.sorted().map { String($0) }
            withLock { defaults.set(filtered, forKey: Self.keyRepeatDays) }
            notifyChange()
        }
    }

    public var listenerEnabled: Bool {
        get { bool(forKey: Self.keyListenerEnabled, default: false) }
        set {
            withLock { defaults.set(newValue, forKey: Self.keyListenerEnabled) }
            notifyChange()
        }
    }

    public var listenerMode: ListenerMode {
        get {
            withLock {
                guard let raw = defaults.string(forKey: Self.keyListenerMode),
                      let mode = ListenerMode(rawValue: raw) else {
                    return .clap
                }
                return mode
            }
        }
        set {
            withLock { defaults.set(newValue.rawValue, forKey: Self.keyListenerMode) }
            notifyChange()
        }
    }

    public var clapSensitivity: Int {
        get { min(max(int(forKey: Self.keyClapSensitivity, default: 60), 1), 100) }
        set {
            withLock { defaults.set(min(max(newValue, 1), 100), forKey: Self.keyClapSensitivity) }
            notifyChange()
        }
    }

    public var voicePhrase: String {
        get {
            withLock {
                guard let raw = defaults.string(forKey: Self.keyVoicePhrase),
                      !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return Self.defaultVoicePhrase
                }
                return raw
            }
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = trimmed.isEmpty ? Self.defaultVoicePhrase : trimmed
            withLock { defaults.set(value, forKey: Self.keyVoicePhrase) }
            notifyChange()
        }
    }

    public var localAudioUri: String {
        get { withLock { defaults.string(forKey: Self.keyLocalAudioUri) ?? "" } }
        set {
            withLock { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.keyLocalAudioUri) }
            notifyChange()
        }
    }

    public var localAudioName: String {
        get { withLock { defaults.string(forKey: Self.keyLocalAudioName) ?? "" } }
        set {
            withLock { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.keyLocalAudioName) }
            notifyChange()
        }
    }

    public var localPlaylist: [AudioTrack] {
        get {
            withLock {
                if let raw = defaults.string(forKey: Self.keyLocalPlaylist) {
                    return PlaylistSerializer.decode(raw)
                }
                let legacyUri = defaults.string(forKey: Self.keyLocalAudioUri) ?? ""
                if !legacyUri.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let legacyName = (defaults.string(forKey: Self.keyLocalAudioName) ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let migrated = [
                        AudioTrack(
                            uri: legacyUri,
                            name: legacyName.isEmpty ? "Local Audio" : legacyName,
                            source: PlaylistSource.local.rawValue
                        )
                    ]
                    defaults.set(PlaylistSerializer.encode(migrated), forKey: Self.keyLocalPlaylist)
                    return migrated
                }
                return []
            }
        }
        set {
            withLock { defaults.set(PlaylistSerializer.encode(newValue), forKey: Self.keyLocalPlaylist) }
            notifyChange()
        }
    }

    public var loopPlaylist: Bool {
        get { bool(forKey: Self.keyLoopPlaylist, default: true) }
        set {
            withLock { defaults.set(newValue, forKey: Self.keyLoopPlaylist) }
            notifyChange()
        }
    }

    public var shufflePlaylist: Bool {
        get { bool(forKey: Self.keyShufflePlaylist, default: false) }
        set {
            withLock { defaults.set(newValue, forKey: Self.keyShufflePlaylist) }
            notifyChange()
        }
    }

    public var alwaysUseLocalMusic: Bool {
        get { bool(forKey: Self.keyAlwaysLocalMusic, default: false) }
        set {
            withLock { defaults.set(newValue, forKey: Self.keyAlwaysLocalMusic) }
            notifyChange()
        }
    }

    public var preferredMusicPackage: String {
        get { withLock { defaults.string(forKey: Self.keyPreferredMusicPackage) ?? "" } }
        set {
            withLock { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.keyPreferredMusicPackage) }
            notifyChange()
        }
    }

    public var routineActionMode: RoutineActionMode {
        get {
            withLock {
                guard let raw = defaults.string(forKey: Self.keyRoutineActionMode),
                      let mode = RoutineActionMode(rawValue: raw) else {
                    return .both
                }
                return mode
            }
        }
        set {
            withLock { defaults.set(newValue.rawValue, forKey: Self.keyRoutineActionMode) }
            notifyChange()
        }
    }

    public var targetVolumePercent: Int {
        get { min(max(int(forKey: Self.keyTargetVolumePercent, default: 70), 0), 100) }
        set {
            withLock { defaults.set(min(max(newValue, 0), 100), forKey: Self.keyTargetVolumePercent) }
            notifyChange()
        }
    }

    public var applyVolumeOnStart: Bool {
        get { bool(forKey: Self.keyApplyVolumeOnStart, default: false) }
        set {
            withLock { defaults.set(newValue, forKey: Self.keyApplyVolumeOnStart) }
            notifyChange()
        }
    }

    public var remoteHostEnabled: Bool {
        get { bool(forKey: Self.keyRemoteHostEnabled, default: false) }
        set {
            withLock { defaults.set(newValue, forKey: Self.keyRemoteHostEnabled) }
            notifyChange()
        }
    }

    public var remotePin: String {
        get {
            withLock {
                guard let raw = defaults.string(forKey: Self.keyRemotePin),
                      !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return Self.defaultRemotePin
                }
                return raw
            }
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = trimmed.isEmpty ? Self.defaultRemotePin : trimmed
            withLock { defaults.set(value, forKey: Self.keyRemotePin) }
            notifyChange()
        }
    }

    public var remoteTargetIp: String {
        get { withLock { defaults.string(forKey: Self.keyRemoteTargetIp) ?? "" } }
        set {
            withLock { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.keyRemoteTargetIp) }
            notifyChange()
        }
    }

    public var remoteTargetPin: String {
        get {
            withLock {
                guard let raw = defaults.string(forKey: Self.keyRemoteTargetPin),
                      !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return Self.defaultRemotePin
                }
                return raw
            }
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = trimmed.isEmpty ? Self.defaultRemotePin : trimmed
            withLock { defaults.set(value, forKey: Self.keyRemoteTargetPin) }
            notifyChange()
        }
    }

    public var remoteUseBluetooth: Bool {
        get { bool(forKey: Self.keyRemoteUseBt, default: false) }
        set {
            withLock { defaults.set(newValue, forKey: Self.keyRemoteUseBt) }
            notifyChange()
        }
    }

    public var remoteBtAddress: String {
        get { withLock { defaults.string(forKey: Self.keyRemoteBtAddress) ?? "" } }
        set {
            withLock { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.keyRemoteBtAddress) }
            notifyChange()
        }
    }

    public var youtubeAudioOnlyMode: Bool {
        get { bool(forKey: Self.keyYoutubeAudioOnly, default: false) }
        set {
            withLock { defaults.set(newValue, forKey: Self.keyYoutubeAudioOnly) }
            notifyChange()
        }
    }

    public var lastUpdateCheckMs: Int64 {
        get { int64(forKey: Self.keyLastUpdateCheckMs, default: 0) }
        set {
            withLock { defaults.set(NSNumber(value: newValue), forKey: Self.keyLastUpdateCheckMs) }
            notifyChange()
        }
    }

    public var themeMode: AppThemeMode {
        get {
            withLock {
                guard let raw = defaults.string(forKey: Self.keyThemeMode),
                      let mode = AppThemeMode(rawValue: raw) else {
                    return .dark
                }
                return mode
            }
        }
        set {
            withLock { defaults.set(newValue.rawValue, forKey: Self.keyThemeMode) }
            notifyChange()
        }
    }
}
