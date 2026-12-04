package com.torchtube.automator

import android.content.Context
import android.net.Uri
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.RequestBody.Companion.toRequestBody
import org.schabi.newpipe.extractor.NewPipe
import org.schabi.newpipe.extractor.ServiceList
import org.schabi.newpipe.extractor.downloader.Downloader
import org.schabi.newpipe.extractor.downloader.Request
import org.schabi.newpipe.extractor.downloader.Response
import org.schabi.newpipe.extractor.exceptions.ExtractionException
import org.schabi.newpipe.extractor.exceptions.ReCaptchaException
import org.schabi.newpipe.extractor.playlist.PlaylistInfo
import org.schabi.newpipe.extractor.stream.DeliveryMethod
import org.schabi.newpipe.extractor.stream.StreamInfo
import org.schabi.newpipe.extractor.stream.StreamInfoItem
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.URI
import java.util.concurrent.CancellationException
import java.util.concurrent.TimeUnit

data class AudioStreamCandidate(
    val url: String,
    val formatSuffix: String,
    val bitrateKbps: Int
)

data class ResolvedAudio(
    val id: String,
    val title: String,
    val streamUrl: String,
    val extension: String,
    val requestHeaders: Map<String, String> = emptyMap(),
    val sourceTag: String = PlaylistSource.YOUTUBE.name
)

internal class OkHttpNewPipeDownloader(
    private val client: OkHttpClient
) : Downloader() {

    override fun execute(request: Request): Response {
        val method = request.httpMethod()
        val bodyBytes = request.dataToSend()
        val contentTypeHeader = request.headers().entries
            .firstOrNull { it.key.equals("Content-Type", ignoreCase = true) }
            ?.value
            ?.firstOrNull { it.isNotBlank() }
        val mediaType = contentTypeHeader?.toMediaTypeOrNull()

        val requestBody = when {
            bodyBytes != null -> bodyBytes.toRequestBody(mediaType)
            method.equals("POST", ignoreCase = true) || method.equals("PUT", ignoreCase = true) ->
                ByteArray(0).toRequestBody(mediaType)
            else -> null
        }

        val builder = okhttp3.Request.Builder()
            .url(request.url())
            .method(method, requestBody)

        val hasUserAgent = request.headers().entries.any {
            it.key.equals("User-Agent", ignoreCase = true) && it.value.any { v -> v.isNotBlank() }
        }
        if (!hasUserAgent) {
            builder.header("User-Agent", YouTubeAudioExtractor.DEFAULT_USER_AGENT)
        }

        val hasAcceptLanguage = request.headers().entries.any {
            it.key.equals("Accept-Language", ignoreCase = true) && it.value.any { v -> v.isNotBlank() }
        }
        if (!hasAcceptLanguage) {
            Request.getHeadersFromLocalization(request.localization()).forEach { (key, values) ->
                for (value in values) {
                    builder.addHeader(key, value)
                }
            }
        }

        for ((key, values) in request.headers()) {
            if (values.isEmpty()) continue
            builder.removeHeader(key)
            for (value in values) {
                builder.addHeader(key, value)
            }
        }

        client.newCall(builder.build()).execute().use { resp ->
            if (resp.code == 429) {
                throw ReCaptchaException("reCaptcha Challenge requested", request.url())
            }
            val responseBody = resp.body?.string()
            val latestUrl = resp.request.url.toString()
            return Response(
                resp.code,
                resp.message,
                resp.headers.toMultimap(),
                responseBody,
                latestUrl
            )
        }
    }
}

object YouTubeAudioExtractor {
    const val MAX_PLAYLIST_CACHE_ITEMS = 20

    internal const val DEFAULT_USER_AGENT =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0"

    private val PLAYLIST_ID_REGEX = Regex("^[A-Za-z0-9_-]{10,}$")

    @Volatile
    private var initialized = false

    @Volatile
    internal var customHttpClient: OkHttpClient? = null

    @Volatile
    internal var customDownloaderFactory: ((OkHttpClient) -> Downloader)? = null

