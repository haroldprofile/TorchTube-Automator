import Foundation

public enum PlaybackRouteType: String, CaseIterable, Equatable, Sendable {
    case localPlaylist
    case youtubeAudio
    case socialAudio
    case externalApp
    case inAppWeb
}

public struct PlaybackRoute: Equatable, Sendable {
    public let type: PlaybackRouteType
    public let platform: MediaPlatform?
    public let url: URL?
    public let normalizedUrl: String
    public let appSchemeUrls: [URL]
    public let webFallbackUrl: URL?

    public init(
        type: PlaybackRouteType,
        platform: MediaPlatform?,
        url: URL?,
        normalizedUrl: String,
        appSchemeUrls: [URL] = [],
        webFallbackUrl: URL? = nil
    ) {
        self.type = type
        self.platform = platform
        self.url = url
        self.normalizedUrl = normalizedUrl
        self.appSchemeUrls = appSchemeUrls
        self.webFallbackUrl = webFallbackUrl
    }
}

public enum MediaPlaybackRouter {
    public static func signInUrlFor(platform: MediaPlatform) -> String {
        switch platform {
        case .youtube:
            return "https://accounts.google.com/ServiceLogin?service=youtube"
        case .spotify:
            return "https://accounts.spotify.com/login"
        case .tiktok:
            return "https://www.tiktok.com/login"
        case .dailymotion:
            return "https://www.dailymotion.com/signin"
        case .facebook:
            return "https://m.facebook.com/login/"
        }
    }

    public static func supportsOfflineCache(platform: MediaPlatform) -> Bool {
        platform != .spotify
    }

    public static func supportsInAppSignIn(platform: MediaPlatform) -> Bool {
        platform == .tiktok || platform == .dailymotion || platform == .facebook
    }

    public static func appSchemeUrls(for platform: MediaPlatform, normalizedUrl: String) -> [URL] {
        let trimmed = normalizedUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidates: [String] = []

        switch platform {
        case .youtube:
            if let videoId = extractYouTubeVideoId(from: trimmed) {
                candidates.append("youtube://watch?v=\(videoId)")
            }
            if let stripped = stripHttpScheme(trimmed) {
                candidates.append("youtube://\(stripped)")
            }
            candidates.append("youtube://")

        case .spotify:
            if trimmed.lowercased().hasPrefix("spotify:") {
                candidates.append(trimmed)
                let rest = String(trimmed.dropFirst("spotify:".count))
                let parts = rest.split(separator: ":").map(String.init)
                if parts.count >= 2 {
                    candidates.append("spotify://\(parts[0])/\(parts[1])")
                }
            } else if let components = URLComponents(string: trimmed) {
                let path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                if !path.isEmpty {
                    candidates.append("spotify://\(path)")
                }
            }
            candidates.append("spotify://")

        case .tiktok:
            if let videoId = extractTikTokVideoId(from: trimmed) {
                candidates.append("snssdk1233://aweme/detail/\(videoId)")
                candidates.append("tiktok://video/\(videoId)")
            }
            if let stripped = stripHttpScheme(trimmed) {
                candidates.append("snssdk1233://\(stripped)")
                candidates.append("tiktok://\(stripped)")
            }
            candidates.append("snssdk1233://")
            candidates.append("tiktok://")

        case .dailymotion:
            if let videoId = extractDailymotionVideoId(from: trimmed) {
                candidates.append("dailymotion://video/\(videoId)")
            }
            if let stripped = stripHttpScheme(trimmed) {
                candidates.append("dailymotion://\(stripped)")
            }
            candidates.append("dailymotion://")

        case .facebook:
            if let videoId = extractFacebookVideoId(from: trimmed) {
                candidates.append("fb://video/\(videoId)")
            }
            if let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed), !encoded.isEmpty {
                candidates.append("fb://facewebmodal/f?href=\(encoded)")
            }
            candidates.append("fb://")
        }

