import Foundation

public enum UrlValidator {
    private static let allowedYouTubeHosts: Set<String> = [
        "youtube.com",
        "www.youtube.com",
        "m.youtube.com",
        "music.youtube.com",
        "youtu.be"
    ]

    private static let spotifyHosts: Set<String> = [
        "open.spotify.com",
        "play.spotify.com",
        "spotify.link"
    ]

    private static let tiktokHosts: Set<String> = [
        "tiktok.com",
        "www.tiktok.com",
        "m.tiktok.com",
        "vm.tiktok.com",
        "vt.tiktok.com"
    ]

    private static let dailymotionHosts: Set<String> = [
        "dailymotion.com",
        "www.dailymotion.com",
        "m.dailymotion.com",
        "geo.dailymotion.com",
        "dai.ly"
    ]

    private static let facebookHosts: Set<String> = [
        "facebook.com",
        "www.facebook.com",
        "m.facebook.com",
        "mbasic.facebook.com",
        "web.facebook.com",
        "touch.facebook.com",
        "fb.watch",
        "www.fb.watch"
    ]

    private static let tiktokNonVideoPaths: Set<String> = [
        "login",
        "signup",
        "explore",
        "about",
        "privacy",
        "terms",
        "settings",
        "search",
        "tag",
        "discover"
    ]

    private static let facebookBlockedFirstSegments: Set<String> = [
        "login",
        "login.php",
        "help",
        "checkpoint",
        "share.php"
    ]

    private static let trackingParams: Set<String> = [
        "utm_source",
        "utm_medium",
        "utm_campaign",
        "utm_term",
        "utm_content",
        "fbclid",
        "tt_from",
        "sender_device",
        "is_from_webapp",
        "is_copy_url",
        "_r",
        "si",
        "mibextid"
    ]

    public static func detectPlatform(_ raw: String) -> MediaPlatform? {
        if isValidYouTubeUrl(raw) { return .youtube }
        if isSpotifyUrl(raw) { return .spotify }
        if isTikTokUrl(raw) { return .tiktok }
        if isDailymotionUrl(raw) { return .dailymotion }
        if isFacebookUrl(raw) { return .facebook }
        return nil
    }

    public static func isValidMediaUrl(_ raw: String) -> Bool {
        detectPlatform(raw) != nil
    }

    public static func isValid(_ raw: String) -> Bool {
        isValidMediaUrl(raw)
    }

    public static func normalizeShareUrl(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased().hasPrefix("spotify:") {
            return trimmed
        }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme,
              scheme.lowercased() == "http" || scheme.lowercased() == "https" else {
            return trimmed
        }
        guard let rawQuery = components.percentEncodedQuery,
              !rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return trimmed
        }

