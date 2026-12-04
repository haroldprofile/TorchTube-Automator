import Foundation

public struct AudioStreamCandidate: Equatable, Sendable {
    public let url: String
    public let mimeType: String
    public let bitrate: Int
    public let isProgressive: Bool
    public let contentLength: Int64?

    public init(
        url: String,
        mimeType: String,
        bitrate: Int,
        isProgressive: Bool = true,
        contentLength: Int64? = nil
    ) {
        self.url = url
        self.mimeType = mimeType
        self.bitrate = bitrate
        self.isProgressive = isProgressive
        self.contentLength = contentLength
    }

    public var formatSuffix: String {
        let lower = mimeType.lowercased()
        if lower == "m4a" || lower.contains("audio/mp4") || lower.contains("mp4a") {
            return "m4a"
        }
        if lower == "mp4" || lower.contains("video/mp4") {
            return "mp4"
        }
        if lower == "webm" || lower.contains("webm") {
            return "webm"
        }
        if lower == "opus" || lower.contains("opus") {
            return "opus"
        }
        if lower == "mp3" || lower.contains("audio/mpeg") {
            return "mp3"
        }
        if lower == "m3u8" || lower.contains("mpegurl") {
            return "m3u8"
        }
        return lower
    }

    public var isAVPlayerCompatibleAudio: Bool {
        guard !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let suffix = formatSuffix
        return suffix == "m4a" || suffix == "mp4" || suffix == "mp3"
    }
}

public struct ExtractedYouTubeAudio: Equatable, Sendable {
    public let videoId: String
    public let title: String
    public let author: String
    public let audioUrl: String
    public let mimeType: String
    public let durationSeconds: Int
    public let isHLS: Bool

    public init(
        videoId: String,
        title: String,
        author: String = "",
        audioUrl: String,
        mimeType: String,
        durationSeconds: Int = 0,
        isHLS: Bool = false
    ) {
        self.videoId = videoId
        self.title = title
        self.author = author
        self.audioUrl = audioUrl
        self.mimeType = mimeType
        self.durationSeconds = durationSeconds
        self.isHLS = isHLS
    }

    public var fileExtension: String {
        let lower = mimeType.lowercased()
        if lower.contains("video/mp4") || lower == "mp4" { return "mp4" }
        if lower.contains("mpeg") || lower == "mp3" { return "mp3" }
        if lower.contains("mpegurl") || isHLS { return "m3u8" }
        return "m4a"
    }
}

public struct YouTubePlaylistItem: Equatable, Sendable {
    public let videoId: String
    public let title: String
    public let url: String

    public init(videoId: String, title: String, url: String) {
        self.videoId = videoId
        self.title = title
        self.url = url
    }
}

public enum YouTubeExtractorError: LocalizedError, Equatable, Sendable {
    case invalidUrl
    case videoUnavailable(String)
    case noCompatibleStream(String)
    case httpError(Int)
    case cancelled
    case networkError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidUrl:
            return "Invalid YouTube URL."
        case .videoUnavailable(let reason):
            return reason.isEmpty ? "YouTube video is unavailable." : reason
        case .noCompatibleStream(let title):
            let suffix = title.isEmpty ? "" : " for \(title)"
            return "No AVPlayer-compatible audio stream found\(suffix)."
        case .httpError(let code):
            return "YouTube request failed with HTTP \(code)."
        case .cancelled:
            return "Download cancelled."
        case .networkError(let msg):
            return msg.isEmpty ? "YouTube network error." : msg
        }
    }
}

public enum YouTubeAudioExtractor {
    public static let maxPlaylistCacheItems = 20
    public static let defaultUserAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0"

    private static let playerEndpoint = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false")!
    private static let browseEndpoint = URL(string: "https://www.youtube.com/youtubei/v1/browse?prettyPrint=false")!

    private struct InnerTubeClientProfile {
        let name: String
        let version: String
        let clientIdHeader: String
        let userAgent: String
        let extraClientFields: [String: Any]
    }

