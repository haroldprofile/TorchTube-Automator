package com.torchtube.automator

import android.content.Context
import android.net.Uri
import okhttp3.OkHttpClient
import okhttp3.RequestBody.Companion.toRequestBody
import org.schabi.newpipe.extractor.NewPipe
import org.schabi.newpipe.extractor.ServiceList
import org.schabi.newpipe.extractor.downloader.Downloader
import org.schabi.newpipe.extractor.downloader.Request
import org.schabi.newpipe.extractor.downloader.Response
import org.schabi.newpipe.extractor.playlist.PlaylistInfo
import org.schabi.newpipe.extractor.stream.StreamInfo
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
    val extension: String
)

private class OkHttpNewPipeDownloader(
    private val client: OkHttpClient
) : Downloader() {

    override fun execute(request: Request): Response {
        val method = request.httpMethod()
        val bodyBytes = request.dataToSend()
        val requestBody = if (bodyBytes != null) {
            bodyBytes.toRequestBody(null)
        } else if (method.equals("POST", ignoreCase = true) || method.equals("PUT", ignoreCase = true)) {
            ByteArray(0).toRequestBody(null)
        } else {
            null
        }

        val builder = okhttp3.Request.Builder()
            .url(request.url())
            .method(method, requestBody)
            .header(
                "User-Agent",
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
                    "(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
            )

        for ((key, values) in request.headers()) {
            builder.removeHeader(key)
            for (value in values) {
                builder.addHeader(key, value)
            }
        }

        client.newCall(builder.build()).execute().use { resp ->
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

    @Volatile
    private var initialized = false

    private val httpClient: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(25, TimeUnit.SECONDS)
            .followRedirects(true)
            .build()
    }

    private fun ensureInitialized() {
        if (initialized) return
        synchronized(this) {
            if (!initialized) {
                NewPipe.init(OkHttpNewPipeDownloader(httpClient))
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
        val query = uri.query.orEmpty()
        val path = uri.path.orEmpty().lowercase()
        val hasListParam = query.split("&").any { it.startsWith("list=") && it.length > 5 }
        return hasListParam || path.startsWith("/playlist")
    }

    fun resolveAudioTrack(url: String): ResolvedAudio {
        ensureInitialized()
        val info = StreamInfo.getInfo(ServiceList.YouTube, url.trim())
        val candidates = info.audioStreams.mapNotNull { stream ->
            val streamUrl = stream.content ?: return@mapNotNull null
            if (streamUrl.isBlank()) return@mapNotNull null
            val suffix = stream.format?.suffix?.lowercase()?.ifBlank { "m4a" } ?: "m4a"
            AudioStreamCandidate(
                url = streamUrl,
                formatSuffix = suffix,
                bitrateKbps = stream.averageBitrate
            )
        }
        val best = pickBestAudioStream(candidates)
            ?: throw IOException("No playable audio stream found for ${info.name}")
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
        val rawUrls = info.relatedItems.mapNotNull { it.url }
        return capPlaylistUrls(rawUrls, maxItems)
    }

    fun getOfflineAudioDir(context: Context): File {
        return File(context.applicationContext.filesDir, "offline_audio").apply {
            if (!exists()) mkdirs()
        }
    }

    fun findCachedTrackFile(context: Context, videoId: String): File? {
        val safeId = sanitizeFileName(videoId)
        val dir = getOfflineAudioDir(context)
        val candidates = listOf(
            File(dir, "$safeId.m4a"),
            File(dir, "$safeId.mp4"),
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
        val safeId = sanitizeFileName(resolved.id)
        val ext = sanitizeFileName(resolved.extension).lowercase()
        val dir = getOfflineAudioDir(context)
        val finalFile = File(dir, "$safeId.$ext")
        if (finalFile.exists() && finalFile.length() > 0L) {
            return AudioTrack(uri = Uri.fromFile(finalFile).toString(), name = resolved.title)
        }

        val tempFile = File(dir, "$safeId.$ext.tmp")
        if (tempFile.exists()) tempFile.delete()

        val req = okhttp3.Request.Builder()
            .url(resolved.streamUrl)
            .header(
                "User-Agent",
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
                    "(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
            )
            .build()

        httpClient.newCall(req).execute().use { resp ->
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
            tempFile.delete()
            throw CancellationException("Download cancelled")
        }
        if (finalFile.exists()) finalFile.delete()
        if (!tempFile.renameTo(finalFile)) {
            tempFile.copyTo(finalFile, overwrite = true)
            tempFile.delete()
        }
        return AudioTrack(uri = Uri.fromFile(finalFile).toString(), name = resolved.title)
    }

    fun deleteIfPrivateCacheFile(context: Context, uriStr: String) {
        if (!uriStr.startsWith("file://")) return
        val path = Uri.parse(uriStr).path ?: return
        val target = File(path)
        val cacheDir = getOfflineAudioDir(context)
        try {
            if (target.canonicalPath.startsWith(cacheDir.canonicalPath) && target.exists()) {
                target.delete()
            }
        } catch (_: Exception) {
        }
    }
}
