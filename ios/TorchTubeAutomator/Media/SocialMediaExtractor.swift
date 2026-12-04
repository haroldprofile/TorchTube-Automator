import Foundation
import WebKit

public final class CookieSnapshotStore: @unchecked Sendable {
    public static let shared = CookieSnapshotStore()

    private let lock = NSLock()
    private var cookies: [HTTPCookie] = []
    private var rawOriginCookies: [String: [String: String]] = [:]

    public init() {}

    public func update(cookies newCookies: [HTTPCookie]) {
        lock.lock()
        cookies = newCookies
        lock.unlock()
    }

    public func setCookieHeader(_ header: String, forOrigin origin: String) {
        let parsed = Self.parseCookiePairs(header)
        guard !parsed.isEmpty else { return }
        let normalizedOrigin = Self.originKey(for: origin)
        lock.lock()
        var existing = rawOriginCookies[normalizedOrigin] ?? [:]
        for (k, v) in parsed {
            existing[k] = v
        }
        rawOriginCookies[normalizedOrigin] = existing
        lock.unlock()
    }

    public func clear() {
        lock.lock()
        cookies.removeAll()
        rawOriginCookies.removeAll()
        lock.unlock()
    }

    public func cookieHeader(for urlString: String) -> String? {
        guard let url = URL(string: urlString),
              let host = url.host?.lowercased() else {
            return nil
        }
        let path = url.path.isEmpty ? "/" : url.path
        let isSecure = url.scheme?.lowercased() == "https"
        let now = Date()

        lock.lock()
        let snapshot = cookies
        let rawMap = rawOriginCookies
        lock.unlock()

        var pairs: [String: String] = [:]
        var orderedKeys: [String] = []

        for cookie in snapshot {
            if let expires = cookie.expiresDate, expires < now {
                continue
            }
            if cookie.isSecure && !isSecure {
                continue
            }
            if !Self.domainMatches(cookieDomain: cookie.domain, host: host) {
                continue
            }
            if !path.hasPrefix(cookie.path.isEmpty ? "/" : cookie.path) {
                continue
            }
            if pairs[cookie.name] == nil {
                orderedKeys.append(cookie.name)
            }
            pairs[cookie.name] = cookie.value
        }

        let originKey = Self.originKey(for: urlString)
        if let rawPairs = rawMap[originKey] {
            for (k, v) in rawPairs {
                if pairs[k] == nil {
                    orderedKeys.append(k)
                }
                pairs[k] = v
            }
        }

        guard !orderedKeys.isEmpty else { return nil }
        return orderedKeys.compactMap { key in
            guard let val = pairs[key] else { return nil }
            return "\(key)=\(val)"
        }.joined(separator: "; ")
    }

    public func hasSessionCookie(for urlString: String) -> Bool {
        let platform = UrlValidator.detectPlatform(urlString)
        return !SocialMediaExtractor.collectCookies(
            for: urlString,
            platform: platform,
            cookieProvider: { [weak self] target in self?.cookieHeader(for: target) }
        ).isEmpty
    }

