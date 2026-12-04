package com.torchtube.automator

import android.webkit.CookieManager
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.IOException
import java.net.URI
import java.util.concurrent.TimeUnit

sealed class SocialExtractionException(
    val platform: MediaPlatform,
    override val message: String,
    cause: Throwable? = null
) : IOException(message, cause)

class SignInRequiredException(
    platform: MediaPlatform,
    message: String = "${platform.displayName} requires sign-in to access this video. Tap Sign In to authenticate in-app and retry."
) : SocialExtractionException(platform, message)

class PlatformBlockedException(
    platform: MediaPlatform,
    message: String = "${platform.displayName} blocked automated extraction or only offers a protected stream. Try playing in-app."
) : SocialExtractionException(platform, message)

class MediaUnavailableException(
    platform: MediaPlatform,
    message: String = "${platform.displayName} video is unavailable or could not be found."
) : SocialExtractionException(platform, message)

object SocialMediaExtractor {
    private const val MAX_REDIRECTS = 6

    internal const val BROWSER_USER_AGENT = YouTubeAudioExtractor.DEFAULT_USER_AGENT

    @Volatile
    internal var customHttpClient: OkHttpClient? = null

    @Volatile
    internal var customCookieProvider: ((String) -> String?)? = null

    internal val defaultHttpClient: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(25, TimeUnit.SECONDS)
            .followRedirects(false)
            .followSslRedirects(false)
            .build()
    }

    private val activeHttpClient: OkHttpClient
        get() = customHttpClient ?: defaultHttpClient

    private val activeCookieProvider: (String) -> String?
        get() = customCookieProvider ?: ::defaultAndroidCookieProvider

    internal fun resetForTesting(
        httpClient: OkHttpClient? = null,
        cookieProvider: ((String) -> String?)? = null
    ) {
        customHttpClient = httpClient
        customCookieProvider = cookieProvider
    }

    private fun defaultAndroidCookieProvider(url: String): String? {
        return try {
            CookieManager.getInstance().getCookie(url)?.takeIf { it.isNotBlank() }
        } catch (_: Throwable) {
            null
        }
    }

    fun hasSessionCookie(
        url: String,
        cookieProvider: (String) -> String? = activeCookieProvider
    ): Boolean {
        val platform = UrlValidator.detectPlatform(url)
        return collectCookiesForUrl(url, platform, cookieProvider).isNotBlank()
    }

    fun hasPlatformSessionCookie(
        platform: MediaPlatform,
        cookieProvider: (String) -> String? = activeCookieProvider
    ): Boolean {
        val origins = platformCookieOrigins(platform)
        return origins.any { !cookieProvider(it).isNullOrBlank() }
    }

    fun resolveMedia(
        rawUrl: String,
        platform: MediaPlatform = UrlValidator.detectPlatform(rawUrl)
            ?: throw MediaUnavailableException(MediaPlatform.TIKTOK, "Unsupported media URL."),
        httpClient: OkHttpClient = activeHttpClient,
        cookieProvider: (String) -> String? = activeCookieProvider,
        isCancelled: () -> Boolean = { false }
    ): ResolvedAudio {
        if (isCancelled()) {
            throw java.util.concurrent.CancellationException("Download cancelled")
        }
        val normalizedUrl = UrlValidator.normalizeShareUrl(rawUrl)
        return when (platform) {
            MediaPlatform.TIKTOK -> resolveTikTok(normalizedUrl, httpClient, cookieProvider, isCancelled)
            MediaPlatform.DAILYMOTION -> resolveDailymotion(normalizedUrl, httpClient, cookieProvider, isCancelled)
            MediaPlatform.FACEBOOK -> resolveFacebook(normalizedUrl, httpClient, cookieProvider, isCancelled)
            MediaPlatform.YOUTUBE -> YouTubeAudioExtractor.resolveAudioTrack(normalizedUrl)
            MediaPlatform.SPOTIFY -> throw PlatformBlockedException(
                MediaPlatform.SPOTIFY,
                "Spotify links use DRM and cannot be downloaded offline. Use Test Link to open Spotify."
            )
        }
    }

    private fun resolveDailymotion(
        url: String,
        client: OkHttpClient,
        cookieProvider: (String) -> String?,
        isCancelled: () -> Boolean = { false }
    ): ResolvedAudio {
        val parsedUri = parseUriOrNull(url)
        val initialHost = parsedUri?.host?.lowercase().orEmpty()
        var canonicalUrl = url
        var videoId = extractDailymotionId(url)

        if (initialHost == "dai.ly" || videoId == null) {
            val pageFetch = fetchWithRedirects(
                startUrl = url,
                platform = MediaPlatform.DAILYMOTION,
                client = client,
                cookieProvider = cookieProvider,
                referer = "https://www.dailymotion.com/",
                isCancelled = isCancelled
            )
            canonicalUrl = pageFetch.finalUrl
            videoId = extractDailymotionId(canonicalUrl) ?: videoId
            if (pageFetch.statusCode == 404) {
                throw MediaUnavailableException(MediaPlatform.DAILYMOTION)
            }
            if (videoId == null) {
                return extractDailymotionFromHtml(
                    html = pageFetch.body,
                    fallbackId = sanitizeId(canonicalUrl, "dm_video"),
                    mergedCookie = pageFetch.mergedCookieHeader
                )
            }
        }

        val metadataUrl = "https://www.dailymotion.com/player/metadata/video/$videoId"
        val metaFetch = fetchWithRedirects(
            startUrl = metadataUrl,
            platform = MediaPlatform.DAILYMOTION,
            client = client,
            cookieProvider = cookieProvider,
            referer = "https://www.dailymotion.com/",
            acceptHeader = "application/json,text/html;q=0.9,*/*;q=0.8",
            isCancelled = isCancelled
        )

        if (metaFetch.statusCode == 401 || metaFetch.statusCode == 403) {
            throw SignInRequiredException(MediaPlatform.DAILYMOTION)
        }
        if (metaFetch.statusCode == 429) {
            throw PlatformBlockedException(MediaPlatform.DAILYMOTION)
        }

        val metaBody = metaFetch.body
        if (metaFetch.statusCode in 200..299 && metaBody.isNotBlank()) {
            checkDailymotionMetadataErrors(metaBody)
            val title = extractJsonStringValue(metaBody, "title")
                ?.takeIf { it.isNotBlank() }
                ?: "Dailymotion $videoId"
            val mp4Url = extractDailymotionMp4Url(metaBody)
            if (mp4Url != null) {
                return ResolvedAudio(
                    id = "dm_$videoId",
                    title = title,
                    streamUrl = mp4Url,
                    extension = detectExtension(mp4Url, "mp4"),
                    requestHeaders = buildPlaybackHeaders(
                        referer = "https://www.dailymotion.com/",
                        cookieHeader = metaFetch.mergedCookieHeader
                    ),
                    sourceTag = PlaylistSource.DAILYMOTION.name
                )
            }
            val hasHlsOnly = metaBody.contains(".m3u8", ignoreCase = true) ||
                metaBody.contains("application/x-mpegURL", ignoreCase = true)
            if (hasHlsOnly) {
                throw PlatformBlockedException(
                    MediaPlatform.DAILYMOTION,
                    "Dailymotion only offers an HLS stream for this video; direct offline download is unsupported. Use Test Link or In-App Playback."
                )
            }
        }

        val pageFetch = fetchWithRedirects(
            startUrl = canonicalUrl,
            platform = MediaPlatform.DAILYMOTION,
            client = client,
            cookieProvider = cookieProvider,
            referer = "https://www.dailymotion.com/",
            isCancelled = isCancelled
        )
        if (pageFetch.statusCode == 404) {
            throw MediaUnavailableException(MediaPlatform.DAILYMOTION)
        }
        if (pageFetch.statusCode == 401 || pageFetch.statusCode == 403) {
            throw SignInRequiredException(MediaPlatform.DAILYMOTION)
        }
        if (pageFetch.statusCode == 429) {
            throw PlatformBlockedException(MediaPlatform.DAILYMOTION)
        }
        return extractDailymotionFromHtml(
            html = pageFetch.body,
            fallbackId = "dm_$videoId",
            mergedCookie = pageFetch.mergedCookieHeader
        )
    }

    private fun extractDailymotionFromHtml(
        html: String,
        fallbackId: String,
        mergedCookie: String
    ): ResolvedAudio {
        val streamUrl = extractBestMediaUrlFromHtml(html)
        if (streamUrl != null) {
            val title = extractTitleFromHtml(html) ?: "Dailymotion Video"
            return ResolvedAudio(
                id = fallbackId,
                title = title,
                streamUrl = streamUrl,
                extension = detectExtension(streamUrl, "mp4"),
                requestHeaders = buildPlaybackHeaders(
                    referer = "https://www.dailymotion.com/",
                    cookieHeader = mergedCookie
                ),
                sourceTag = PlaylistSource.DAILYMOTION.name
            )
        }
        val lower = html.lowercase()
        when {
            lower.contains("sign in") || lower.contains("password protected") ||
                lower.contains("private video") || lower.contains("explicit") ->
                throw SignInRequiredException(MediaPlatform.DAILYMOTION)
            lower.contains("captcha") || lower.contains("cloudflare") || lower.contains(".m3u8") ->
                throw PlatformBlockedException(MediaPlatform.DAILYMOTION)
            else -> throw MediaUnavailableException(MediaPlatform.DAILYMOTION)
        }
    }

    private fun checkDailymotionMetadataErrors(metaBody: String) {
        val errorObject = extractJsonObjectBody(metaBody, "error")
        val errorString = if (errorObject == null) extractJsonStringValue(metaBody, "error") else null
        if (errorObject == null && errorString.isNullOrBlank()) return

        val errorMsg = if (errorObject != null) {
            extractJsonStringValue(errorObject, "message")
                ?: extractJsonStringValue(errorObject, "raw_message")
                ?: extractJsonStringValue(errorObject, "title")
                ?: ""
        } else {
            errorString.orEmpty()
        }
        val errorType = if (errorObject != null) {
            extractJsonStringValue(errorObject, "type").orEmpty()
        } else {
            ""
        }
        val errorCode = if (errorObject != null) {
            extractJsonStringValue(errorObject, "code")
                ?: Regex("\"code\"\\s*:\\s*(\\d+)").find(errorObject)?.groupValues?.getOrNull(1)
                ?: ""
        } else {
            ""
        }
        val lower = "$errorMsg $errorType $errorCode".lowercase()
        when {
            lower.contains("not found") || lower.contains("not_found") ||
                lower.contains("deleted") || lower.contains("unavailable") ||
                lower.contains("removed") || lower.contains("does not exist") ||
                errorCode == "404" ->
                throw MediaUnavailableException(
                    MediaPlatform.DAILYMOTION,
                    errorMsg.ifBlank { MediaUnavailableException(MediaPlatform.DAILYMOTION).message }
                )
            lower.contains("geo") || lower.contains("blocked") || lower.contains("copyright") ->
                throw PlatformBlockedException(
                    MediaPlatform.DAILYMOTION,
                    errorMsg.ifBlank { PlatformBlockedException(MediaPlatform.DAILYMOTION).message }
                )
            lower.contains("private") || lower.contains("password") ||
                lower.contains("login") || lower.contains("sign in") ||
                lower.contains("signin") || lower.contains("explicit") ||
                lower.contains("adult") || lower.contains("age_restricted") ||
                lower.contains("age-restricted") || lower.contains("age gate") ||
                lower.contains("age-gate") || lower.contains("auth_required") ||
                lower.contains("unauthorized") || lower.contains("unauthenticated") ||
                Regex("(?<![a-z])age(?![a-z])").containsMatchIn(lower) ||
                Regex("(?<![a-z])auth(?:enticat\\w*|oriz\\w*|orised)?(?![a-z])").containsMatchIn(lower) ||
                errorCode == "401" || errorCode == "403" ->
                throw SignInRequiredException(
                    MediaPlatform.DAILYMOTION,
                    errorMsg.ifBlank { SignInRequiredException(MediaPlatform.DAILYMOTION).message }
                )
        }
    }

    private fun resolveTikTok(
        url: String,
        client: OkHttpClient,
        cookieProvider: (String) -> String?,
        isCancelled: () -> Boolean = { false }
    ): ResolvedAudio {
        val fetch = fetchWithRedirects(
            startUrl = url,
            platform = MediaPlatform.TIKTOK,
            client = client,
            cookieProvider = cookieProvider,
            referer = "https://www.tiktok.com/",
            isCancelled = isCancelled
        )

        if (fetch.statusCode == 404) {
            throw MediaUnavailableException(MediaPlatform.TIKTOK)
        }
        if (fetch.statusCode == 401) {
            throw SignInRequiredException(MediaPlatform.TIKTOK)
        }
        if (fetch.statusCode == 403 || fetch.statusCode == 429) {
            throw PlatformBlockedException(MediaPlatform.TIKTOK)
        }

        val finalLower = fetch.finalUrl.lowercase()
        if (finalLower.contains("/login")) {
            throw SignInRequiredException(MediaPlatform.TIKTOK)
        }

        val html = fetch.body
        val streamUrl = extractTikTokStreamUrl(html)
        if (streamUrl != null) {
            val videoId = extractRegexGroup(fetch.finalUrl, Regex("/(?:video|v)/(\\d+)"))
                ?: sanitizeId(fetch.finalUrl, "tiktok")
            val title = extractJsonStringValue(html, "desc")
                ?.takeIf { it.isNotBlank() }
                ?: extractTitleFromHtml(html)
                ?: "TikTok $videoId"
            return ResolvedAudio(
                id = "tt_$videoId",
                title = title,
                streamUrl = streamUrl,
                extension = detectExtension(streamUrl, "mp4"),
                requestHeaders = buildPlaybackHeaders(
                    referer = "https://www.tiktok.com/",
                    cookieHeader = fetch.mergedCookieHeader
                ),
                sourceTag = PlaylistSource.TIKTOK.name
            )
        }

        val lower = html.lowercase()
        when {
            lower.contains("captcha") || lower.contains("verify-bar") ||
                lower.contains("secsdk-captcha") || lower.contains("slide to verify") ->
                throw PlatformBlockedException(MediaPlatform.TIKTOK)
            lower.contains("log in to tiktok") || lower.contains("login-modal") ||
                lower.contains("private_account") || lower.contains("video is private") ||
                lower.contains("\"statuscode\":10222") ->
                throw SignInRequiredException(MediaPlatform.TIKTOK)
            lower.contains("item doesn't exist") || lower.contains("video currently unavailable") ||
                lower.contains("\"statuscode\":10204") || lower.contains("\"statuscode\":10216") ->
                throw MediaUnavailableException(MediaPlatform.TIKTOK)
            lower.contains(".m3u8") ->
                throw PlatformBlockedException(
                    MediaPlatform.TIKTOK,
                    "TikTok only served an adaptive HLS stream; direct offline download is blocked. Use In-App Playback."
                )
            else -> throw PlatformBlockedException(MediaPlatform.TIKTOK)
        }
    }

    private fun resolveFacebook(
        url: String,
        client: OkHttpClient,
        cookieProvider: (String) -> String?,
        isCancelled: () -> Boolean = { false }
    ): ResolvedAudio {
        val fetch = fetchWithRedirects(
            startUrl = url,
            platform = MediaPlatform.FACEBOOK,
            client = client,
            cookieProvider = cookieProvider,
            referer = "https://www.facebook.com/",
            isCancelled = isCancelled
        )

        val finalLower = fetch.finalUrl.lowercase()
        if (finalLower.contains("/login") || finalLower.contains("login.php")) {
            throw SignInRequiredException(MediaPlatform.FACEBOOK)
        }
        if (finalLower.contains("/checkpoint")) {
            throw PlatformBlockedException(MediaPlatform.FACEBOOK)
        }
        if (fetch.statusCode == 404) {
            throw MediaUnavailableException(MediaPlatform.FACEBOOK)
        }
        if (fetch.statusCode == 401 || fetch.statusCode == 403) {
            throw SignInRequiredException(MediaPlatform.FACEBOOK)
        }
        if (fetch.statusCode == 429) {
            throw PlatformBlockedException(MediaPlatform.FACEBOOK)
        }

        val html = fetch.body
        val streamUrl = extractFacebookStreamUrl(html)
        if (streamUrl != null) {
            val videoId = extractFacebookVideoId(fetch.finalUrl)
                ?: extractFacebookVideoId(url)
                ?: sanitizeId(fetch.finalUrl, "fb_video")
            val title = extractTitleFromHtml(html) ?: "Facebook Video $videoId"
            return ResolvedAudio(
                id = "fb_$videoId",
                title = title,
                streamUrl = streamUrl,
                extension = detectExtension(streamUrl, "mp4"),
                requestHeaders = buildPlaybackHeaders(
                    referer = "https://www.facebook.com/",
                    cookieHeader = fetch.mergedCookieHeader
                ),
                sourceTag = PlaylistSource.FACEBOOK.name
            )
        }

        val lower = html.lowercase()
        when {
            lower.contains("login_form") || lower.contains("log in to facebook") ||
                lower.contains("log into facebook") || lower.contains("you must log in") ||
                lower.contains("m_login_email") || lower.contains("mbasic_login_button") ->
                throw SignInRequiredException(MediaPlatform.FACEBOOK)
            lower.contains("checkpoint") || lower.contains("security check") ||
                lower.contains("temporarily blocked") || lower.contains("rate limit") ->
                throw PlatformBlockedException(MediaPlatform.FACEBOOK)
            lower.contains("this content isn't available") ||
                lower.contains("video may have been removed") ||
                lower.contains("page not found") ->
                throw MediaUnavailableException(MediaPlatform.FACEBOOK)
            lower.contains(".m3u8") || lower.contains(".mpd") ->
                throw PlatformBlockedException(
                    MediaPlatform.FACEBOOK,
                    "Facebook only served an adaptive stream for this video. Use Test Link or In-App Playback."
                )
            else -> throw PlatformBlockedException(MediaPlatform.FACEBOOK)
        }
    }

    internal data class HttpFetchResult(
        val finalUrl: String,
        val statusCode: Int,
        val body: String,
        val mergedCookieHeader: String
    )

    internal fun fetchWithRedirects(
        startUrl: String,
        platform: MediaPlatform,
        client: OkHttpClient,
        cookieProvider: (String) -> String?,
        referer: String,
        acceptHeader: String = "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
        isCancelled: () -> Boolean = { false }
    ): HttpFetchResult {
        var currentUrl = startUrl
        val responseCookies = LinkedHashMap<String, String>()

        for (hop in 0..MAX_REDIRECTS) {
            if (isCancelled()) {
                throw java.util.concurrent.CancellationException("Download cancelled")
            }
            val cookieHeader = buildMergedCookieHeader(
                url = currentUrl,
                platform = platform,
                cookieProvider = cookieProvider,
                extraCookies = responseCookies
            )
            val reqBuilder = Request.Builder()
                .url(currentUrl)
                .header("User-Agent", BROWSER_USER_AGENT)
                .header("Accept", acceptHeader)
                .header("Accept-Language", "en-US,en;q=0.9")
                .header("Referer", referer)

            if (cookieHeader.isNotBlank()) {
                reqBuilder.header("Cookie", cookieHeader)
            }

            client.newCall(reqBuilder.build()).execute().use { resp ->
                if (isCancelled()) {
                    throw java.util.concurrent.CancellationException("Download cancelled")
                }
                for (setCookie in resp.headers("Set-Cookie")) {
                    val pair = setCookie.substringBefore(';').trim()
                    val eqIdx = pair.indexOf('=')
                    if (eqIdx > 0) {
                        responseCookies[pair.substring(0, eqIdx).trim()] = pair.substring(eqIdx + 1).trim()
                    }
                }

                val code = resp.code
                val location = resp.header("Location")?.trim().orEmpty()
                if (code in setOf(301, 302, 303, 307, 308) && location.isNotEmpty()) {
                    if (hop >= MAX_REDIRECTS) {
                        throw IOException("Too many redirects while resolving $startUrl")
                    }
                    currentUrl = try {
                        URI(currentUrl).resolve(location).toString()
                    } catch (_: Exception) {
                        location
                    }
                    return@use
                }

                val resolvedFinalUrl = resp.request.url.toString().ifBlank { currentUrl }
                val finalCookieHeader = buildMergedCookieHeader(
                    url = resolvedFinalUrl,
                    platform = platform,
                    cookieProvider = cookieProvider,
                    extraCookies = responseCookies
                )
                return HttpFetchResult(
                    finalUrl = resolvedFinalUrl,
                    statusCode = code,
                    body = resp.body?.string().orEmpty(),
                    mergedCookieHeader = finalCookieHeader
                )
            }
        }

        throw IOException("Too many redirects while resolving $startUrl")
    }

    private fun platformCookieOrigins(platform: MediaPlatform?): List<String> = when (platform) {
        MediaPlatform.TIKTOK -> listOf("https://www.tiktok.com/", "https://m.tiktok.com/")
        MediaPlatform.DAILYMOTION -> listOf("https://www.dailymotion.com/")
        MediaPlatform.FACEBOOK -> listOf(
            "https://www.facebook.com/",
            "https://m.facebook.com/",
            "https://mbasic.facebook.com/"
        )
        MediaPlatform.YOUTUBE -> listOf("https://www.youtube.com/")
        MediaPlatform.SPOTIFY -> listOf("https://open.spotify.com/")
        null -> emptyList()
    }

    private fun collectCookiesForUrl(
        url: String,
        platform: MediaPlatform?,
        cookieProvider: (String) -> String?
    ): String {
        val cookieMap = LinkedHashMap<String, String>()
        val candidates = listOf(url) + platformCookieOrigins(platform)
        for (candidate in candidates) {
            val raw = cookieProvider(candidate)?.trim().orEmpty()
            if (raw.isEmpty()) continue
            parseCookiePairsInto(raw, cookieMap)
        }
        return cookieMap.entries.joinToString("; ") { "${it.key}=${it.value}" }
    }

    private fun buildMergedCookieHeader(
        url: String,
        platform: MediaPlatform?,
        cookieProvider: (String) -> String?,
        extraCookies: Map<String, String>
    ): String {
        val cookieMap = LinkedHashMap<String, String>()
        val base = collectCookiesForUrl(url, platform, cookieProvider)
        if (base.isNotBlank()) {
            parseCookiePairsInto(base, cookieMap)
        }
        for ((k, v) in extraCookies) {
            cookieMap[k] = v
        }
        return cookieMap.entries.joinToString("; ") { "${it.key}=${it.value}" }
    }

    private fun parseCookiePairsInto(raw: String, dest: MutableMap<String, String>) {
        for (segment in raw.split(";")) {
            val trimmed = segment.trim()
            val eqIdx = trimmed.indexOf('=')
            if (eqIdx > 0) {
                val key = trimmed.substring(0, eqIdx).trim()
                val value = trimmed.substring(eqIdx + 1).trim()
                if (key.isNotEmpty()) {
                    dest[key] = value
                }
            }
        }
    }

    private fun buildPlaybackHeaders(referer: String, cookieHeader: String): Map<String, String> {
        val map = LinkedHashMap<String, String>()
        map["User-Agent"] = BROWSER_USER_AGENT
        map["Referer"] = referer
        if (cookieHeader.isNotBlank()) {
            map["Cookie"] = cookieHeader
        }
        return map
    }

    internal fun extractDailymotionId(url: String): String? {
        val uri = parseUriOrNull(url) ?: return null
        val host = uri.host?.lowercase().orEmpty()
        val segments = uri.path.orEmpty().split('/').filter { it.isNotBlank() }
        if (segments.isEmpty()) return null
        val rawSegment = when {
            host == "dai.ly" -> segments[0]
            segments[0] == "video" && segments.size >= 2 -> segments[1]
            segments[0] == "embed" && segments.size >= 3 && segments[1] == "video" -> segments[2]
            else -> null
        } ?: return null
        val cleaned = rawSegment.substringBefore('_').substringBefore('?')
        return cleaned.takeIf { it.isNotBlank() }
    }

    internal fun extractFacebookVideoId(url: String): String? {
        val uri = parseUriOrNull(url)
        if (uri != null) {
            val query = uri.rawQuery.orEmpty()
            for (param in listOf("v", "story_fbid")) {
                val value = query.split("&").firstNotNullOfOrNull { part ->
                    val eq = part.indexOf('=')
                    if (eq > 0 && part.substring(0, eq) == param) {
                        part.substring(eq + 1).takeIf { it.isNotBlank() }
                    } else {
                        null
                    }
                }
                if (value != null) return value
            }
        }
        return extractRegexGroup(url, Regex("/(?:videos|reel|reels)/(\\d+)"))
            ?: extractRegexGroup(url, Regex("fb\\.watch/([A-Za-z0-9_-]+)"))
    }

    internal fun extractDailymotionMp4Url(metaBody: String): String? {
        val regex = Regex("""https?:\\?/\\?/[^"'\s\\<>]+\.mp4[^"'\s\\<>]*""", RegexOption.IGNORE_CASE)
        val escapedMatches = Regex("\"url\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)+)\"")
            .findAll(metaBody)
            .mapNotNull { match ->
                val candidate = unescapeJsonString(match.groupValues[1])
                if (isProgressiveMediaUrl(candidate) && candidate.contains(".mp4", ignoreCase = true)) {
                    candidate
                } else {
                    null
                }
            }
            .toList()
        if (escapedMatches.isNotEmpty()) {
            return escapedMatches.last()
        }
        val rawMatch = regex.findAll(metaBody)
            .map { unescapeJsonString(it.value) }
            .firstOrNull { isProgressiveMediaUrl(it) }
        return rawMatch
    }

    internal fun extractTikTokStreamUrl(html: String): String? {
        val jsonKeys = listOf("playAddr", "downloadAddr", "PlayAddr", "play_addr", "download_addr")
        for (key in jsonKeys) {
            for (candidate in extractAllJsonStringValues(html, key)) {
                val cleaned = unescapeJsonString(candidate)
                if (isProgressiveMediaUrl(cleaned)) {
                    return cleaned
                }
            }
        }
        val addrObjectKeys = listOf("PlayAddr", "playAddr", "play_addr", "downloadAddr", "download_addr")
        val urlListRegex = Regex("\"(?:UrlList|url_list)\"\\s*:\\s*\\[([^\\]]+)\\]")
        val itemRegex = Regex("\"((?:[^\"\\\\]|\\\\.)+)\"")
        for (key in addrObjectKeys) {
            for (objBody in extractAllJsonObjectBodies(html, key)) {
                for (urlListMatch in urlListRegex.findAll(objBody)) {
                    val listContent = urlListMatch.groupValues[1]
                    for (m in itemRegex.findAll(listContent)) {
                        val cleaned = unescapeJsonString(m.groupValues[1])
                        if (isProgressiveMediaUrl(cleaned)) return cleaned
                    }
                }
            }
        }
        return extractBestMediaUrlFromHtml(html)
    }

    internal fun extractFacebookStreamUrl(html: String): String? {
        val jsonKeys = listOf(
            "browser_native_hd_url",
            "playable_url_quality_hd",
            "hd_src_no_ratelimit",
            "hd_src",
            "browser_native_sd_url",
            "playable_url",
            "sd_src_no_ratelimit",
            "sd_src"
        )
        for (key in jsonKeys) {
            for (candidate in extractAllJsonStringValues(html, key)) {
                val cleaned = unescapeJsonString(candidate)
                if (isProgressiveMediaUrl(cleaned)) {
                    return cleaned
                }
            }
        }
        return extractBestMediaUrlFromHtml(html)
    }

    private fun extractBestMediaUrlFromHtml(html: String): String? {
        val metaKeys = listOf("og:video:secure_url", "og:video:url", "og:video", "twitter:player:stream")
        for (metaKey in metaKeys) {
            val content = extractMetaContent(html, metaKey)
            if (content != null) {
                val cleaned = unescapeHtmlAndJson(content)
                if (isProgressiveMediaUrl(cleaned)) {
                    return cleaned
                }
            }
        }
        val directMp4 = Regex("""https?://[^\s"'<>\\]+\.mp4(?:\?[^\s"'<>\\]*)?""", RegexOption.IGNORE_CASE)
            .find(html)
            ?.value
            ?.let(::unescapeHtmlAndJson)
        if (directMp4 != null && isProgressiveMediaUrl(directMp4)) {
            return directMp4
        }
        return null
    }

    private val nonMediaExtensions = listOf(
        ".m3u8", ".mpd",
        ".jpg", ".jpeg", ".png", ".webp", ".gif", ".svg", ".ico",
        ".css", ".js", ".html", ".htm"
    )

    private fun isProgressiveMediaUrl(url: String): Boolean {
        val trimmed = url.trim()
        if (!trimmed.startsWith("http://", ignoreCase = true) &&
            !trimmed.startsWith("https://", ignoreCase = true)
        ) {
            return false
        }
        val lower = trimmed.lowercase()
        if (lower.contains(".m3u8") || lower.contains(".mpd")) return false
        val pathLower = (parseUriOrNull(trimmed)?.path ?: trimmed.substringBefore('?').substringBefore('#')).lowercase()
        if (nonMediaExtensions.any { pathLower.endsWith(it) }) return false
        if (pathLower.contains("/embed/") || pathLower.endsWith("/embed")) return false
        return true
    }

    internal fun extractTitleFromHtml(html: String): String? {
        val ogTitle = extractMetaContent(html, "og:title")
            ?: extractMetaContent(html, "twitter:title")
        if (!ogTitle.isNullOrBlank()) {
            return unescapeHtmlAndJson(ogTitle).trim()
        }
        val titleMatch = Regex("""<title[^>]*>([^<]+)</title>""", RegexOption.IGNORE_CASE).find(html)
        return titleMatch?.groupValues?.getOrNull(1)?.let(::unescapeHtmlAndJson)?.trim()?.takeIf { it.isNotEmpty() }
    }

    internal fun extractMetaContent(html: String, key: String): String? {
        val escapedKey = Regex.escape(key)
        val keyAttr = """\b(?:property|name)\s*=\s*(?:"$escapedKey"|'$escapedKey')"""
        val contentAttr = """\bcontent\s*=\s*(?:"([^"]*)"|'([^']*)')"""
        val forward = Regex("""<meta\b[^>]*$keyAttr[^>]*$contentAttr""", RegexOption.IGNORE_CASE)
        forward.find(html)?.let { match ->
            val value = match.groupValues[1].ifEmpty { match.groupValues[2] }
            if (value.isNotEmpty()) return value
        }

        val backward = Regex("""<meta\b[^>]*$contentAttr[^>]*$keyAttr""", RegexOption.IGNORE_CASE)
        backward.find(html)?.let { match ->
            val value = match.groupValues[1].ifEmpty { match.groupValues[2] }
            if (value.isNotEmpty()) return value
        }
        return null
    }

    private fun extractJsonObjectBody(text: String, key: String): String? {
        return extractAllJsonObjectBodies(text, key).firstOrNull()
    }

    private fun extractAllJsonObjectBodies(text: String, key: String): List<String> {
        val escapedKey = Regex.escape(key)
        val keyRegex = Regex("\"$escapedKey\"\\s*:\\s*")
        val results = ArrayList<String>()
        for (match in keyRegex.findAll(text)) {
            var idx = match.range.last + 1
            while (idx < text.length && text[idx].isWhitespace()) idx++
            if (idx >= text.length || text[idx] != '{') continue
            var depth = 0
            var inString = false
            var escaped = false
            val start = idx
            while (idx < text.length) {
                val c = text[idx]
                if (inString) {
                    if (escaped) {
                        escaped = false
                    } else if (c == '\\') {
                        escaped = true
                    } else if (c == '"') {
                        inString = false
                    }
                } else {
                    when (c) {
                        '"' -> inString = true
                        '{' -> depth++
                        '}' -> {
                            depth--
                            if (depth == 0) {
                                results.add(text.substring(start, idx + 1))
                                break
                            }
                        }
                    }
                }
                idx++
            }
        }
        return results
    }

    internal fun extractJsonStringValue(text: String, key: String): String? {
        val escapedKey = Regex.escape(key)
        val match = Regex("\"$escapedKey\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"").find(text)
            ?: return null
        return unescapeJsonString(match.groupValues[1])
    }

    internal fun extractAllJsonStringValues(text: String, key: String): List<String> {
        val escapedKey = Regex.escape(key)
        return Regex("\"$escapedKey\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"")
            .findAll(text)
            .map { it.groupValues[1] }
            .toList()
    }

    internal fun unescapeJsonString(raw: String): String {
        val sb = StringBuilder(raw.length)
        var i = 0
        while (i < raw.length) {
            val c = raw[i]
            if (c == '\\' && i + 1 < raw.length) {
                val next = raw[i + 1]
                when (next) {
                    '\\' -> { sb.append('\\'); i += 2 }
                    '/' -> { sb.append('/'); i += 2 }
                    '"' -> { sb.append('"'); i += 2 }
                    'n' -> { sb.append('\n'); i += 2 }
                    'r' -> { sb.append('\r'); i += 2 }
                    't' -> { sb.append('\t'); i += 2 }
                    'u' -> {
                        if (i + 5 < raw.length) {
                            val hex = raw.substring(i + 2, i + 6)
                            val code = hex.toIntOrNull(16)
                            if (code != null) {
                                sb.append(code.toChar())
                                i += 6
                                continue
                            }
                        }
                        sb.append(c)
                        i++
                    }
                    else -> { sb.append(next); i += 2 }
                }
            } else {
                sb.append(c)
                i++
            }
        }
        return unescapeHtmlAndJson(sb.toString())
    }

    private fun unescapeHtmlAndJson(raw: String): String {
        return raw
            .replace("&amp;", "&")
            .replace("&quot;", "\"")
            .replace("&#39;", "'")
            .replace("&#x27;", "'")
            .replace("&lt;", "<")
            .replace("&gt;", ">")
    }

    private fun detectExtension(url: String, fallback: String): String {
        val path = parseUriOrNull(url)?.path?.lowercase().orEmpty()
        return when {
            path.endsWith(".m4a") -> "m4a"
            path.endsWith(".mp3") -> "mp3"
            path.endsWith(".webm") -> "webm"
            path.endsWith(".opus") -> "opus"
            path.endsWith(".mp4") -> "mp4"
            else -> fallback
        }
    }

    private fun extractRegexGroup(text: String, regex: Regex): String? {
        return regex.find(text)?.groupValues?.getOrNull(1)?.takeIf { it.isNotBlank() }
    }

    private fun parseUriOrNull(raw: String): URI? = try {
        URI(raw.trim())
    } catch (_: Exception) {
        null
    }

    private fun sanitizeId(raw: String, prefix: String): String {
        val clean = YouTubeAudioExtractor.sanitizeFileName(raw)
        return "${prefix}_$clean".take(48)
    }
}
