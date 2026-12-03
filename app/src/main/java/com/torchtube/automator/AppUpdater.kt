package com.torchtube.automator

import android.content.Context
import android.content.Intent
import androidx.core.content.FileProvider
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.concurrent.TimeUnit

data class ReleaseInfo(
    val tagName: String,
    val versionName: String,
    val releaseNotes: String,
    val htmlUrl: String,
    val apkDownloadUrl: String?
)

sealed class UpdateCheckResult {
    data class UpdateAvailable(val release: ReleaseInfo) : UpdateCheckResult()
    data class UpToDate(val currentVersion: String) : UpdateCheckResult()
    data class Error(val message: String) : UpdateCheckResult()
}

object AppUpdater {
    const val GITHUB_OWNER = "haroldprofile"
    const val GITHUB_REPO = "TorchTube-Automator"
    const val LATEST_RELEASE_URL =
        "https://api.github.com/repos/$GITHUB_OWNER/$GITHUB_REPO/releases/latest"
    const val DIRECT_APK_DOWNLOAD_URL =
        "https://github.com/$GITHUB_OWNER/$GITHUB_REPO/releases/latest/download/TorchTubeAutomator-latest.apk"
    const val AUTO_CHECK_INTERVAL_MS = 12L * 60L * 60L * 1000L

    private val httpClient: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .followRedirects(true)
            .build()
    }

    fun isNewerVersion(latestTag: String, currentVersion: String): Boolean {
        val latest = parseVersionTuple(latestTag)
        val current = parseVersionTuple(currentVersion)
        if (latest.isEmpty() || current.isEmpty()) return false
        val len = maxOf(latest.size, current.size)
        for (i in 0 until len) {
            val l = latest.getOrElse(i) { 0 }
            val c = current.getOrElse(i) { 0 }
            if (l != c) return l > c
        }
        return false
    }

    private fun parseVersionTuple(raw: String): List<Int> {
        val cleaned = raw.trim().removePrefix("v").removePrefix("V").substringBefore("-")
        if (cleaned.isEmpty()) return emptyList()
        return cleaned.split(".")
            .map { part -> part.trim().toIntOrNull() ?: 0 }
    }

    fun parseReleaseJson(json: String): ReleaseInfo? {
        val tagName = extractJsonStrings(json, "tag_name").firstOrNull()?.trim().orEmpty()
        if (tagName.isEmpty()) return null

        val htmlUrl = extractJsonStrings(json, "html_url")
            .firstOrNull { it.contains("/releases/tag/") }
            ?: extractJsonStrings(json, "html_url").firstOrNull()
            ?: "https://github.com/$GITHUB_OWNER/$GITHUB_REPO/releases"

        val body = extractJsonStrings(json, "body").firstOrNull().orEmpty().trim()
        val apkUrl = extractJsonStrings(json, "browser_download_url")
            .firstOrNull { url ->
                val clean = url.substringBefore("?").lowercase()
                clean.endsWith(".apk")
            }

        return ReleaseInfo(
            tagName = tagName,
            versionName = tagName.removePrefix("v").removePrefix("V"),
            releaseNotes = body,
            htmlUrl = htmlUrl,
            apkDownloadUrl = apkUrl
        )
    }

    private fun extractJsonStrings(json: String, key: String): List<String> {
        val results = mutableListOf<String>()
        val keyPattern = Regex("\"${Regex.escape(key)}\"\\s*:\\s*\"")
        var searchFrom = 0
        while (searchFrom < json.length) {
            val match = keyPattern.find(json, searchFrom) ?: break
            var i = match.range.last + 1
            val sb = StringBuilder()
            var closed = false
            while (i < json.length) {
                val ch = json[i]
                if (ch == '\\' && i + 1 < json.length) {
                    when (val esc = json[i + 1]) {
                        'n' -> sb.append('\n')
                        'r' -> {}
                        't' -> sb.append('\t')
                        '"' -> sb.append('"')
                        '\\' -> sb.append('\\')
                        '/' -> sb.append('/')
                        else -> sb.append(esc)
                    }
                    i += 2
                } else if (ch == '"') {
                    closed = true
                    i++
                    break
                } else {
                    sb.append(ch)
                    i++
                }
            }
            if (closed) {
                results.add(sb.toString())
            }
            searchFrom = i
        }
        return results
    }

    fun checkLatestRelease(currentVersion: String): UpdateCheckResult {
        val req = Request.Builder()
            .url(LATEST_RELEASE_URL)
            .header("Accept", "application/vnd.github+json")
            .header("User-Agent", "TorchTubeAutomator/$currentVersion")
            .build()

        return try {
            httpClient.newCall(req).execute().use { resp ->
                if (resp.code == 404) {
                    return UpdateCheckResult.Error("No GitHub releases published yet.")
                }
                if (!resp.isSuccessful) {
                    return UpdateCheckResult.Error("Update check failed (HTTP ${resp.code}).")
                }
                val body = resp.body?.string().orEmpty()
                val release = parseReleaseJson(body)
                    ?: return UpdateCheckResult.Error("Invalid release response from GitHub.")
                if (isNewerVersion(release.versionName, currentVersion)) {
                    UpdateCheckResult.UpdateAvailable(release)
                } else {
                    UpdateCheckResult.UpToDate(currentVersion)
                }
            }
        } catch (e: Exception) {
            UpdateCheckResult.Error(e.message ?: "Unable to reach GitHub.")
        }
    }

    fun downloadApk(
        context: Context,
        downloadUrl: String,
        versionName: String,
        onProgress: (Int) -> Unit
    ): File {
        val updatesDir = File(context.applicationContext.cacheDir, "updates").apply {
            if (!exists()) mkdirs()
        }
        val safeVersion = YouTubeAudioExtractor.sanitizeFileName(versionName)
        val finalFile = File(updatesDir, "TorchTubeAutomator-v$safeVersion.apk")
        val tempFile = File(updatesDir, "TorchTubeAutomator-v$safeVersion.apk.tmp")
        if (tempFile.exists()) tempFile.delete()

        val req = Request.Builder()
            .url(downloadUrl)
            .header("User-Agent", "TorchTubeAutomator")
            .build()

        httpClient.newCall(req).execute().use { resp ->
            if (!resp.isSuccessful) {
                throw IOException("Download failed with HTTP ${resp.code}")
            }
            val body = resp.body ?: throw IOException("Empty APK download response")
            val totalBytes = body.contentLength()
            var downloaded = 0L
            var lastReported = -1

            body.byteStream().use { input ->
                FileOutputStream(tempFile).use { output ->
                    val buffer = ByteArray(16 * 1024)
                    while (true) {
                        val read = input.read(buffer)
                        if (read < 0) break
                        output.write(buffer, 0, read)
                        downloaded += read
                        if (totalBytes > 0L) {
                            val pct = ((downloaded * 100L) / totalBytes).toInt().coerceIn(0, 100)
                            if (pct != lastReported) {
                                lastReported = pct
                                onProgress(pct)
                            }
                        } else if (lastReported != -1) {
                            lastReported = -1
                            onProgress(-1)
                        }
                    }
                    output.flush()
                }
            }
        }

        if (finalFile.exists()) finalFile.delete()
        if (!tempFile.renameTo(finalFile)) {
            tempFile.copyTo(finalFile, overwrite = true)
            tempFile.delete()
        }
        return finalFile
    }

    fun installApk(context: Context, apkFile: File) {
        val authority = "${context.packageName}.fileprovider"
        val uri = FileProvider.getUriForFile(context, authority, apkFile)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        context.startActivity(intent)
    }
}