    public func hasPlatformSessionCookie(for platform: MediaPlatform) -> Bool {
        let origins = SocialMediaExtractor.platformCookieOrigins(for: platform)
        return origins.contains { origin in
            guard let header = cookieHeader(for: origin) else { return false }
            return !header.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    @MainActor
    public func syncFromWKCookieStore(
        _ cookieStore: WKHTTPCookieStore = WKWebsiteDataStore.default().httpCookieStore
    ) async {
        let fetched: [HTTPCookie] = await withCheckedContinuation { continuation in
            cookieStore.getAllCookies { cookies in
                continuation.resume(returning: cookies)
            }
        }
        update(cookies: fetched)
    }

    @MainActor
    public func clearWKSession(
        dataStore: WKWebsiteDataStore = .default()
    ) async {
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            dataStore.removeData(ofTypes: types, modifiedSince: .distantPast) {
                continuation.resume()
            }
        }
        clear()
    }

    private static func domainMatches(cookieDomain: String, host: String) -> Bool {
        let normalizedCookie = cookieDomain.lowercased()
        if normalizedCookie.hasPrefix(".") {
            let bare = String(normalizedCookie.dropFirst())
            return host == bare || host.hasSuffix(normalizedCookie)
        }
        return host == normalizedCookie || host.hasSuffix(".\(normalizedCookie)")
    }

    private static func originKey(for urlString: String) -> String {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased() else {
            return urlString.lowercased()
        }
        return "\(scheme)://\(host)"
    }

    fileprivate static func parseCookiePairs(_ raw: String) -> [(String, String)] {
        raw.split(separator: ";").compactMap { segment in
            let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = trimmed.firstIndex(of: "=") else { return nil }
            let key = String(trimmed[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines)
            let value = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { return nil }
            return (key, value)
        }
    }
}

public enum SocialMediaExtractorError: LocalizedError, Equatable, Sendable {
    case signInRequired(platform: MediaPlatform, message: String)
    case platformBlocked(platform: MediaPlatform, message: String)
    case mediaUnavailable(platform: MediaPlatform, message: String)
    case redirectLimitExceeded(String)
    case cancelled

    public var platform: MediaPlatform? {
        switch self {
        case .signInRequired(let p, _),
             .platformBlocked(let p, _),
             .mediaUnavailable(let p, _):
            return p
        case .redirectLimitExceeded, .cancelled:
            return nil
        }
    }

    public var errorDescription: String? {
        switch self {
        case .signInRequired(_, let msg),
             .platformBlocked(_, let msg),
             .mediaUnavailable(_, let msg),
             .redirectLimitExceeded(let msg):
            return msg
        case .cancelled:
            return "Download cancelled."
        }
    }

    public static func defaultSignInMessage(for platform: MediaPlatform) -> String {
        "\(platform.displayName) requires sign-in to access this video. Tap Sign In to authenticate in-app and retry."
    }

    public static func defaultBlockedMessage(for platform: MediaPlatform) -> String {
        "\(platform.displayName) blocked automated extraction or only offers a protected stream. Try playing in-app."
    }

    public static func defaultUnavailableMessage(for platform: MediaPlatform) -> String {
        "\(platform.displayName) video is unavailable or could not be found."
    }
}

public struct ExtractedSocialMedia: Equatable, Sendable {
    public let id: String
    public let title: String
    public let streamUrl: String
    public let fileExtension: String
    public let headers: [String: String]
    public let platform: MediaPlatform
    public let sourceTag: String

    public init(
        id: String,
        title: String,
        streamUrl: String,
        fileExtension: String,
        headers: [String: String],
        platform: MediaPlatform,
        sourceTag: String
    ) {
        self.id = id
        self.title = title
        self.streamUrl = streamUrl
        self.fileExtension = fileExtension
        self.headers = headers
        self.platform = platform
        self.sourceTag = sourceTag
    }
}

public final class NoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    public static let shared = NoRedirectSessionDelegate()

    public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

public enum SocialMediaExtractor {
    public static let maxRedirects = 6
    public static let browserUserAgent = YouTubeAudioExtractor.defaultUserAgent

    public static let defaultNoRedirectSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        return URLSession(configuration: config, delegate: NoRedirectSessionDelegate.shared, delegateQueue: nil)
    }()

    public static func makeNoRedirectSession(
        configuration: URLSessionConfiguration = .ephemeral
    ) -> URLSession {
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        return URLSession(configuration: configuration, delegate: NoRedirectSessionDelegate.shared, delegateQueue: nil)
    }

    public static func hasSessionCookie(
        for urlString: String,
        cookieStore: CookieSnapshotStore = .shared
    ) -> Bool {
        cookieStore.hasSessionCookie(for: urlString)
    }

    public static func hasPlatformSessionCookie(
        for platform: MediaPlatform,
        cookieStore: CookieSnapshotStore = .shared
    ) -> Bool {
        cookieStore.hasPlatformSessionCookie(for: platform)
    }

    public static func platformCookieOrigins(for platform: MediaPlatform?) -> [String] {
        switch platform {
        case .tiktok:
            return ["https://www.tiktok.com/", "https://m.tiktok.com/"]
        case .dailymotion:
            return ["https://www.dailymotion.com/"]
        case .facebook:
            return [
                "https://www.facebook.com/",
                "https://m.facebook.com/",
                "https://mbasic.facebook.com/"
            ]
        case .youtube:
            return ["https://www.youtube.com/"]
        case .spotify:
            return ["https://open.spotify.com/"]
        case nil:
            return []
        }
    }

    public static func resolveMedia(
        rawUrl: String,
        platform: MediaPlatform? = nil,
        session: URLSession? = nil,
        cookieProvider: ((String) -> String?)? = nil,
        isCancelled: @escaping @Sendable () -> Bool = { false }
    ) async throws -> ExtractedSocialMedia {
        if isCancelled() || Task.isCancelled {
            throw SocialMediaExtractorError.cancelled
        }
        guard let detected = platform ?? UrlValidator.detectPlatform(rawUrl) else {
            throw SocialMediaExtractorError.mediaUnavailable(
                platform: .tiktok,
                message: "Unsupported media URL."
            )
        }
        let normalizedUrl = UrlValidator.normalizeShareUrl(rawUrl)
        let activeSession = session ?? defaultNoRedirectSession
        let provider: (String) -> String? = cookieProvider ?? { url in
            CookieSnapshotStore.shared.cookieHeader(for: url)
        }

        switch detected {
        case .tiktok:
            return try await resolveTikTok(
                url: normalizedUrl,
                session: activeSession,
                cookieProvider: provider,
                isCancelled: isCancelled
            )
        case .dailymotion:
            return try await resolveDailymotion(
                url: normalizedUrl,
                session: activeSession,
                cookieProvider: provider,
                isCancelled: isCancelled
            )
        case .facebook:
            return try await resolveFacebook(
                url: normalizedUrl,
                session: activeSession,
                cookieProvider: provider,
                isCancelled: isCancelled
            )
        case .youtube:
            let yt = try await YouTubeAudioExtractor.extractAudio(
                for: normalizedUrl,
                allowHLS: false,
                session: activeSession
            )
            return ExtractedSocialMedia(
                id: yt.videoId,
                title: yt.title,
                streamUrl: yt.audioUrl,
                fileExtension: yt.fileExtension,
                headers: ["User-Agent": browserUserAgent],
                platform: .youtube,
                sourceTag: PlaylistSource.youtube.rawValue
            )
        case .spotify:
            throw SocialMediaExtractorError.platformBlocked(
                platform: .spotify,
                message: "Spotify links use DRM and cannot be downloaded offline. Use Test Link to open Spotify."
            )
        }
    }

    public static func cacheSocialMediaOffline(
        extracted: ExtractedSocialMedia,
        in directory: URL? = nil,
        session: URLSession = .shared,
        isCancelled: @escaping @Sendable () -> Bool = { false },
        fileManager: FileManager = .default
    ) async throws -> AudioTrack {
        try await YouTubeAudioExtractor.downloadToOfflineCache(
            id: extracted.id,
            title: extracted.title,
            streamUrl: extracted.streamUrl,
            fileExtension: extracted.fileExtension,
            sourceTag: extracted.sourceTag,
            headers: extracted.headers,
            directory: directory,
            session: session,
            isCancelled: isCancelled,
            fileManager: fileManager
        )
    }

    // MARK: - Platform Resolvers

    private static func resolveDailymotion(
        url: String,
        session: URLSession,
        cookieProvider: (String) -> String?,
        isCancelled: () -> Bool
    ) async throws -> ExtractedSocialMedia {
        let initialHost = URL(string: url)?.host?.lowercased() ?? ""
        var canonicalUrl = url
        var videoId = extractDailymotionId(from: url)

        if initialHost == "dai.ly" || videoId == nil {
            let pageFetch = try await fetchWithRedirects(
                startUrl: url,
                platform: .dailymotion,
                session: session,
                cookieProvider: cookieProvider,
                referer: "https://www.dailymotion.com/",
                isCancelled: isCancelled
            )
            canonicalUrl = pageFetch.finalUrl
            videoId = extractDailymotionId(from: canonicalUrl) ?? videoId
            if pageFetch.statusCode == 404 {
                throw SocialMediaExtractorError.mediaUnavailable(
                    platform: .dailymotion,
                    message: SocialMediaExtractorError.defaultUnavailableMessage(for: .dailymotion)
                )
            }
            if videoId == nil {
                return try extractDailymotionFromHtml(
                    html: pageFetch.body,
                    fallbackId: sanitizeId(canonicalUrl, prefix: "dm_video"),
                    mergedCookie: pageFetch.mergedCookieHeader
                )
            }
        }

        let resolvedId = videoId ?? sanitizeId(canonicalUrl, prefix: "dm_video")
        let metadataUrl = "https://www.dailymotion.com/player/metadata/video/\(resolvedId)"
        let metaFetch = try await fetchWithRedirects(
            startUrl: metadataUrl,
            platform: .dailymotion,
            session: session,
            cookieProvider: cookieProvider,
            referer: "https://www.dailymotion.com/",
            acceptHeader: "application/json,text/html;q=0.9,*/*;q=0.8",
            isCancelled: isCancelled
        )

        if metaFetch.statusCode == 401 || metaFetch.statusCode == 403 {
            throw SocialMediaExtractorError.signInRequired(
                platform: .dailymotion,
                message: SocialMediaExtractorError.defaultSignInMessage(for: .dailymotion)
            )
        }
        if metaFetch.statusCode == 429 {
            throw SocialMediaExtractorError.platformBlocked(
                platform: .dailymotion,
                message: SocialMediaExtractorError.defaultBlockedMessage(for: .dailymotion)
            )
        }

        let metaBody = metaFetch.body
        if (200...299).contains(metaFetch.statusCode) && !metaBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try checkDailymotionMetadataErrors(metaBody)
            let title = extractJsonStringValue(metaBody, key: "title")
                .flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
                ?? "Dailymotion \(resolvedId)"
            if let mp4Url = extractDailymotionMp4Url(metaBody) {
                return ExtractedSocialMedia(
                    id: "dm_\(resolvedId)",
                    title: title,
                    streamUrl: mp4Url,
                    fileExtension: detectExtension(url: mp4Url, fallback: "mp4"),
                    headers: buildPlaybackHeaders(
                        referer: "https://www.dailymotion.com/",
                        cookieHeader: metaFetch.mergedCookieHeader
                    ),
                    platform: .dailymotion,
                    sourceTag: PlaylistSource.dailymotion.rawValue
                )
            }
            let lowerMeta = metaBody.lowercased()
            if lowerMeta.contains(".m3u8") || lowerMeta.contains("application/x-mpegurl") {
                throw SocialMediaExtractorError.platformBlocked(
                    platform: .dailymotion,
                    message: "Dailymotion only offers an HLS stream for this video; direct offline download is unsupported. Use Test Link or In-App Playback."
                )
            }
        }

        let pageFetch = try await fetchWithRedirects(
            startUrl: canonicalUrl,
            platform: .dailymotion,
            session: session,
            cookieProvider: cookieProvider,
            referer: "https://www.dailymotion.com/",
            isCancelled: isCancelled
        )
        if pageFetch.statusCode == 404 {
            throw SocialMediaExtractorError.mediaUnavailable(
                platform: .dailymotion,
                message: SocialMediaExtractorError.defaultUnavailableMessage(for: .dailymotion)
            )
        }
        if pageFetch.statusCode == 401 || pageFetch.statusCode == 403 {
            throw SocialMediaExtractorError.signInRequired(
                platform: .dailymotion,
                message: SocialMediaExtractorError.defaultSignInMessage(for: .dailymotion)
            )
        }
        if pageFetch.statusCode == 429 {
            throw SocialMediaExtractorError.platformBlocked(
                platform: .dailymotion,
                message: SocialMediaExtractorError.defaultBlockedMessage(for: .dailymotion)
            )
        }

        return try extractDailymotionFromHtml(
            html: pageFetch.body,
            fallbackId: "dm_\(resolvedId)",
            mergedCookie: pageFetch.mergedCookieHeader
        )
    }

