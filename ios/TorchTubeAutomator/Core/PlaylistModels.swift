import Foundation

public struct AudioTrack: Codable, Hashable, Identifiable, Sendable {
    public let uri: String
    public let name: String
    public let source: String

    public var id: String { uri }

    public init(uri: String, name: String, source: String = "") {
        self.uri = uri
        self.name = name
        self.source = source
    }
}

public struct NamedPlaylist: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public var name: String
    public var tracks: [AudioTrack]

    public init(id: String, name: String, tracks: [AudioTrack] = []) {
        self.id = id
        self.name = name
        self.tracks = tracks
    }
}

public enum NamedPlaylistSerializer {
    public static func encode(_ playlists: [NamedPlaylist]) -> String {
        var lines: [String] = []
        for pl in playlists {
            lines.append("P\t\(PlaylistSerializer.formUrlEncode(pl.id))\t\(PlaylistSerializer.formUrlEncode(pl.name))")
            for track in pl.tracks {
                let u = PlaylistSerializer.formUrlEncode(track.uri)
                let n = PlaylistSerializer.formUrlEncode(track.name)
                let s = track.source.trimmingCharacters(in: .whitespacesAndNewlines)
                if s.isEmpty {
                    lines.append("T\t\(u)\t\(n)")
                } else {
                    lines.append("T\t\(u)\t\(n)\t\(PlaylistSerializer.formUrlEncode(s))")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func decode(_ raw: String) -> [NamedPlaylist] {
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }
        var result: [NamedPlaylist] = []
        var currentId: String?
        var currentName = ""
        var currentTracks: [AudioTrack] = []

        func flush() {
            guard let id = currentId else { return }
            result.append(NamedPlaylist(id: id, name: currentName, tracks: currentTracks))
            currentId = nil
            currentName = ""
            currentTracks = []
        }

        for lineSub in raw.split(whereSeparator: \.isNewline) {
            let line = String(lineSub)
            if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard let kind = parts.first else { continue }
            if kind == "P" {
                flush()
                if parts.count >= 3 && !parts[1].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    currentId = PlaylistSerializer.formUrlDecode(parts[1])
                    let decodedName = PlaylistSerializer.formUrlDecode(parts[2]).trimmingCharacters(in: .whitespacesAndNewlines)
                    currentName = decodedName.isEmpty ? "Playlist" : decodedName
                }
            } else if kind == "T" {
                if currentId != nil && parts.count >= 2 && !parts[1].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let uri = PlaylistSerializer.formUrlDecode(parts[1])
                    let name = parts.count >= 3 ? PlaylistSerializer.formUrlDecode(parts[2]) : "Local Track"
                    let source = parts.count >= 4 ? PlaylistSerializer.formUrlDecode(parts[3]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
                    currentTracks.append(AudioTrack(uri: uri, name: name, source: source))
                }
            }
        }
        flush()
        return result
    }
}

public enum PlaylistSerializer {
    private static let formUnreserved: Set<UInt8> = {
        var set = Set<UInt8>()
        for b in UInt8(ascii: "A")...UInt8(ascii: "Z") { set.insert(b) }
        for b in UInt8(ascii: "a")...UInt8(ascii: "z") { set.insert(b) }
        for b in UInt8(ascii: "0")...UInt8(ascii: "9") { set.insert(b) }
        set.insert(UInt8(ascii: "."))
        set.insert(UInt8(ascii: "-"))
        set.insert(UInt8(ascii: "*"))
        set.insert(UInt8(ascii: "_"))
        return set
    }()

    public static func formUrlEncode(_ value: String) -> String {
        var out = String()
        out.reserveCapacity(value.utf8.count)
        for byte in value.utf8 {
            if byte == UInt8(ascii: " ") {
                out.append("+")
            } else if formUnreserved.contains(byte) {
                out.append(Character(UnicodeScalar(byte)))
            } else {
                out.append(String(format: "%%%02X", byte))
            }
        }
        return out
    }

    public static func formUrlDecode(_ value: String) -> String {
        let withSpaces = value.replacingOccurrences(of: "+", with: " ")
        return withSpaces.removingPercentEncoding ?? value
    }

    public static func encode(_ tracks: [AudioTrack]) -> String {
        tracks.map { track in
            let u = formUrlEncode(track.uri)
            let n = formUrlEncode(track.name)
            let s = track.source.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty {
                return "\(u)\t\(n)"
            } else {
                return "\(u)\t\(n)\t\(formUrlEncode(s))"
            }
        }.joined(separator: "\n")
    }

    public static func decode(_ raw: String) -> [AudioTrack] {
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return []
        }
        return raw
            .split(whereSeparator: \.isNewline)
            .compactMap { lineSub -> AudioTrack? in
                let line = String(lineSub)
                if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return nil
                }
                let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
                    .map(String.init)
                if parts.isEmpty || parts[0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return nil
                }
                let uri = formUrlDecode(parts[0])
                let name = parts.count > 1 ? formUrlDecode(parts[1]) : "Local Track"
                let source: String
                if parts.count > 2 && !parts[2].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    source = formUrlDecode(parts[2]).trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    source = ""
                }
                return AudioTrack(uri: uri, name: name, source: source)
            }
    }
}

public enum PlaylistSourceResolver {
    public static func fromPlatform(_ platform: MediaPlatform) -> PlaylistSource {
        switch platform {
        case .youtube: return .youtube
        case .spotify: return .spotify
        case .tiktok: return .tiktok
        case .dailymotion: return .dailymotion
        case .facebook: return .facebook
        }
    }