        var seen = Set<String>()
        var urls: [URL] = []
        for raw in candidates {
            if seen.insert(raw).inserted, let url = URL(string: raw) {
                urls.append(url)
            }
        }
        return urls
    }

    public static func webFallbackUrl(for platform: MediaPlatform, normalizedUrl: String) -> URL? {
        let trimmed = normalizedUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if platform == .spotify && trimmed.lowercased().hasPrefix("spotify:") {
            let parts = trimmed.dropFirst("spotify:".count).split(separator: ":").map(String.init)
            if parts.count >= 2 {
                return URL(string: "https://open.spotify.com/\(parts[0])/\(parts[1])")
            }
            return URL(string: "https://open.spotify.com/")
        }
        return URL(string: trimmed)
    }

    public static func decidePlaybackRoute(
        platform: MediaPlatform,
        audioOnlyMode: Bool,
        hasSessionCookie: Bool,
        hasInstalledApp: Bool
    ) -> PlaybackRouteType {
        switch platform {
        case .spotify:
            return .externalApp
        case .youtube:
            return audioOnlyMode ? .youtubeAudio : .externalApp
        case .tiktok, .dailymotion, .facebook:
            if audioOnlyMode {
                return .socialAudio
            }
            if hasSessionCookie {
                return .inAppWeb
            }
            if hasInstalledApp {
                return .externalApp
            }
            return .inAppWeb
        }
    }

    public static func planRoute(
        rawUrl: String,
        audioOnlyMode: Bool = false,
        hasSessionCookie: Bool = false,
        preferLocalPlaylist: Bool = false,
        hasLocalPlaylist: Bool = false,
        isAppInstalled: (URL) -> Bool = { _ in false }
    ) -> PlaybackRoute? {
        if preferLocalPlaylist && hasLocalPlaylist {
            return PlaybackRoute(
                type: .localPlaylist,
                platform: nil,
                url: nil,
                normalizedUrl: "",
                appSchemeUrls: [],
                webFallbackUrl: nil
            )
        }

        guard let platform = UrlValidator.detectPlatform(rawUrl) else {
            return nil
        }

        let normalized = UrlValidator.normalizeShareUrl(rawUrl)
        let schemes = appSchemeUrls(for: platform, normalizedUrl: normalized)
        let hasApp = schemes.contains(where: isAppInstalled)
        let routeType = decidePlaybackRoute(
            platform: platform,
            audioOnlyMode: audioOnlyMode,
            hasSessionCookie: hasSessionCookie,
            hasInstalledApp: hasApp
        )
        let fallback = webFallbackUrl(for: platform, normalizedUrl: normalized)
        let primaryUrl = URL(string: normalized) ?? fallback

        return PlaybackRoute(
            type: routeType,
            platform: platform,
            url: primaryUrl,
            normalizedUrl: normalized,
            appSchemeUrls: schemes,
            webFallbackUrl: fallback
        )
    }

    private static func stripHttpScheme(_ raw: String) -> String? {
        let lower = raw.lowercased()
        if lower.hasPrefix("https://") {
            return String(raw.dropFirst("https://".count))
        }
        if lower.hasPrefix("http://") {
            return String(raw.dropFirst("http://".count))
        }
        return nil
    }

    private static func extractYouTubeVideoId(from raw: String) -> String? {
        guard let components = URLComponents(string: raw),
              let host = components.host?.lowercased() else {
            return nil
        }
        if host == "youtu.be" {
            let trimmed = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return trimmed.isEmpty ? nil : trimmed
        }
        if let v = components.queryItems?.first(where: { $0.name == "v" })?.value, !v.isEmpty {
            return v
        }
        let segments = components.path.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        if segments.count >= 2 && (segments[0] == "shorts" || segments[0] == "live" || segments[0] == "embed") {
            return segments[1]
        }
        return nil
    }

    private static func extractTikTokVideoId(from raw: String) -> String? {
        let pattern = #"/(?:video|v)/(\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
        guard let match = regex.firstMatch(in: raw, range: range),
              match.numberOfRanges > 1,
              let groupRange = Range(match.range(at: 1), in: raw) else {
            return nil
        }
        return String(raw[groupRange])
    }

    private static func extractDailymotionVideoId(from raw: String) -> String? {
        guard let components = URLComponents(string: raw),
              let host = components.host?.lowercased() else {
            return nil
        }
        let segments = components.path.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        guard !segments.isEmpty else { return nil }
        let rawSegment: String?
        if host == "dai.ly" {
            rawSegment = segments[0]
        } else if segments[0] == "video" && segments.count >= 2 {
            rawSegment = segments[1]
        } else if segments[0] == "embed" && segments.count >= 3 && segments[1] == "video" {
            rawSegment = segments[2]
        } else {
            rawSegment = nil
        }
        guard let segment = rawSegment else { return nil }
        let cleaned = segment.split(separator: "_", maxSplits: 1).first.map(String.init) ?? segment
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func extractFacebookVideoId(from raw: String) -> String? {
        if let components = URLComponents(string: raw),
           let items = components.queryItems {
            for key in ["v", "story_fbid"] {
                if let value = items.first(where: { $0.name == key })?.value, !value.isEmpty {
                    return value
                }
            }
        }
        let pattern = #"/(?:videos|reel|reels)/(\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
        guard let match = regex.firstMatch(in: raw, range: range),
              match.numberOfRanges > 1,
              let groupRange = Range(match.range(at: 1), in: raw) else {
            return nil
        }
        return String(raw[groupRange])
    }
}