    private val defaultHttpClient: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(25, TimeUnit.SECONDS)
            .followRedirects(true)
            .build()
    }

    private val activeHttpClient: OkHttpClient
        get() = customHttpClient ?: defaultHttpClient

    internal fun resetForTesting(
        downloaderFactory: ((OkHttpClient) -> Downloader)? = null,
        httpClient: OkHttpClient? = null
    ) {
        synchronized(this) {
            initialized = false
            customDownloaderFactory = downloaderFactory
            customHttpClient = httpClient
        }
    }

    private fun ensureInitialized() {
        if (initialized) return
        synchronized(this) {
            if (!initialized) {
                val client = activeHttpClient
                val downloader = customDownloaderFactory?.invoke(client)
                    ?: OkHttpNewPipeDownloader(client)
                NewPipe.init(downloader)
                initialized = true
            }
        }
    }

    fun pickBestAudioStream(candidates: List<AudioStreamCandidate>): AudioStreamCandidate? {
        val valid = candidates.filter { it.url.isNotBlank() }
        if (valid.isEmpty()) return null

        val m4a = valid.filter {
            val fmt = it.formatSuffix.lowercase()
            fmt == "m4a" || fmt == "mp4"
        }.maxByOrNull { it.bitrateKbps }
        if (m4a != null) return m4a

        val webm = valid.filter {
            val fmt = it.formatSuffix.lowercase()
            fmt == "webm" || fmt == "opus"
        }.maxByOrNull { it.bitrateKbps }
        if (webm != null) return webm

        return valid.maxByOrNull { it.bitrateKbps }
    }

    fun sanitizeFileName(raw: String): String {
        val cleaned = raw.trim()
            .replace(Regex("[^A-Za-z0-9_-]"), "_")
            .trim('_')
            .take(48)
        return cleaned.ifEmpty { "yt_audio" }
    }

    fun capPlaylistUrls(urls: List<String>, maxItems: Int = MAX_PLAYLIST_CACHE_ITEMS): List<String> {
        if (maxItems <= 0) return emptyList()
        return urls.filter { it.isNotBlank() }.distinct().take(maxItems)
    }

    fun isYouTubePlaylistUrl(url: String): Boolean {
        val trimmed = url.trim()
        if (!UrlValidator.isValidYouTubeUrl(trimmed)) return false
        val uri = try {
            URI(trimmed)
        } catch (_: Exception) {
            return false
        }
        val host = uri.host?.lowercase() ?: return false
        if (host == "youtu.be") return false
        val path = uri.path.orEmpty().lowercase().trimEnd('/')
        if (path != "/watch" && path != "/playlist") return false
        val query = uri.rawQuery.orEmpty()
        val listId = query.split("&").firstNotNullOfOrNull { part ->
            val eq = part.indexOf('=')
            if (eq > 0 && part.substring(0, eq) == "list") {
                part.substring(eq + 1)
            } else {
                null
            }
        } ?: return false
        return PLAYLIST_ID_REGEX.matches(listId)
    }

    internal fun extractWatchVideoId(url: String): String? {
        val trimmed = url.trim()
        if (!UrlValidator.isValidYouTubeUrl(trimmed)) return null
        val uri = try {
            URI(trimmed)
        } catch (_: Exception) {
            return null
        }
        val host = uri.host?.lowercase() ?: return null
        val path = uri.path.orEmpty().trimEnd('/')
        if (host == "youtu.be") {
            val id = path.trim('/')
            return id.ifBlank { null }
        }
        val query = uri.rawQuery.orEmpty()
        val vParam = query.split("&").firstNotNullOfOrNull { part ->
            val eq = part.indexOf('=')
            if (eq > 0 && part.substring(0, eq) == "v") {
                part.substring(eq + 1).takeIf { it.isNotBlank() }
            } else {
                null
            }
        }
        if (vParam != null) return vParam
        val segments = path.split('/').filter { it.isNotBlank() }
        if (segments.size >= 2 && (segments[0] == "shorts" || segments[0] == "live" || segments[0] == "embed")) {
            return segments[1]
        }
        return null
    }

    internal fun hasWatchVideoId(url: String): Boolean = extractWatchVideoId(url) != null

    fun resolveAudioTrack(url: String): ResolvedAudio {
        ensureInitialized()
        val trimmedUrl = url.trim()
        val info = StreamInfo.getInfo(ServiceList.YouTube, trimmedUrl)
        return selectResolvedAudioFromInfo(info, fallbackLabel = trimmedUrl)
    }

    internal fun selectResolvedAudioFromInfo(
        info: StreamInfo,
        fallbackLabel: String = ""
    ): ResolvedAudio {
        val audioCandidates = info.audioStreams.orEmpty()
            .filter { it.isUrl && it.deliveryMethod == DeliveryMethod.PROGRESSIVE_HTTP }
            .mapNotNull { stream ->
                val streamUrl = stream.content
                if (streamUrl.isBlank()) return@mapNotNull null
                val suffix = stream.format?.suffix?.lowercase()?.ifBlank { "m4a" } ?: "m4a"
                AudioStreamCandidate(
                    url = streamUrl,
                    formatSuffix = suffix,
                    bitrateKbps = stream.averageBitrate.coerceAtLeast(0)
                )
            }

        @Suppress("DEPRECATION")
        val muxedFallbackCandidates by lazy {
            info.videoStreams.orEmpty()
                .filter {
                    it.isUrl &&
                        it.deliveryMethod == DeliveryMethod.PROGRESSIVE_HTTP &&
                        !it.isVideoOnly
                }
                .mapNotNull { stream ->
                    val streamUrl = stream.content
                    if (streamUrl.isBlank()) return@mapNotNull null
                    val suffix = stream.format?.suffix?.lowercase()?.ifBlank { "mp4" } ?: "mp4"
                    AudioStreamCandidate(
                        url = streamUrl,
                        formatSuffix = suffix,
                        bitrateKbps = stream.bitrate.coerceAtLeast(0)
                    )
                }
        }

        val best = pickBestAudioStream(audioCandidates)
            ?: pickBestAudioStream(muxedFallbackCandidates)
            ?: throw ExtractionException(
                "No progressive HTTP audio stream found for ${info.name.orEmpty().ifBlank { fallbackLabel }}"
            )

        return ResolvedAudio(
            id = info.id.orEmpty().ifBlank { sanitizeFileName(info.name.orEmpty()) },
            title = info.name.orEmpty().ifBlank { "YouTube Audio" },
            streamUrl = best.url,
            extension = best.formatSuffix.ifBlank { "m4a" }
        )
    }

    fun resolvePlaylistVideoUrls(
        url: String,
        maxItems: Int = MAX_PLAYLIST_CACHE_ITEMS
    ): List<String> {
        ensureInitialized()
        val info = PlaylistInfo.getInfo(ServiceList.YouTube, url.trim())
        val rawUrls = info.relatedItems.orEmpty()
            .filterIsInstance<StreamInfoItem>()
            .mapNotNull { it.url?.trim() }
            .filter { it.isNotBlank() }
        return capPlaylistUrls(rawUrls, maxItems)
    }

    fun getOfflineAudioDir(context: Context): File {
        return File(context.applicationContext.filesDir, "offline_audio").apply {
            if (!exists()) mkdirs()
        }
    }

    fun findCachedTrackFile(context: Context, videoId: String): File? {
        return findCachedTrackFileInDir(getOfflineAudioDir(context), videoId)
    }

    internal fun findCachedTrackFileInDir(dir: File, videoId: String): File? {
        val safeId = sanitizeFileName(videoId)
        val candidates = listOf(
            File(dir, "$safeId.m4a"),
            File(dir, "$safeId.mp4"),
            File(dir, "$safeId.mp3"),
            File(dir, "$safeId.webm"),
            File(dir, "$safeId.opus")
        )
        return candidates.firstOrNull { it.exists() && it.length() > 0L }
    }

    fun cacheTrackToOffline(
        context: Context,
        resolved: ResolvedAudio,
        isCancelled: () -> Boolean
    ): AudioTrack {
        return cacheTrackToOfflineInDir(
            dir = getOfflineAudioDir(context),
            resolved = resolved,
            isCancelled = isCancelled,
            fileUriBuilder = { Uri.fromFile(it).toString() }
        )
    }

    internal fun cacheTrackToOfflineInDir(
        dir: File,
        resolved: ResolvedAudio,
        isCancelled: () -> Boolean,
        fileUriBuilder: (File) -> String = { Uri.fromFile(it).toString() }
    ): AudioTrack {
        if (!dir.exists()) dir.mkdirs()
        val safeId = sanitizeFileName(resolved.id)
        val ext = sanitizeFileName(resolved.extension).lowercase()
        val finalFile = File(dir, "$safeId.$ext")
        if (finalFile.exists() && finalFile.length() > 0L) {
            return AudioTrack(
                uri = fileUriBuilder(finalFile),
                name = resolved.title,
                source = resolved.sourceTag
            )
        }

        val tempFile = File(dir, "$safeId.$ext.tmp")
        if (tempFile.exists()) tempFile.delete()

        val reqBuilder = okhttp3.Request.Builder()
            .url(resolved.streamUrl)
        val hasUa = resolved.requestHeaders.keys.any { it.equals("User-Agent", ignoreCase = true) }
        if (!hasUa) {
            reqBuilder.header("User-Agent", DEFAULT_USER_AGENT)
        }
        for ((key, value) in resolved.requestHeaders) {
            if (key.isNotBlank() && value.isNotBlank()) {
                reqBuilder.header(key, value)
            }
        }
        val req = reqBuilder.build()

        try {
            activeHttpClient.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) {
                    throw IOException("Download failed with HTTP ${resp.code}")
                }
                val body = resp.body ?: throw IOException("Empty download body")
                body.byteStream().use { input ->
                    FileOutputStream(tempFile).use { output ->
                        val buffer = ByteArray(8 * 1024)
                        while (true) {
                            if (isCancelled()) {
                                throw CancellationException("Download cancelled")
                            }
                            val read = input.read(buffer)
                            if (read < 0) break
                            output.write(buffer, 0, read)
                        }
                        output.flush()
                    }
                }
            }

            if (isCancelled()) {
                throw CancellationException("Download cancelled")
            }
            if (finalFile.exists()) finalFile.delete()
            if (!tempFile.renameTo(finalFile)) {
                tempFile.copyTo(finalFile, overwrite = true)
                tempFile.delete()
            }
            return AudioTrack(
                uri = fileUriBuilder(finalFile),
                name = resolved.title,
                source = resolved.sourceTag
            )
        } finally {
            if (tempFile.exists()) {
                tempFile.delete()
            }
        }
    }

    internal fun extractFileUriPath(uriStr: String): String? {
        if (!uriStr.startsWith("file:/", ignoreCase = true)) return null
        return try {
            URI(uriStr).path?.takeIf { it.isNotBlank() }
        } catch (_: Exception) {
            try {
                Uri.parse(uriStr).path
            } catch (_: Exception) {
                null
            }
        }
    }

    fun deleteIfPrivateCacheFile(context: Context, uriStr: String) {
        deleteIfPrivateCacheFileInDir(getOfflineAudioDir(context), uriStr)
    }

    internal fun deleteIfPrivateCacheFileInDir(cacheDir: File, uriStr: String) {
        val path = extractFileUriPath(uriStr) ?: return
        val target = File(path)
        try {
            val cacheCanonical = cacheDir.canonicalFile
            val targetCanonical = target.canonicalFile
            if (targetCanonical.toPath().startsWith(cacheCanonical.toPath()) &&
                targetCanonical != cacheCanonical &&
                targetCanonical.exists()
            ) {
                targetCanonical.delete()
            }
        } catch (_: Exception) {
        }
    }
}