    private static func extractDailymotionFromHtml(
        html: String,
        fallbackId: String,
        mergedCookie: String
    ) throws -> ExtractedSocialMedia {
        if let streamUrl = extractBestMediaUrlFromHtml(html) {
            let title = extractTitleFromHtml(html) ?? "Dailymotion Video"
            return ExtractedSocialMedia(
                id: fallbackId,
                title: title,
                streamUrl: streamUrl,
                fileExtension: detectExtension(url: streamUrl, fallback: "mp4"),
                headers: buildPlaybackHeaders(
                    referer: "https://www.dailymotion.com/",
                    cookieHeader: mergedCookie
                ),
                platform: .dailymotion,
                sourceTag: PlaylistSource.dailymotion.rawValue
            )
        }
        let lower = html.lowercased()
        if lower.contains("sign in") || lower.contains("password protected") ||
            lower.contains("private video") || lower.contains("explicit") {
            throw SocialMediaExtractorError.signInRequired(
                platform: .dailymotion,
                message: SocialMediaExtractorError.defaultSignInMessage(for: .dailymotion)
            )
        }
        if lower.contains("captcha") || lower.contains("cloudflare") || lower.contains(".m3u8") {
            throw SocialMediaExtractorError.platformBlocked(
                platform: .dailymotion,
                message: SocialMediaExtractorError.defaultBlockedMessage(for: .dailymotion)
            )
        }
        throw SocialMediaExtractorError.mediaUnavailable(
            platform: .dailymotion,
            message: SocialMediaExtractorError.defaultUnavailableMessage(for: .dailymotion)
        )
    }

