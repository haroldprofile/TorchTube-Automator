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
    private static let keyNamedPlaylists = "named_playlists"
    private static let keyActivePlaylistId = "active_playlist_id"
    public static let defaultPlaylistId = "default"
    public static let defaultPlaylistName = "Default"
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

    private func loadLegacyPlaylistTracksLocked() -> [AudioTrack] {
        if let raw = defaults.string(forKey: Self.keyLocalPlaylist) {
            return PlaylistSerializer.decode(raw)
        }
        let legacyUri = defaults.string(forKey: Self.keyLocalAudioUri) ?? ""
        if !legacyUri.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let legacyName = (defaults.string(forKey: Self.keyLocalAudioName) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return [
                AudioTrack(
                    uri: legacyUri,
                    name: legacyName.isEmpty ? "Local Audio" : legacyName,
                    source: PlaylistSource.local.rawValue
                )
            ]
        }
        return []
    }

    private func loadNamedPlaylistsLocked() -> [NamedPlaylist] {
        if let raw = defaults.string(forKey: Self.keyNamedPlaylists) {
            let decoded = NamedPlaylistSerializer.decode(raw)
            if !decoded.isEmpty {
                return decoded
            }
        }
        let legacy = loadLegacyPlaylistTracksLocked()
        let migrated = [
            NamedPlaylist(
                id: Self.defaultPlaylistId,
                name: Self.defaultPlaylistName,
                tracks: legacy
            )
        ]
        defaults.set(NamedPlaylistSerializer.encode(migrated), forKey: Self.keyNamedPlaylists)
        defaults.set(Self.defaultPlaylistId, forKey: Self.keyActivePlaylistId)
        defaults.set(PlaylistSerializer.encode(legacy), forKey: Self.keyLocalPlaylist)
        return migrated
    }

    private func activePlaylistIdLocked(in playlists: [NamedPlaylist]) -> String {
        let stored = (defaults.string(forKey: Self.keyActivePlaylistId) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = playlists.first(where: { $0.id == stored }) {
            return match.id
        }
        return playlists.first?.id ?? Self.defaultPlaylistId
    }

    public var namedPlaylists: [NamedPlaylist] {
        get { withLock { loadNamedPlaylistsLocked() } }
        set {
            withLock {
                let safe = newValue.isEmpty
                    ? [NamedPlaylist(id: Self.defaultPlaylistId, name: Self.defaultPlaylistName, tracks: [])]
                    : newValue
                let activeId = activePlaylistIdLocked(in: safe)
                let activeTracks = safe.first(where: { $0.id == activeId })?.tracks ?? []
                defaults.set(NamedPlaylistSerializer.encode(safe), forKey: Self.keyNamedPlaylists)
                defaults.set(activeId, forKey: Self.keyActivePlaylistId)
                defaults.set(PlaylistSerializer.encode(activeTracks), forKey: Self.keyLocalPlaylist)
            }
            notifyChange()
        }
    }

    public var activePlaylistId: String {
        get {
            withLock {
                let all = loadNamedPlaylistsLocked()
                return activePlaylistIdLocked(in: all)
            }
        }
        set {
            withLock {
                let all = loadNamedPlaylistsLocked()
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolved = all.first(where: { $0.id == trimmed }) ?? all.first
                let resolvedId = resolved?.id ?? Self.defaultPlaylistId
                defaults.set(resolvedId, forKey: Self.keyActivePlaylistId)
                defaults.set(PlaylistSerializer.encode(resolved?.tracks ?? []), forKey: Self.keyLocalPlaylist)
            }
            notifyChange()
        }
    }

    public func activePlaylist() -> NamedPlaylist {
        withLock {
            let all = loadNamedPlaylistsLocked()
            let activeId = activePlaylistIdLocked(in: all)
            return all.first(where: { $0.id == activeId })
                ?? NamedPlaylist(id: Self.defaultPlaylistId, name: Self.defaultPlaylistName, tracks: [])
        }
    }

    @discardableResult
    public func createPlaylist(name: String) -> NamedPlaylist {
        let created: NamedPlaylist = withLock {
            var all = loadNamedPlaylistsLocked()
            let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalName = clean.isEmpty ? "Playlist \(all.count + 1)" : clean
            let id = "pl_\(Int(Date().timeIntervalSince1970 * 1000))_\(all.count)"
            let pl = NamedPlaylist(id: id, name: finalName, tracks: [])
            all.append(pl)
            defaults.set(NamedPlaylistSerializer.encode(all), forKey: Self.keyNamedPlaylists)
            defaults.set(pl.id, forKey: Self.keyActivePlaylistId)
            defaults.set("", forKey: Self.keyLocalPlaylist)
            return pl
        }
        notifyChange()
        return created
    }

    public func renamePlaylist(id: String, newName: String) {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        withLock {
            var all = loadNamedPlaylistsLocked()
            for i in all.indices where all[i].id == id {
                all[i].name = clean
            }
            defaults.set(NamedPlaylistSerializer.encode(all), forKey: Self.keyNamedPlaylists)
        }
        notifyChange()
    }

    @discardableResult
    public func deletePlaylist(id: String) -> [AudioTrack] {
        let orphans: [AudioTrack] = withLock {
            let all = loadNamedPlaylistsLocked()
            guard let target = all.first(where: { $0.id == id }) else { return [] }
            let remaining = all.filter { $0.id != id }
            let finalLists = remaining.isEmpty
                ? [NamedPlaylist(id: Self.defaultPlaylistId, name: Self.defaultPlaylistName, tracks: [])]
                : remaining
            let remainingUris = Set(finalLists.flatMap { $0.tracks }.map { $0.uri })
            let orphanTracks = target.tracks.filter { !remainingUris.contains($0.uri) }
            let currentActive = activePlaylistIdLocked(in: all)
            let nextActive = (currentActive == id) ? (finalLists.first?.id ?? Self.defaultPlaylistId) : currentActive
            let nextTracks = finalLists.first(where: { $0.id == nextActive })?.tracks ?? []
            defaults.set(NamedPlaylistSerializer.encode(finalLists), forKey: Self.keyNamedPlaylists)
            defaults.set(nextActive, forKey: Self.keyActivePlaylistId)
            defaults.set(PlaylistSerializer.encode(nextTracks), forKey: Self.keyLocalPlaylist)
            return orphanTracks
        }
        notifyChange()
        return orphans
    }

    public func isTrackReferencedInOtherPlaylist(uri: String, excludingPlaylistId: String) -> Bool {
        withLock {
            let all = loadNamedPlaylistsLocked()
            return all.contains { pl in
                pl.id != excludingPlaylistId && pl.tracks.contains { $0.uri == uri }
            }
        }
    }

    @discardableResult
    public func moveTrackInActivePlaylist(from fromIndex: Int, to toIndex: Int) -> Bool {
        let moved: Bool = withLock {
            var all = loadNamedPlaylistsLocked()
            let activeId = activePlaylistIdLocked(in: all)
            guard let plIdx = all.firstIndex(where: { $0.id == activeId }) else { return false }
            var tracks = all[plIdx].tracks
            guard tracks.indices.contains(fromIndex),
                  tracks.indices.contains(toIndex),
                  fromIndex != toIndex else {
                return false
            }
            let item = tracks.remove(at: fromIndex)
            tracks.insert(item, at: toIndex)
            all[plIdx].tracks = tracks
            defaults.set(NamedPlaylistSerializer.encode(all), forKey: Self.keyNamedPlaylists)
            defaults.set(PlaylistSerializer.encode(tracks), forKey: Self.keyLocalPlaylist)
            return true
        }
        if moved { notifyChange() }
        return moved
    }

    public var localPlaylist: [AudioTrack] {
        get { activePlaylist().tracks }
        set {
            withLock {
                var all = loadNamedPlaylistsLocked()
                let activeId = activePlaylistIdLocked(in: all)
                if let idx = all.firstIndex(where: { $0.id == activeId }) {
                    all[idx].tracks = newValue
                }
                defaults.set(NamedPlaylistSerializer.encode(all), forKey: Self.keyNamedPlaylists)
                defaults.set(activeId, forKey: Self.keyActivePlaylistId)
                defaults.set(PlaylistSerializer.encode(newValue), forKey: Self.keyLocalPlaylist)
            }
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