    private static let playerProfiles: [InnerTubeClientProfile] = [
        InnerTubeClientProfile(
            name: "IOS",
            version: "19.29.1",
            clientIdHeader: "5",
            userAgent: "com.google.ios.youtube/19.29.1 (iPhone16,2; U; CPU iOS 17_5_1 like Mac OS X;)",
            extraClientFields: [
                "deviceMake": "Apple",
                "deviceModel": "iPhone16,2",
                "osName": "iPhone",
                "osVersion": "17.5.1.21F90",
                "hl": "en",
                "gl": "US"
            ]
        ),
        InnerTubeClientProfile(
            name: "ANDROID",
            version: "19.29.37",
            clientIdHeader: "3",
            userAgent: "com.google.android.youtube/19.29.37 (Linux; U; Android 14) gzip",
            extraClientFields: [
                "androidSdkVersion": 34,
                "hl": "en",
                "gl": "US"
            ]
        ),
        InnerTubeClientProfile(
            name: "TVHTML5",
            version: "7.20240724.13.00",
            clientIdHeader: "7",
            userAgent: "Mozilla/5.0 (SMART-TV; Linux; Tizen 6.5) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/94.0.4606.31 Safari/537.36",
            extraClientFields: [
                "hl": "en",
                "gl": "US"
            ]
        )
    ]

    /// Exact Android parity stream selector: prefers `m4a`/`mp4` over `webm`/`opus`, highest bitrate within tier.
    public static func pickBestAudioStream(_ candidates: [AudioStreamCandidate]) -> AudioStreamCandidate? {
        let valid = candidates.filter { !$0.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !valid.isEmpty else { return nil }

        let m4a = valid.filter {
            let fmt = $0.formatSuffix
            return fmt == "m4a" || fmt == "mp4"
        }.max { $0.bitrate < $1.bitrate }
        if let m4a = m4a { return m4a }

        let webm = valid.filter {
            let fmt = $0.formatSuffix
            return fmt == "webm" || fmt == "opus"
        }.max { $0.bitrate < $1.bitrate }
        if let webm = webm { return webm }

        return valid.max { $0.bitrate < $1.bitrate }
    }

    /// iOS AVPlayer-compatible progressive stream selector (strictly excludes `.webm` / `.opus`).
    public static func pickPlayableProgressiveStream(_ candidates: [AudioStreamCandidate]) -> AudioStreamCandidate? {
        let compatible = candidates.filter { $0.isProgressive && $0.isAVPlayerCompatibleAudio }
        guard !compatible.isEmpty else { return nil }

        let audioOnly = compatible.filter { $0.formatSuffix == "m4a" || $0.formatSuffix == "mp3" }
        if let bestAudioOnly = audioOnly.max(by: { $0.bitrate < $1.bitrate }) {
            return bestAudioOnly
        }
        return compatible.max(by: { $0.bitrate < $1.bitrate })
    }

    public static func sanitizeFileName(_ raw: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-")
        let mapped = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.map {
            allowed.contains($0) ? Character($0) : "_"
        })
        let trimmed = mapped.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        let capped = String(trimmed.prefix(48))
        return capped.isEmpty ? "yt_audio" : capped
    }