    public static func parseSourceTag(_ raw: String?) -> PlaylistSource? {
        let normalized = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if normalized.isEmpty { return nil }
        return PlaylistSource(rawValue: normalized)
    }

    public static func resolve(_ track: AudioTrack) -> PlaylistSource {
        if let explicit = parseSourceTag(track.source) {
            return explicit
        }
        if let detected = UrlValidator.detectPlatform(track.uri) {
            return fromPlatform(detected)
        }
        return .local
    }
}

private struct SeededRandomGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed == 0 ? 0x9E3779B97F4A7C15 : seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

public final class PlaylistNavigator {
    public let trackCount: Int
    public let loop: Bool
    public let shuffle: Bool

    private var seededRng: SeededRandomGenerator?
    private var order: [Int] = []
    private var cursor: Int = 0

    public init(trackCount: Int, loop: Bool, shuffle: Bool, seed: UInt64? = nil) {
        self.trackCount = trackCount
        self.loop = loop
        self.shuffle = shuffle
        if let seed = seed {
            self.seededRng = SeededRandomGenerator(seed: seed)
        }
        self.order = buildOrder()
    }

    private func buildOrder() -> [Int] {
        guard trackCount > 0 else { return [] }
        var base = Array(0..<trackCount)
        if shuffle && base.count > 1 {
            if var rng = seededRng {
                base.shuffle(using: &rng)
                seededRng = rng
            } else {
                base.shuffle()
            }
        }
        return base
    }

    public func currentIndex() -> Int? {
        guard cursor >= 0 && cursor < order.count else { return nil }
        return order[cursor]
    }

    @discardableResult
    public func next() -> Int? {
        guard !order.isEmpty else { return nil }
        if cursor + 1 < order.count {
            cursor += 1
            return order[cursor]
        }
        if loop {
            if shuffle && order.count > 1 {
                order = buildOrder()
            }
            cursor = 0
            return order[cursor]
        }
        return nil
    }

    @discardableResult
    public func previous() -> Int? {
        guard !order.isEmpty else { return nil }
        if cursor > 0 {
            cursor -= 1
            return order[cursor]
        }
        if loop {
            cursor = order.count - 1
            return order[cursor]
        }
        return order[0]
    }

    @discardableResult
    public func selectTrackIndex(_ trackIndex: Int) -> Bool {
        guard trackIndex >= 0 && trackIndex < trackCount else { return false }
        guard let pos = order.firstIndex(of: trackIndex) else { return false }
        cursor = pos
        return true
    }

    public func moveTrack(from fromIndex: Int, to toIndex: Int) {
        guard fromIndex >= 0 && fromIndex < trackCount,
              toIndex >= 0 && toIndex < trackCount,
              fromIndex != toIndex else {
            return
        }
        func remap(_ idx: Int) -> Int {
            if idx == fromIndex { return toIndex }
            if fromIndex < toIndex && idx > fromIndex && idx <= toIndex { return idx - 1 }
            if toIndex < fromIndex && idx >= toIndex && idx < fromIndex { return idx + 1 }
            return idx
        }
        if shuffle {
            order = order.map(remap)
        } else {
            let currentTrack = currentIndex() ?? 0
            order = Array(0..<trackCount)
            cursor = min(max(remap(currentTrack), 0), max(order.count - 1, 0))
        }
    }

    public func reset() {
        order = buildOrder()
        cursor = 0
    }
}

public enum OfflineAudioPathResolver {
    public static func offlineAudioDirectory(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let dir = appSupport.appendingPathComponent("offline_audio", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    public static func importedAudioDirectory(fileManager: FileManager = .default) -> URL {
        let dir = offlineAudioDirectory(fileManager: fileManager)
            .appendingPathComponent("imported", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    /// Resolves a stored track URI to a playable `URL`, surviving iOS app container UUID rotations
    /// across reinstalls/AltStore updates by falling back to `Application Support/offline_audio/` lookup.
    public static func resolvePlayableURL(
        for uriString: String,
        offlineDir: URL? = nil,
        fileManager: FileManager = .default
    ) -> URL? {
        let trimmed = uriString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme != "file" {
            return url
        }

        let originalFileUrl: URL?
        if trimmed.lowercased().hasPrefix("file://") {
            originalFileUrl = URL(string: trimmed)
        } else {
            originalFileUrl = URL(fileURLWithPath: trimmed)
        }

        if let fileUrl = originalFileUrl, fileManager.fileExists(atPath: fileUrl.path) {
            return fileUrl
        }

        let baseOfflineDir = offlineDir ?? offlineAudioDirectory(fileManager: fileManager)
        let originalPath = originalFileUrl?.path ?? trimmed

        if let markerRange = originalPath.range(of: "/offline_audio/") {
            let relative = String(originalPath[markerRange.upperBound...])
            if !relative.isEmpty {
                let candidate = baseOfflineDir.appendingPathComponent(relative)
                if fileManager.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
        }

        let fileName = (originalFileUrl?.lastPathComponent ?? URL(fileURLWithPath: trimmed).lastPathComponent)
        guard !fileName.isEmpty && fileName != "/" else { return nil }

        let directCandidate = baseOfflineDir.appendingPathComponent(fileName)
        if fileManager.fileExists(atPath: directCandidate.path) {
            return directCandidate
        }

        let importedCandidate = baseOfflineDir
            .appendingPathComponent("imported", isDirectory: true)
            .appendingPathComponent(fileName)
        if fileManager.fileExists(atPath: importedCandidate.path) {
            return importedCandidate
        }

        return nil
    }
}