    private static func checkDailymotionMetadataErrors(_ metaBody: String) throws {
        let errorObject = extractJsonObjectBody(metaBody, key: "error")
        let errorString = errorObject == nil ? extractJsonStringValue(metaBody, key: "error") : nil
        if errorObject == nil && (errorString?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            return
        }

        let errorMsg: String
        let errorType: String
        let errorCode: String
        if let obj = errorObject {
            errorMsg = extractJsonStringValue(obj, key: "message")
                ?? extractJsonStringValue(obj, key: "raw_message")
                ?? extractJsonStringValue(obj, key: "title")
                ?? ""
            errorType = extractJsonStringValue(obj, key: "type") ?? ""
            errorCode = extractJsonStringValue(obj, key: "code")
                ?? extractFirstRegexGroup(in: obj, pattern: #""code"\s*:\s*(\d+)"#)
                ?? ""
        } else {
            errorMsg = errorString ?? ""
            errorType = ""
            errorCode = ""
        }

        let lower = "\(errorMsg) \(errorType) \(errorCode)".lowercased()
        if lower.contains("not found") || lower.contains("not_found") ||
            lower.contains("deleted") || lower.contains("unavailable") ||
            lower.contains("removed") || lower.contains("does not exist") ||
            errorCode == "404" {
            let msg = errorMsg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? SocialMediaExtractorError.defaultUnavailableMessage(for: .dailymotion)
                : errorMsg
            throw SocialMediaExtractorError.mediaUnavailable(platform: .dailymotion, message: msg)
        }

        if lower.contains("geo") || lower.contains("blocked") || lower.contains("copyright") {
            let msg = errorMsg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? SocialMediaExtractorError.defaultBlockedMessage(for: .dailymotion)
                : errorMsg
            throw SocialMediaExtractorError.platformBlocked(platform: .dailymotion, message: msg)
        }

        let signInTokens = [
            "private", "password", "login", "sign in", "signin", "explicit", "adult",
            "age_restricted", "age-restricted", "age gate", "age-gate", "auth_required",
            "unauthorized", "unauthenticated"
        ]
        if signInTokens.contains(where: { lower.contains($0) }) ||
            matchesRegex(in: lower, pattern: #"(?<![a-z])age(?![a-z])"#) ||
            matchesRegex(in: lower, pattern: #"(?<![a-z])auth(?:enticat\w*|oriz\w*|orised)?(?![a-z])"#) ||
            errorCode == "401" || errorCode == "403" {
            let msg = errorMsg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? SocialMediaExtractorError.defaultSignInMessage(for: .dailymotion)
                : errorMsg
            throw SocialMediaExtractorError.signInRequired(platform: .dailymotion, message: msg)
        }
    }

    private static func resolveTikTok(
        url: String,
        session: URLSession,
        cookieProvider: (String) -> String?,
        isCancelled: () -> Bool
    ) async throws -> ExtractedSocialMedia {
        let fetch = try await fetchWithRedirects(
            startUrl: url,
            platform: .tiktok,
            session: session,
            cookieProvider: cookieProvider,
            referer: "https://www.tiktok.com/",
            isCancelled: isCancelled
        )

        if fetch.statusCode == 404 {
            throw SocialMediaExtractorError.mediaUnavailable(
                platform: .tiktok,
                message: SocialMediaExtractorError.defaultUnavailableMessage(for: .tiktok)
            )
        }
        if fetch.statusCode == 401 {
            throw SocialMediaExtractorError.signInRequired(
                platform: .tiktok,
                message: SocialMediaExtractorError.defaultSignInMessage(for: .tiktok)
            )
        }
        if fetch.statusCode == 403 || fetch.statusCode == 429 {
            throw SocialMediaExtractorError.platformBlocked(
                platform: .tiktok,
                message: SocialMediaExtractorError.defaultBlockedMessage(for: .tiktok)
            )
        }

        if fetch.finalUrl.lowercased().contains("/login") {
            throw SocialMediaExtractorError.signInRequired(
                platform: .tiktok,
                message: SocialMediaExtractorError.defaultSignInMessage(for: .tiktok)
            )
        }

        let html = fetch.body
        if let streamUrl = extractTikTokStreamUrl(html) {
            let videoId = extractFirstRegexGroup(in: fetch.finalUrl, pattern: #"/(?:video|v)/(\d+)"#)
                ?? sanitizeId(fetch.finalUrl, prefix: "tiktok")
            let title = extractJsonStringValue(html, key: "desc")
                .flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
                ?? extractTitleFromHtml(html)
                ?? "TikTok \(videoId)"
            return ExtractedSocialMedia(
                id: "tt_\(videoId)",
                title: title,
                streamUrl: streamUrl,
                fileExtension: detectExtension(url: streamUrl, fallback: "mp4"),
                headers: buildPlaybackHeaders(
                    referer: "https://www.tiktok.com/",
                    cookieHeader: fetch.mergedCookieHeader
                ),
                platform: .tiktok,
                sourceTag: PlaylistSource.tiktok.rawValue
            )
        }

        let lower = html.lowercased()
        if lower.contains("captcha") || lower.contains("verify-bar") ||
            lower.contains("secsdk-captcha") || lower.contains("slide to verify") {
            throw SocialMediaExtractorError.platformBlocked(
                platform: .tiktok,
                message: SocialMediaExtractorError.defaultBlockedMessage(for: .tiktok)
            )
        }
        if lower.contains("log in to tiktok") || lower.contains("login-modal") ||
            lower.contains("private_account") || lower.contains("video is private") ||
            lower.contains("\"statuscode\":10222") {
            throw SocialMediaExtractorError.signInRequired(
                platform: .tiktok,
                message: SocialMediaExtractorError.defaultSignInMessage(for: .tiktok)
            )
        }
        if lower.contains("item doesn't exist") || lower.contains("video currently unavailable") ||
            lower.contains("\"statuscode\":10204") || lower.contains("\"statuscode\":10216") {
            throw SocialMediaExtractorError.mediaUnavailable(
                platform: .tiktok,
                message: SocialMediaExtractorError.defaultUnavailableMessage(for: .tiktok)
            )
        }
        if lower.contains(".m3u8") {
            throw SocialMediaExtractorError.platformBlocked(
                platform: .tiktok,
                message: "TikTok only served an adaptive HLS stream; direct offline download is blocked. Use In-App Playback."
            )
        }
        throw SocialMediaExtractorError.platformBlocked(
            platform: .tiktok,
            message: SocialMediaExtractorError.defaultBlockedMessage(for: .tiktok)
        )
    }

    private static func resolveFacebook(
        url: String,
        session: URLSession,
        cookieProvider: (String) -> String?,
        isCancelled: () -> Bool
    ) async throws -> ExtractedSocialMedia {
        let fetch = try await fetchWithRedirects(
            startUrl: url,
            platform: .facebook,
            session: session,
            cookieProvider: cookieProvider,
            referer: "https://www.facebook.com/",
            isCancelled: isCancelled
        )

        let finalLower = fetch.finalUrl.lowercased()
        if finalLower.contains("/login") || finalLower.contains("login.php") {
            throw SocialMediaExtractorError.signInRequired(
                platform: .facebook,
                message: SocialMediaExtractorError.defaultSignInMessage(for: .facebook)
            )
        }
        if finalLower.contains("/checkpoint") {
            throw SocialMediaExtractorError.platformBlocked(
                platform: .facebook,
                message: SocialMediaExtractorError.defaultBlockedMessage(for: .facebook)
            )
        }
        if fetch.statusCode == 404 {
            throw SocialMediaExtractorError.mediaUnavailable(
                platform: .facebook,
                message: SocialMediaExtractorError.defaultUnavailableMessage(for: .facebook)
            )
        }
        if fetch.statusCode == 401 || fetch.statusCode == 403 {
            throw SocialMediaExtractorError.signInRequired(
                platform: .facebook,
                message: SocialMediaExtractorError.defaultSignInMessage(for: .facebook)
            )
        }
        if fetch.statusCode == 429 {
            throw SocialMediaExtractorError.platformBlocked(
                platform: .facebook,
                message: SocialMediaExtractorError.defaultBlockedMessage(for: .facebook)
            )
        }

        let html = fetch.body
        if let streamUrl = extractFacebookStreamUrl(html) {
            let videoId = extractFacebookVideoId(from: fetch.finalUrl)
                ?? extractFacebookVideoId(from: url)
                ?? sanitizeId(fetch.finalUrl, prefix: "fb_video")
            let title = extractTitleFromHtml(html) ?? "Facebook Video \(videoId)"
            return ExtractedSocialMedia(
                id: "fb_\(videoId)",
                title: title,
                streamUrl: streamUrl,
                fileExtension: detectExtension(url: streamUrl, fallback: "mp4"),
                headers: buildPlaybackHeaders(
                    referer: "https://www.facebook.com/",
                    cookieHeader: fetch.mergedCookieHeader
                ),
                platform: .facebook,
                sourceTag: PlaylistSource.facebook.rawValue
            )
        }

        let lower = html.lowercased()
        if lower.contains("login_form") || lower.contains("log in to facebook") ||
            lower.contains("log into facebook") || lower.contains("you must log in") ||
            lower.contains("m_login_email") || lower.contains("mbasic_login_button") {
            throw SocialMediaExtractorError.signInRequired(
                platform: .facebook,
                message: SocialMediaExtractorError.defaultSignInMessage(for: .facebook)
            )
        }
        if lower.contains("checkpoint") || lower.contains("security check") ||
            lower.contains("temporarily blocked") || lower.contains("rate limit") {
            throw SocialMediaExtractorError.platformBlocked(
                platform: .facebook,
                message: SocialMediaExtractorError.defaultBlockedMessage(for: .facebook)
            )
        }
        if lower.contains("this content isn't available") ||
            lower.contains("video may have been removed") ||
            lower.contains("page not found") {
            throw SocialMediaExtractorError.mediaUnavailable(
                platform: .facebook,
                message: SocialMediaExtractorError.defaultUnavailableMessage(for: .facebook)
            )
        }
        if lower.contains(".m3u8") || lower.contains(".mpd") {
            throw SocialMediaExtractorError.platformBlocked(
                platform: .facebook,
                message: "Facebook only served an adaptive stream for this video. Use Test Link or In-App Playback."
            )
        }
        throw SocialMediaExtractorError.platformBlocked(
            platform: .facebook,
            message: SocialMediaExtractorError.defaultBlockedMessage(for: .facebook)
        )
    }

    // MARK: - Redirect & Cookie Fetch

    public struct HttpFetchResult: Equatable, Sendable {
        public let finalUrl: String
        public let statusCode: Int
        public let body: String
        public let mergedCookieHeader: String
    }

    public static func fetchWithRedirects(
        startUrl: String,
        platform: MediaPlatform,
        session: URLSession,
        cookieProvider: (String) -> String?,
        referer: String,
        acceptHeader: String = "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
        isCancelled: () -> Bool = { false }
    ) async throws -> HttpFetchResult {
        var currentUrl = startUrl
        var responseCookies: [String: String] = [:]
        var orderedCookieKeys: [String] = []

        for hop in 0...maxRedirects {
            if isCancelled() || Task.isCancelled {
                throw SocialMediaExtractorError.cancelled
            }
            guard let url = URL(string: currentUrl) else {
                throw SocialMediaExtractorError.mediaUnavailable(
                    platform: platform,
                    message: "Invalid URL: \(currentUrl)"
                )
            }

            let cookieHeader = buildMergedCookieHeader(
                url: currentUrl,
                platform: platform,
                cookieProvider: cookieProvider,
                extraCookies: responseCookies,
                extraOrder: orderedCookieKeys
            )

            var request = URLRequest(url: url, timeoutInterval: 25)
            request.httpMethod = "GET"
            request.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
            request.setValue(acceptHeader, forHTTPHeaderField: "Accept")
            request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
            request.setValue(referer, forHTTPHeaderField: "Referer")
            if !cookieHeader.isEmpty {
                request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
            }

            let (data, response) = try await session.data(for: request)
            if isCancelled() || Task.isCancelled {
                throw SocialMediaExtractorError.cancelled
            }

            guard let http = response as? HTTPURLResponse else {
                throw SocialMediaExtractorError.platformBlocked(
                    platform: platform,
                    message: "Invalid HTTP response."
                )
            }

            // Collect Set-Cookie headers across hops
            var headerFields: [String: String] = [:]
            for (k, v) in http.allHeaderFields {
                if let ks = k as? String, let vs = v as? String {
                    headerFields[ks] = vs
                }
            }
            let parsedCookies = HTTPCookie.cookies(withResponseHeaderFields: headerFields, for: http.url ?? url)
            for cookie in parsedCookies {
                if responseCookies[cookie.name] == nil {
                    orderedCookieKeys.append(cookie.name)
                }
                responseCookies[cookie.name] = cookie.value
            }
            // Fallback raw Set-Cookie parser in case custom header format is used
            if let rawSetCookie = http.value(forHTTPHeaderField: "Set-Cookie") {
                for segment in rawSetCookie.split(separator: ",") {
                    let pair = segment.split(separator: ";", maxSplits: 1).first.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if let eq = pair.firstIndex(of: "=") {
                        let key = String(pair[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines)
                        let val = String(pair[pair.index(after: eq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !key.isEmpty && key.lowercased() != "expires" && key.lowercased() != "path" && key.lowercased() != "domain" {
                            if responseCookies[key] == nil {
                                orderedCookieKeys.append(key)
                            }
                            responseCookies[key] = val
                        }
                    }
                }
            }

            let code = http.statusCode
            let location = http.value(forHTTPHeaderField: "Location")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if [301, 302, 303, 307, 308].contains(code) && !location.isEmpty {
                if hop >= maxRedirects {
                    throw SocialMediaExtractorError.redirectLimitExceeded("Too many redirects while resolving \(startUrl)")
                }
                if let resolved = URL(string: location, relativeTo: url)?.absoluteString {
                    currentUrl = resolved
                } else {
                    currentUrl = location
                }
                continue
            }

            let resolvedFinalUrl = http.url?.absoluteString ?? currentUrl
            let finalCookieHeader = buildMergedCookieHeader(
                url: resolvedFinalUrl,
                platform: platform,
                cookieProvider: cookieProvider,
                extraCookies: responseCookies,
                extraOrder: orderedCookieKeys
            )
            let body = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            return HttpFetchResult(
                finalUrl: resolvedFinalUrl,
                statusCode: code,
                body: body,
                mergedCookieHeader: finalCookieHeader
            )
        }

        throw SocialMediaExtractorError.redirectLimitExceeded("Too many redirects while resolving \(startUrl)")
    }

    public static func collectCookies(
        for url: String,
        platform: MediaPlatform?,
        cookieProvider: (String) -> String?
    ) -> String {
        var map: [String: String] = [:]
        var order: [String] = []
        let candidates = [url] + platformCookieOrigins(for: platform)
        for candidate in candidates {
            guard let raw = cookieProvider(candidate)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty else {
                continue
            }
            for (k, v) in CookieSnapshotStore.parseCookiePairs(raw) {
                if map[k] == nil {
                    order.append(k)
                }
                map[k] = v
            }
        }
        return order.compactMap { k in map[k].map { "\(k)=\($0)" } }.joined(separator: "; ")
    }

    private static func buildMergedCookieHeader(
        url: String,
        platform: MediaPlatform?,
        cookieProvider: (String) -> String?,
        extraCookies: [String: String],
        extraOrder: [String]
    ) -> String {
        var map: [String: String] = [:]
        var order: [String] = []

        let base = collectCookies(for: url, platform: platform, cookieProvider: cookieProvider)
        if !base.isEmpty {
            for (k, v) in CookieSnapshotStore.parseCookiePairs(base) {
                if map[k] == nil { order.append(k) }
                map[k] = v
            }
        }
        for k in extraOrder {
            if let v = extraCookies[k] {
                if map[k] == nil { order.append(k) }
                map[k] = v
            }
        }
        return order.compactMap { k in map[k].map { "\(k)=\($0)" } }.joined(separator: "; ")
    }

    private static func buildPlaybackHeaders(referer: String, cookieHeader: String) -> [String: String] {
        var headers: [String: String] = [
            "User-Agent": browserUserAgent,
            "Referer": referer
        ]
        if !cookieHeader.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            headers["Cookie"] = cookieHeader
        }
        return headers
    }

    // MARK: - Extraction & Parsing Helpers

    public static func extractDailymotionId(from url: String) -> String? {
        guard let components = URLComponents(string: url.trimmingCharacters(in: .whitespacesAndNewlines)),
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
        guard let seg = rawSegment else { return nil }
        let cleaned = seg.split(separator: "_", maxSplits: 1).first.map(String.init) ?? seg
        return cleaned.isEmpty ? nil : cleaned
    }

    public static func extractFacebookVideoId(from url: String) -> String? {
        if let components = URLComponents(string: url.trimmingCharacters(in: .whitespacesAndNewlines)),
           let items = components.queryItems {
            for param in ["v", "story_fbid"] {
                if let val = items.first(where: { $0.name == param })?.value, !val.isEmpty {
                    return val
                }
            }
        }
        return extractFirstRegexGroup(in: url, pattern: #"/(?:videos|reel|reels)/(\d+)"#)
            ?? extractFirstRegexGroup(in: url, pattern: #"fb\.watch/([A-Za-z0-9_-]+)"#)
    }

    public static func extractDailymotionMp4Url(_ metaBody: String) -> String? {
        let escapedMatches = extractAllRegexMatches(in: metaBody, pattern: #""url"\s*:\s*"((?:[^"\\]|\\.)+)""#, group: 1)
            .compactMap { raw -> String? in
                let candidate = unescapeJsonString(raw)
                if isProgressiveMediaUrl(candidate) && candidate.lowercased().contains(".mp4") {
                    return candidate
                }
                return nil
            }
        if let last = escapedMatches.last {
            return last
        }

        let rawMatches = extractAllRegexMatches(
            in: metaBody,
            pattern: #"https?:\\?/\\?/[^"'\s\\<>]+\.mp4[^"'\s\\<>]*"#,
            group: 0,
            caseInsensitive: true
        )
        for match in rawMatches {
            let candidate = unescapeJsonString(match)
            if isProgressiveMediaUrl(candidate) {
                return candidate
            }
        }
        return nil
    }

    public static func extractTikTokStreamUrl(_ html: String) -> String? {
        let jsonKeys = ["playAddr", "downloadAddr", "PlayAddr", "play_addr", "download_addr"]
        for key in jsonKeys {
            for candidate in extractAllJsonStringValues(html, key: key) {
                let cleaned = unescapeJsonString(candidate)
                if isProgressiveMediaUrl(cleaned) {
                    return cleaned
                }
            }
        }

        let addrObjectKeys = ["PlayAddr", "playAddr", "play_addr", "downloadAddr", "download_addr"]
        for key in addrObjectKeys {
            for objBody in extractAllJsonObjectBodies(html, key: key) {
                let listMatches = extractAllRegexMatches(
                    in: objBody,
                    pattern: #""(?:UrlList|url_list)"\s*:\s*\[([^\]]+)\]"#,
                    group: 1
                )
                for listContent in listMatches {
                    let items = extractAllRegexMatches(
                        in: listContent,
                        pattern: #""((?:[^"\\]|\\.)+)""#,
                        group: 1
                    )
                    for item in items {
                        let cleaned = unescapeJsonString(item)
                        if isProgressiveMediaUrl(cleaned) {
                            return cleaned
                        }
                    }
                }
            }
        }

        return extractBestMediaUrlFromHtml(html)
    }

    public static func extractFacebookStreamUrl(_ html: String) -> String? {
        let jsonKeys = [
            "browser_native_hd_url",
            "playable_url_quality_hd",
            "hd_src_no_ratelimit",
            "hd_src",
            "browser_native_sd_url",
            "playable_url",
            "sd_src_no_ratelimit",
            "sd_src"
        ]
        for key in jsonKeys {
            for candidate in extractAllJsonStringValues(html, key: key) {
                let cleaned = unescapeJsonString(candidate)
                if isProgressiveMediaUrl(cleaned) {
                    return cleaned
                }
            }
        }
        return extractBestMediaUrlFromHtml(html)
    }

    public static func extractBestMediaUrlFromHtml(_ html: String) -> String? {
        let metaKeys = ["og:video:secure_url", "og:video:url", "og:video", "twitter:player:stream"]
        for metaKey in metaKeys {
            if let content = extractMetaContent(html, key: metaKey) {
                let cleaned = unescapeHtmlAndJson(content)
                if isProgressiveMediaUrl(cleaned) {
                    return cleaned
                }
            }
        }
        if let directMp4 = extractFirstRegexGroup(
            in: html,
            pattern: #"(https?://[^\s"'<>\\]+\.mp4(?:\?[^\s"'<>\\]*)?)"#,
            caseInsensitive: true
        ) {
            let cleaned = unescapeHtmlAndJson(directMp4)
            if isProgressiveMediaUrl(cleaned) {
                return cleaned
            }
        }
        return nil
    }

    private static let nonMediaExtensions = [
        ".m3u8", ".mpd",
        ".jpg", ".jpeg", ".png", ".webp", ".gif", ".svg", ".ico",
        ".css", ".js", ".html", ".htm"
    ]

    public static func isProgressiveMediaUrl(_ url: String) -> Bool {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else {
            return false
        }
        if lower.contains(".m3u8") || lower.contains(".mpd") {
            return false
        }
        let pathLower: String
        if let path = URL(string: trimmed)?.path, !path.isEmpty {
            pathLower = path.lowercased()
        } else {
            let beforeQuery = trimmed.split(separator: "?", maxSplits: 1).first.map(String.init) ?? trimmed
            pathLower = (beforeQuery.split(separator: "#", maxSplits: 1).first.map(String.init) ?? beforeQuery).lowercased()
        }
        if nonMediaExtensions.contains(where: { pathLower.hasSuffix($0) }) {
            return false
        }
        if pathLower.contains("/embed/") || pathLower.hasSuffix("/embed") {
            return false
        }
        return true
    }

    public static func extractTitleFromHtml(_ html: String) -> String? {
        if let ogTitle = extractMetaContent(html, key: "og:title") ?? extractMetaContent(html, key: "twitter:title"),
           !ogTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return unescapeHtmlAndJson(ogTitle).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let title = extractFirstRegexGroup(
            in: html,
            pattern: #"<title[^>]*>([^<]+)</title>"#,
            caseInsensitive: true
        ) {
            let clean = unescapeHtmlAndJson(title).trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? nil : clean
        }
        return nil
    }

    public static func extractMetaContent(_ html: String, key: String) -> String? {
        let escapedKey = NSRegularExpression.escapedPattern(for: key)
        let keyAttr = #"\b(?:property|name)\s*=\s*(?:"\#(escapedKey)"|'\#(escapedKey)')"#
        let contentAttr = #"\bcontent\s*=\s*(?:"([^"]*)"|'([^']*)')"#

        for pattern in [
            #"<meta\b[^>]*\#(keyAttr)[^>]*\#(contentAttr)"#,
            #"<meta\b[^>]*\#(contentAttr)[^>]*\#(keyAttr)"#
        ] {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
                continue
            }
            let range = NSRange(html.startIndex..<html.endIndex, in: html)
            if let match = regex.firstMatch(in: html, range: range) {
                let g1 = match.numberOfRanges > 1 ? Range(match.range(at: 1), in: html).map { String(html[$0]) } ?? "" : ""
                let g2 = match.numberOfRanges > 2 ? Range(match.range(at: 2), in: html).map { String(html[$0]) } ?? "" : ""
                let val = g1.isEmpty ? g2 : g1
                if !val.isEmpty {
                    return val
                }
            }
        }
        return nil
    }

    private static func extractJsonObjectBody(_ text: String, key: String) -> String? {
        extractAllJsonObjectBodies(text, key: key).first
    }

    private static func extractAllJsonObjectBodies(_ text: String, key: String) -> [String] {
        let escapedKey = NSRegularExpression.escapedPattern(for: key)
        guard let regex = try? NSRegularExpression(pattern: #""\#(escapedKey)"\s*:\s*"#) else {
            return []
        }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, range: nsRange)
        var results: [String] = []
        let chars = Array(text)

        for match in matches {
            guard let swiftRange = Range(match.range, in: text) else { continue }
            var idx = text.distance(from: text.startIndex, to: swiftRange.upperBound)
            while idx < chars.count && chars[idx].isWhitespace {
                idx += 1
            }
            guard idx < chars.count, chars[idx] == "{" else { continue }
            var depth = 0
            var inString = false
            var escaped = false
            let start = idx
            while idx < chars.count {
                let c = chars[idx]
                if inString {
                    if escaped {
                        escaped = false
                    } else if c == "\\" {
                        escaped = true
                    } else if c == "\"" {
                        inString = false
                    }
                } else {
                    if c == "\"" {
                        inString = true
                    } else if c == "{" {
                        depth += 1
                    } else if c == "}" {
                        depth -= 1
                        if depth == 0 {
                            results.append(String(chars[start...idx]))
                            break
                        }
                    }
                }
                idx += 1
            }
        }
        return results
    }

    public static func extractJsonStringValue(_ text: String, key: String) -> String? {
        let escapedKey = NSRegularExpression.escapedPattern(for: key)
        guard let first = extractAllRegexMatches(
            in: text,
            pattern: #""\#(escapedKey)"\s*:\s*"((?:[^"\\]|\\.)*)""#,
            group: 1
        ).first else {
            return nil
        }
        return unescapeJsonString(first)
    }

    public static func extractAllJsonStringValues(_ text: String, key: String) -> [String] {
        let escapedKey = NSRegularExpression.escapedPattern(for: key)
        return extractAllRegexMatches(
            in: text,
            pattern: #""\#(escapedKey)"\s*:\s*"((?:[^"\\]|\\.)*)""#,
            group: 1
        )
    }

    public static func unescapeJsonString(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.count)
        let scalars = Array(raw.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let c = scalars[i]
            if c == "\\" && i + 1 < scalars.count {
                let next = scalars[i + 1]
                switch next {
                case "\\": out.append("\\"); i += 2
                case "/": out.append("/"); i += 2
                case "\"": out.append("\""); i += 2
                case "n": out.append("\n"); i += 2
                case "r": out.append("\r"); i += 2
                case "t": out.append("\t"); i += 2
                case "u":
                    if i + 5 < scalars.count {
                        let hex = String(String.UnicodeScalarView(scalars[(i + 2)...(i + 5)]))
                        if let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) {
                            out.append(Character(scalar))
                            i += 6
                            continue
                        }
                    }
                    out.append(Character(c))
                    i += 1
                default:
                    out.append(Character(next))
                    i += 2
                }
            } else {
                out.append(Character(c))
                i += 1
            }
        }
        return unescapeHtmlAndJson(out)
    }

    private static func unescapeHtmlAndJson(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }

    private static func detectExtension(url: String, fallback: String) -> String {
        let path = (URL(string: url)?.path ?? "").lowercased()
        if path.hasSuffix(".m4a") { return "m4a" }
        if path.hasSuffix(".mp3") { return "mp3" }
        if path.hasSuffix(".webm") { return "webm" }
        if path.hasSuffix(".opus") { return "opus" }
        if path.hasSuffix(".mp4") { return "mp4" }
        return fallback
    }

    private static func extractFirstRegexGroup(
        in text: String,
        pattern: String,
        caseInsensitive: Bool = false
    ) -> String? {
        extractAllRegexMatches(in: text, pattern: pattern, group: 1, caseInsensitive: caseInsensitive)
            .first { !$0.isEmpty }
    }

    private static func extractAllRegexMatches(
        in text: String,
        pattern: String,
        group: Int,
        caseInsensitive: Bool = false
    ) -> [String] {
        let options: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard group < match.numberOfRanges,
                  let swiftRange = Range(match.range(at: group), in: text) else {
                return nil
            }
            return String(text[swiftRange])
        }
    }

    private static func matchesRegex(in text: String, pattern: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    private static func sanitizeId(_ raw: String, prefix: String) -> String {
        let clean = YouTubeAudioExtractor.sanitizeFileName(raw)
        return String("\(prefix)_\(clean)".prefix(48))
    }
}