        let keptPairs = rawQuery.split(separator: "&", omittingEmptySubsequences: false).compactMap { pairSub -> String? in
            let pair = String(pairSub)
            if pair.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return nil
            }
            let key = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                .first?
                .lowercased() ?? ""
            return trackingParams.contains(key) ? nil : pair
        }

        guard let host = components.percentEncodedHost, !host.isEmpty else {
            return trimmed
        }

        var authority = ""
        if let user = components.percentEncodedUser {
            authority += user
            if let password = components.percentEncodedPassword {
                authority += ":\(password)"
            }
            authority += "@"
        }
        authority += host
        if let port = components.port {
            authority += ":\(port)"
        }

        var result = "\(scheme)://\(authority)\(components.percentEncodedPath)"
        if !keptPairs.isEmpty {
            result += "?\(keptPairs.joined(separator: "&"))"
        }
        if let fragment = components.percentEncodedFragment {
            result += "#\(fragment)"
        }
        return result
    }

    public static func isSpotifyUrl(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return false }
        if trimmed.lowercased().hasPrefix("spotify:") {
            let rest = String(trimmed.dropFirst("spotify:".count))
            let segments = rest.split(separator: ":", omittingEmptySubsequences: false)
            return segments.count >= 2 &&
                !String(segments[0]).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                !String(segments[1]).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard let components = parseHttpComponents(trimmed),
              let host = components.host?.lowercased(),
              spotifyHosts.contains(host) else {
            return false
        }
        return !components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).isEmpty
    }

    public static func isValidYouTubeUrl(_ raw: String) -> Bool {
        guard let components = parseHttpComponents(raw),
              let host = components.host?.lowercased(),
              allowedYouTubeHosts.contains(host) else {
            return false
        }
        let path = components.path
        let query = components.query ?? ""
        if host == "youtu.be" {
            return !path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).isEmpty
        }
        let hasWatchId = hasNonBlankQueryParam(query, key: "v")
        let hasPlaylistId = query.split(separator: "&").contains { part in
            part.hasPrefix("list=") && part.count > 5
        }
        let hasPathTarget = !path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).isEmpty && path != "/"
        return hasWatchId || hasPlaylistId || hasPathTarget
    }

    public static func isTikTokUrl(_ raw: String) -> Bool {
        guard let components = parseHttpComponents(raw),
              let host = components.host?.lowercased(),
              tiktokHosts.contains(host) else {
            return false
        }
        let segments = components.path
            .split(separator: "/")
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if segments.isEmpty { return false }

        if host == "vm.tiktok.com" || host == "vt.tiktok.com" {
            return !segments[0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        let first = segments[0].lowercased()
        if tiktokNonVideoPaths.contains(first) {
            return false
        }
        if first == "t" || first == "v" || first == "embed" {
            return segments.count >= 2
        }
        return true
    }

    public static func isDailymotionUrl(_ raw: String) -> Bool {
        guard let components = parseHttpComponents(raw),
              let host = components.host?.lowercased(),
              dailymotionHosts.contains(host) else {
            return false
        }
        let segments = components.path
            .split(separator: "/")
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if segments.isEmpty { return false }

        if host == "dai.ly" {
            return !segments[0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        switch segments[0] {
        case "video":
            return segments.count >= 2
        case "embed":
            return segments.count >= 3 && segments[1] == "video"
        case "playlist":
            return segments.count >= 2
        default:
            return segments.count >= 2
        }
    }

    public static func isFacebookUrl(_ raw: String) -> Bool {
        guard let components = parseHttpComponents(raw),
              let host = components.host?.lowercased(),
              facebookHosts.contains(host) else {
            return false
        }
        let segments = components.path
            .split(separator: "/")
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let query = components.query ?? ""

        if host == "fb.watch" || host == "www.fb.watch" {
            return !segments.isEmpty
        }

        let firstSeg = segments.first?.lowercased() ?? ""
        if facebookBlockedFirstSegments.contains(firstSeg) {
            return false
        }

        if hasNonBlankQueryParam(query, key: "v") || hasNonBlankQueryParam(query, key: "story_fbid") {
            return true
        }

        if segments.isEmpty { return false }
        switch firstSeg {
        case "watch", "reel", "reels", "videos":
            return segments.count >= 2
        case "share":
            if segments.count < 2 {
                return false
            }
            let sub = segments[1].lowercased()
            if sub == "r" || sub == "v" || sub == "p" {
                return segments.count >= 3
            }
            return true
        default:
            if let mediaMarkerIdx = segments.firstIndex(where: { seg in
                let lower = seg.lowercased()
                return lower == "videos" || lower == "reel" || lower == "posts" || lower == "live"
            }) {
                return mediaMarkerIdx < segments.count - 1
            }
            return false
        }
    }

    private static func parseHttpComponents(_ raw: String) -> URLComponents? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty else {
            return nil
        }
        return components
    }

    private static func hasNonBlankQueryParam(_ query: String, key: String) -> Bool {
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        let prefix = "\(key)="
        return query.split(separator: "&").contains { part in
            part.hasPrefix(prefix) && part.count > prefix.count
        }
    }
}