    public static func capPlaylistUrls(_ urls: [String], maxItems: Int = maxPlaylistCacheItems) -> [String] {
        guard maxItems > 0 else { return [] }
        var seen = Set<String>()
        var result: [String] = []
        for url in urls where !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if seen.insert(url).inserted {
                result.append(url)
                if result.count >= maxItems {
                    break
                }
            }
        }
        return result
    }

    public static func isYouTubePlaylistUrl(_ url: String) -> Bool {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UrlValidator.isValidYouTubeUrl(trimmed),
              let components = URLComponents(string: trimmed),
              let host = components.host?.lowercased(),
              host != "youtu.be" else {
            return false
        }
        var path = components.path.lowercased()
        while path.hasSuffix("/") { path.removeLast() }
        guard path == "/watch" || path == "/playlist" else { return false }
        guard let listId = components.queryItems?.first(where: { $0.name == "list" })?.value else {
            return false
        }
        return listId.count >= 10 && listId.allSatisfy { ch in
            ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_" || ch == "-")
        }
    }

    public static func extractPlaylistId(from url: String) -> String? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let listId = components.queryItems?.first(where: { $0.name == "list" })?.value,
              listId.count >= 10 else {
            return nil
        }
        return listId
    }

    public static func extractWatchVideoId(_ url: String) -> String? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UrlValidator.isValidYouTubeUrl(trimmed),
              let components = URLComponents(string: trimmed),
              let host = components.host?.lowercased() else {
            return nil
        }
        if host == "youtu.be" {
            let id = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return id.isEmpty ? nil : id
        }
        if let v = components.queryItems?.first(where: { $0.name == "v" })?.value,
           !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return v
        }
        let segments = components.path.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        if segments.count >= 2 && (segments[0] == "shorts" || segments[0] == "live" || segments[0] == "embed") {
            return segments[1]
        }
        return nil
    }

    public static func hasWatchVideoId(_ url: String) -> Bool {
        extractWatchVideoId(url) != nil
    }

    public static func extractAudio(
        for urlString: String,
        allowHLS: Bool = true,
        session: URLSession = .shared
    ) async throws -> ExtractedYouTubeAudio {
        try Task.checkCancellation()
        guard let videoId = extractWatchVideoId(urlString) else {
            throw YouTubeExtractorError.invalidUrl
        }

        var lastError: Error?
        for profile in playerProfiles {
            try Task.checkCancellation()
            do {
                let data = try await fetchInnerTubePlayer(videoId: videoId, profile: profile, session: session)
                let extracted = try parsePlayerResponse(data: data, fallbackVideoId: videoId, allowHLS: allowHLS)
                return extracted
            } catch let err as YouTubeExtractorError {
                lastError = err
                if case .cancelled = err { throw err }
            } catch is CancellationError {
                throw YouTubeExtractorError.cancelled
            } catch {
                lastError = error
            }
        }

        throw lastError ?? YouTubeExtractorError.videoUnavailable("Unable to resolve YouTube audio.")
    }

    public static func extractPlaylistItems(
        for urlString: String,
        maxItems: Int = maxPlaylistCacheItems,
        session: URLSession = .shared
    ) async throws -> [YouTubePlaylistItem] {
        try Task.checkCancellation()
        guard let playlistId = extractPlaylistId(from: urlString) else {
            throw YouTubeExtractorError.invalidUrl
        }
        let browseId = playlistId.hasPrefix("VL") ? playlistId : "VL\(playlistId)"
        let body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB",
                    "clientVersion": "2.20240724.00.00",
                    "hl": "en",
                    "gl": "US"
                ]
            ],
            "browseId": browseId
        ]
        var request = URLRequest(url: browseEndpoint, timeoutInterval: 25)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(defaultUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("1", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue("2.20240724.00.00", forHTTPHeaderField: "X-YouTube-Client-Version")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw YouTubeExtractorError.httpError(http.statusCode)
        }
        return parseBrowsePlaylistResponse(data: data, maxItems: maxItems)
    }

    public static func parsePlayerResponse(
        data: Data,
        fallbackVideoId: String,
        allowHLS: Bool = true
    ) throws -> ExtractedYouTubeAudio {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw YouTubeExtractorError.videoUnavailable("Invalid player JSON response.")
        }

        let playability = root["playabilityStatus"] as? [String: Any]
        let status = (playability?["status"] as? String ?? "").uppercased()
        let reason = playability?["reason"] as? String ?? ""

        let details = root["videoDetails"] as? [String: Any]
        let videoId = (details?["videoId"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackVideoId
        let title = (details?["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "YouTube Audio"
        let author = details?["author"] as? String ?? ""
        let durationSeconds = Int(details?["lengthSeconds"] as? String ?? "") ?? 0

        if !status.isEmpty && status != "OK" {
            throw YouTubeExtractorError.videoUnavailable(reason.isEmpty ? "Video status: \(status)" : reason)
        }

        let streamingData = root["streamingData"] as? [String: Any]
        var audioCandidates: [AudioStreamCandidate] = []
        var muxedCandidates: [AudioStreamCandidate] = []

        if let adaptive = streamingData?["adaptiveFormats"] as? [[String: Any]] {
            for item in adaptive {
                guard let url = item["url"] as? String, !url.isEmpty else { continue }
                let mimeType = item["mimeType"] as? String ?? ""
                guard mimeType.lowercased().hasPrefix("audio/") else { continue }
                let bitrate = (item["averageBitrate"] as? Int) ?? (item["bitrate"] as? Int) ?? 0
                let contentLength = (item["contentLength"] as? String).flatMap(Int64.init)
                audioCandidates.append(
                    AudioStreamCandidate(
                        url: url,
                        mimeType: mimeType,
                        bitrate: bitrate,
                        isProgressive: true,
                        contentLength: contentLength
                    )
                )
            }
        }

        if let formats = streamingData?["formats"] as? [[String: Any]] {
            for item in formats {
                guard let url = item["url"] as? String, !url.isEmpty else { continue }
                let mimeType = item["mimeType"] as? String ?? "video/mp4"
                let bitrate = (item["bitrate"] as? Int) ?? 0
                let contentLength = (item["contentLength"] as? String).flatMap(Int64.init)
                muxedCandidates.append(
                    AudioStreamCandidate(
                        url: url,
                        mimeType: mimeType,
                        bitrate: bitrate,
                        isProgressive: true,
                        contentLength: contentLength
                    )
                )
            }
        }

        if let best = pickPlayableProgressiveStream(audioCandidates) ?? pickPlayableProgressiveStream(muxedCandidates) {
            return ExtractedYouTubeAudio(
                videoId: videoId,
                title: title,
                author: author,
                audioUrl: best.url,
                mimeType: best.mimeType,
                durationSeconds: durationSeconds,
                isHLS: false
            )
        }

        if allowHLS, let hlsUrl = streamingData?["hlsManifestUrl"] as? String, !hlsUrl.isEmpty {
            return ExtractedYouTubeAudio(
                videoId: videoId,
                title: title,
                author: author,
                audioUrl: hlsUrl,
                mimeType: "application/x-mpegURL",
                durationSeconds: durationSeconds,
                isHLS: true
            )
        }

        throw YouTubeExtractorError.noCompatibleStream(title)
    }

    public static func parseBrowsePlaylistResponse(
        data: Data,
        maxItems: Int = maxPlaylistCacheItems
    ) -> [YouTubePlaylistItem] {
        guard maxItems > 0,
              let root = try? JSONSerialization.jsonObject(with: data) else {
            return []
        }
        var items: [YouTubePlaylistItem] = []
        var seen = Set<String>()
        collectPlaylistItems(in: root, maxItems: maxItems, seen: &seen, into: &items)
        return items
    }

    private static func collectPlaylistItems(
        in node: Any,
        maxItems: Int,
        seen: inout Set<String>,
        into items: inout [YouTubePlaylistItem]
    ) {
        if items.count >= maxItems { return }
        if let dict = node as? [String: Any] {
            for key in ["playlistVideoRenderer", "playlistPanelVideoRenderer"] {
                if let renderer = dict[key] as? [String: Any],
                   let videoId = renderer["videoId"] as? String,
                   !videoId.isEmpty,
                   seen.insert(videoId).inserted {
                    let title = extractText(from: renderer["title"]) ?? "YouTube Track"
                    let watchUrl = "https://www.youtube.com/watch?v=\(videoId)"
                    items.append(YouTubePlaylistItem(videoId: videoId, title: title, url: watchUrl))
                    if items.count >= maxItems { return }
                }
            }
            for value in dict.values {
                collectPlaylistItems(in: value, maxItems: maxItems, seen: &seen, into: &items)
                if items.count >= maxItems { return }
            }
        } else if let array = node as? [Any] {
            for element in array {
                collectPlaylistItems(in: element, maxItems: maxItems, seen: &seen, into: &items)
                if items.count >= maxItems { return }
            }
        }
    }

    private static func extractText(from node: Any?) -> String? {
        guard let dict = node as? [String: Any] else { return nil }
        if let simple = dict["simpleText"] as? String, !simple.isEmpty {
            return simple
        }
        if let runs = dict["runs"] as? [[String: Any]] {
            let joined = runs.compactMap { $0["text"] as? String }.joined()
            return joined.isEmpty ? nil : joined
        }
        return nil
    }

    private static func fetchInnerTubePlayer(
        videoId: String,
        profile: InnerTubeClientProfile,
        session: URLSession
    ) async throws -> Data {
        var clientDict: [String: Any] = [
            "clientName": profile.name,
            "clientVersion": profile.version
        ]
        for (k, v) in profile.extraClientFields {
            clientDict[k] = v
        }
        let payload: [String: Any] = [
            "context": ["client": clientDict],
            "videoId": videoId,
            "contentCheckOk": true,
            "racyCheckOk": true
        ]
        var request = URLRequest(url: playerEndpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(profile.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(profile.clientIdHeader, forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(profile.version, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw YouTubeExtractorError.httpError(http.statusCode)
        }
        return data
    }

    // MARK: - Offline Cache Management

    public static func findCachedTrackFile(
        videoId: String,
        in directory: URL? = nil,
        fileManager: FileManager = .default
    ) -> URL? {
        let dir = directory ?? OfflineAudioPathResolver.offlineAudioDirectory(fileManager: fileManager)
        let safeId = sanitizeFileName(videoId)
        for ext in ["m4a", "mp4", "mp3"] {
            let candidate = dir.appendingPathComponent("\(safeId).\(ext)")
            if fileManager.fileExists(atPath: candidate.path),
               let attrs = try? fileManager.attributesOfItem(atPath: candidate.path),
               let size = attrs[.size] as? NSNumber,
               size.int64Value > 0 {
                return candidate
            }
        }
        return nil
    }

    public static func cacheTrackOffline(
        extracted: ExtractedYouTubeAudio,
        in directory: URL? = nil,
        headers: [String: String] = [:],
        session: URLSession = .shared,
        isCancelled: @escaping @Sendable () -> Bool = { false },
        fileManager: FileManager = .default
    ) async throws -> AudioTrack {
        if extracted.isHLS || extracted.fileExtension == "m3u8" {
            throw YouTubeExtractorError.noCompatibleStream(extracted.title)
        }
        return try await downloadToOfflineCache(
            id: extracted.videoId,
            title: extracted.title,
            streamUrl: extracted.audioUrl,
            fileExtension: extracted.fileExtension,
            sourceTag: PlaylistSource.youtube.rawValue,
            headers: headers,
            directory: directory,
            session: session,
            isCancelled: isCancelled,
            fileManager: fileManager
        )
    }

    public static func downloadToOfflineCache(
        id: String,
        title: String,
        streamUrl: String,
        fileExtension: String,
        sourceTag: String,
        headers: [String: String] = [:],
        directory: URL? = nil,
        session: URLSession = .shared,
        isCancelled: @escaping @Sendable () -> Bool = { false },
        fileManager: FileManager = .default
    ) async throws -> AudioTrack {
        if isCancelled() || Task.isCancelled {
            throw YouTubeExtractorError.cancelled
        }
        let dir = directory ?? OfflineAudioPathResolver.offlineAudioDirectory(fileManager: fileManager)
        if !fileManager.fileExists(atPath: dir.path) {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let safeId = sanitizeFileName(id)
        let ext = sanitizeFileName(fileExtension).lowercased()
        let finalFile = dir.appendingPathComponent("\(safeId).\(ext)")
        if fileManager.fileExists(atPath: finalFile.path),
           let attrs = try? fileManager.attributesOfItem(atPath: finalFile.path),
           let size = attrs[.size] as? NSNumber,
           size.int64Value > 0 {
            return AudioTrack(uri: finalFile.absoluteString, name: title, source: sourceTag)
        }

        guard let url = URL(string: streamUrl) else {
            throw YouTubeExtractorError.invalidUrl
        }

        let tempFile = dir.appendingPathComponent("\(safeId).\(ext).tmp")
        if fileManager.fileExists(atPath: tempFile.path) {
            try? fileManager.removeItem(at: tempFile)
        }

        defer {
            if fileManager.fileExists(atPath: tempFile.path) {
                try? fileManager.removeItem(at: tempFile)
            }
        }

        var request = URLRequest(url: url, timeoutInterval: 60)
        var hasUserAgent = false
        for (k, v) in headers where !k.isEmpty && !v.isEmpty {
            if k.lowercased() == "user-agent" { hasUserAgent = true }
            request.setValue(v, forHTTPHeaderField: k)
        }
        if !hasUserAgent {
            request.setValue(defaultUserAgent, forHTTPHeaderField: "User-Agent")
        }

        let (data, response) = try await session.data(for: request)
        if isCancelled() || Task.isCancelled {
            throw YouTubeExtractorError.cancelled
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw YouTubeExtractorError.httpError(http.statusCode)
        }
        guard !data.isEmpty else {
            throw YouTubeExtractorError.networkError("Empty download body.")
        }

        try data.write(to: tempFile, options: .atomic)
        if isCancelled() || Task.isCancelled {
            throw YouTubeExtractorError.cancelled
        }
        if fileManager.fileExists(atPath: finalFile.path) {
            try fileManager.removeItem(at: finalFile)
        }
        try fileManager.moveItem(at: tempFile, to: finalFile)
        return AudioTrack(uri: finalFile.absoluteString, name: title, source: sourceTag)
    }

    public static func deleteIfPrivateCacheFile(
        uriString: String,
        in directory: URL? = nil,
        fileManager: FileManager = .default
    ) {
        let trimmed = uriString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("file:/"),
              let url = URL(string: trimmed) else {
            return
        }
        let cacheDir = (directory ?? OfflineAudioPathResolver.offlineAudioDirectory(fileManager: fileManager))
            .standardizedFileURL
            .resolvingSymlinksInPath()
        let target = url.standardizedFileURL.resolvingSymlinksInPath()
        let cachePath = cacheDir.path.hasSuffix("/") ? cacheDir.path : cacheDir.path + "/"
        guard target.path.hasPrefix(cachePath),
              target.path != cacheDir.path,
              fileManager.fileExists(atPath: target.path) else {
            return
        }
        try? fileManager.removeItem(at: target)
    }
}
