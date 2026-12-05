package com.torchtube.automator

import android.app.KeyguardManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import android.view.KeyEvent
import android.widget.Toast
import java.io.File
import java.io.IOException
import kotlin.math.roundToInt
import kotlin.random.Random

class PlaylistNavigator(
    val trackCount: Int,
    val loop: Boolean,
    val shuffle: Boolean,
    seed: Long? = null
) {
    private val rng: Random = if (seed != null) Random(seed) else Random.Default
    private var order: List<Int> = buildOrder()
    private var cursor: Int = 0

    private fun buildOrder(): List<Int> {
        if (trackCount <= 0) return emptyList()
        val base = (0 until trackCount).toMutableList()
        if (shuffle && base.size > 1) {
            base.shuffle(rng)
        }
        return base
    }

    fun currentIndex(): Int? = order.getOrNull(cursor)

    fun next(): Int? {
        if (order.isEmpty()) return null
        if (cursor + 1 < order.size) {
            cursor += 1
            return order[cursor]
        }
        if (loop) {
            if (shuffle && order.size > 1) {
                order = buildOrder()
            }
            cursor = 0
            return order[cursor]
        }
        return null
    }

    fun previous(): Int? {
        if (order.isEmpty()) return null
        if (cursor > 0) {
            cursor -= 1
            return order[cursor]
        }
        if (loop) {
            cursor = order.lastIndex
            return order[cursor]
        }
        return order[0]
    }

    fun selectTrackIndex(trackIndex: Int): Boolean {
        if (trackIndex !in 0 until trackCount) return false
        val pos = order.indexOf(trackIndex)
        if (pos < 0) return false
        cursor = pos
        return true
    }

    fun moveTrack(fromIndex: Int, toIndex: Int) {
        if (fromIndex !in 0 until trackCount || toIndex !in 0 until trackCount || fromIndex == toIndex) {
            return
        }
        fun remap(i: Int): Int = when {
            i == fromIndex -> toIndex
            fromIndex < toIndex && i in (fromIndex + 1)..toIndex -> i - 1
            toIndex < fromIndex && i in toIndex until fromIndex -> i + 1
            else -> i
        }
        if (shuffle) {
            order = order.map(::remap)
        } else {
            val currentTrack = currentIndex() ?: 0
            order = (0 until trackCount).toList()
            cursor = remap(currentTrack).coerceIn(0, order.lastIndex)
        }
    }

    fun reset() {
        order = buildOrder()
        cursor = 0
    }
}

object RoutineExecutor {
    private const val TAG = "RoutineExecutor"
    private const val YOUTUBE_PACKAGE = "com.google.android.youtube"
    private const val SPOTIFY_PACKAGE = "com.spotify.music"

    @Volatile
    var isRoutineRunning: Boolean = false
        private set

    @Volatile
    var isTorchOn: Boolean = false
        private set

    @Volatile
    var nowPlayingTitle: String = ""
        private set

    @Volatile
    var currentPlayingUri: String = ""
        private set

    @Volatile
    private var torchStrengthLevel: Int = -1

    @Volatile
    private var audioSessionToken: Int = 0

    private var mediaPlayer: MediaPlayer? = null
    private var navigator: PlaylistNavigator? = null

    fun executeStartRoutine(context: Context) {
        val appContext = context.applicationContext
        val prefs = Prefs(appContext)
        val mode = prefs.routineActionMode

        if (mode.includesTorch) {
            setTorch(appContext, true)
        }

        isRoutineRunning = true
        TorchTubeWidgetProvider.updateAllWidgets(appContext)
        if (!mode.includesMedia) return

        wakeScreenBriefly(appContext)
        if (prefs.applyVolumeOnStart) {
            setVolumePercent(appContext, prefs.targetVolumePercent, showUi = false)
        }

        val playlist = prefs.localPlaylist
        if (shouldUseLocalMusic(appContext, prefs, playlist)) {
            navigator = PlaylistNavigator(
                trackCount = playlist.size,
                loop = prefs.loopPlaylist,
                shuffle = prefs.shufflePlaylist
            )
            if (playCurrentPlaylistTrack(appContext, playlist, prefs.preferredMusicPackage)) {
                return
            }
        }

        val url = prefs.youtubeUrl
        val platform = UrlValidator.detectPlatform(url)
        if (prefs.youtubeAudioOnlyMode && platform != null && platform != MediaPlatform.SPOTIFY) {
            if (platform == MediaPlatform.YOUTUBE) {
                playYouTubeAudioOnly(appContext, url)
            } else {
                playSocialMediaAudioOnly(appContext, url, platform)
            }
            return
        }

        if (platform != null) {
            val wakeIntent = Intent(appContext, WakeAndLaunchActivity::class.java).apply {
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_NO_ANIMATION
                )
                putExtra(WakeAndLaunchActivity.EXTRA_URL, url)
            }
            try {
                appContext.startActivity(wakeIntent)
            } catch (e: Exception) {
                Log.w(TAG, "WakeAndLaunchActivity failed; launching directly", e)
                launchMediaUrl(appContext, url)
            }
        } else {
            Log.w(TAG, "Invalid media URL configured: $url")
        }
    }

    fun executeStopRoutine(context: Context) {
        val appContext = context.applicationContext
        val mode = Prefs(appContext).routineActionMode

        if (mode.includesTorch) {
            setTorch(appContext, false)
            torchStrengthLevel = -1
        }

        isRoutineRunning = false
        TorchTubeWidgetProvider.updateAllWidgets(appContext)
        if (!mode.includesMedia) return

        stopLocalMediaPlayer()
        sendMediaPause(appContext)
        navigateHome(appContext)
    }

    fun toggleRoutine(context: Context) {
        if (isRoutineRunning) {
            executeStopRoutine(context)
        } else {
            executeStartRoutine(context)
        }
    }

    fun nextTrack(context: Context): Boolean {
        val appContext = context.applicationContext
        val prefs = Prefs(appContext)
        val playlist = prefs.localPlaylist
        if (playlist.isEmpty()) return false
        val nav = ensureNavigator(playlist, prefs)
        nav.next() ?: return false
        return playCurrentPlaylistTrack(appContext, playlist, prefs.preferredMusicPackage)
    }

    fun previousTrack(context: Context): Boolean {
        val appContext = context.applicationContext
        val prefs = Prefs(appContext)
        val playlist = prefs.localPlaylist
        if (playlist.isEmpty()) return false
        val nav = ensureNavigator(playlist, prefs)
        nav.previous() ?: return false
        return playCurrentPlaylistTrack(appContext, playlist, prefs.preferredMusicPackage)
    }

    fun playTrackAt(context: Context, index: Int): Boolean {
        val appContext = context.applicationContext
        val prefs = Prefs(appContext)
        val playlist = prefs.localPlaylist
        if (index !in playlist.indices) return false
        val nav = ensureNavigator(playlist, prefs)
        if (!nav.selectTrackIndex(index)) return false
        return playCurrentPlaylistTrack(appContext, playlist, prefs.preferredMusicPackage)
    }

    fun onPlaylistReordered(fromIndex: Int, toIndex: Int) {
        navigator?.moveTrack(fromIndex, toIndex)
    }

    fun invalidatePlaylist() {
        navigator = null
    }

    fun percentToStreamVolume(percent: Int, maxVolume: Int): Int {
        if (maxVolume <= 0) return 0
        val clamped = percent.coerceIn(0, 100)
        return ((clamped / 100.0) * maxVolume).roundToInt().coerceIn(0, maxVolume)
    }

    fun streamVolumeToPercent(current: Int, maxVolume: Int): Int {
        if (maxVolume <= 0) return 0
        return ((current.toDouble() / maxVolume) * 100.0).roundToInt().coerceIn(0, 100)
    }

    fun setVolumePercent(context: Context, percent: Int, showUi: Boolean = true) {
        val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        if (max <= 0) return
        val target = percentToStreamVolume(percent, max)
        val flags = if (showUi) AudioManager.FLAG_SHOW_UI else 0
        audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, target, flags)
    }

    fun getCurrentVolumePercent(context: Context): Int {
        val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return 70
        val current = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
        val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        return streamVolumeToPercent(current, max)
    }

    fun adjustVolume(context: Context, raise: Boolean) {
        val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        val current = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
        val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        if (max <= 0) return
        val step = maxOf(1, (max * 0.20).roundToInt())
        val next = (if (raise) current + step else current - step).coerceIn(0, max)
        audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, next, AudioManager.FLAG_SHOW_UI)
    }

    fun getMaxTorchStrengthLevel(context: Context): Int {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return 1
        val cameraManager = context.getSystemService(Context.CAMERA_SERVICE) as? CameraManager ?: return 1
        val cameraId = findFlashCameraId(cameraManager) ?: return 1
        return try {
            cameraManager.getCameraCharacteristics(cameraId)
                .get(CameraCharacteristics.FLASH_INFO_STRENGTH_MAXIMUM_LEVEL) ?: 1
        } catch (_: Exception) {
            1
        }
    }

    fun setTorchStrengthLevel(context: Context, level: Int): Boolean {
        val appContext = context.applicationContext
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val cameraManager = appContext.getSystemService(Context.CAMERA_SERVICE) as? CameraManager
            val cameraId = cameraManager?.let { findFlashCameraId(it) }
            if (cameraManager != null && cameraId != null) {
                try {
                    val maxLevel = cameraManager.getCameraCharacteristics(cameraId)
                        .get(CameraCharacteristics.FLASH_INFO_STRENGTH_MAXIMUM_LEVEL) ?: 1
                    if (maxLevel > 1) {
                        val clamped = level.coerceIn(1, maxLevel)
                        cameraManager.turnOnTorchWithStrengthLevel(cameraId, clamped)
                        torchStrengthLevel = clamped
                        isTorchOn = true
                        return true
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "Failed setting torch strength level", e)
                }
            }
        }
        return setTorch(appContext, true)
    }

    fun adjustTorchBrightness(context: Context, brighter: Boolean) {
        val appContext = context.applicationContext
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val cameraManager = appContext.getSystemService(Context.CAMERA_SERVICE) as? CameraManager
            val cameraId = cameraManager?.let { findFlashCameraId(it) }
            if (cameraManager != null && cameraId != null) {
                try {
                    val chars = cameraManager.getCameraCharacteristics(cameraId)
                    val maxLevel = chars.get(CameraCharacteristics.FLASH_INFO_STRENGTH_MAXIMUM_LEVEL) ?: 1
                    if (maxLevel > 1) {
                        val defaultLevel = chars.get(CameraCharacteristics.FLASH_INFO_STRENGTH_DEFAULT_LEVEL)
                            ?: maxLevel
                        val current = if (torchStrengthLevel > 0) torchStrengthLevel else defaultLevel
                        val step = maxOf(1, maxLevel / 5)
                        val next = (if (brighter) current + step else current - step).coerceIn(1, maxLevel)
                        cameraManager.turnOnTorchWithStrengthLevel(cameraId, next)
                        torchStrengthLevel = next
                        isTorchOn = true
                        showToast(appContext, "Flashlight brightness: $next / $maxLevel")
                        return
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "Failed adjusting torch strength", e)
                }
            }
        }
        showToast(appContext, "Flashlight dimming requires Android 13+; this device supports ON/OFF only.")
    }

    fun setTorch(context: Context, enabled: Boolean): Boolean {
        val cameraManager = context.getSystemService(Context.CAMERA_SERVICE) as? CameraManager
            ?: return false
        return try {
            val cameraId = findFlashCameraId(cameraManager)
            if (cameraId != null) {
                cameraManager.setTorchMode(cameraId, enabled)
                isTorchOn = enabled
                if (!enabled) torchStrengthLevel = -1
                true
            } else {
                Log.w(TAG, "No camera with flash found")
                false
            }
        } catch (e: CameraAccessException) {
            Log.w(TAG, "CameraAccessException toggling torch=$enabled", e)
            false
        } catch (e: SecurityException) {
            Log.w(TAG, "SecurityException toggling torch=$enabled", e)
            false
        } catch (e: IllegalArgumentException) {
            Log.w(TAG, "IllegalArgumentException toggling torch=$enabled", e)
            false
        }
    }

    fun launchMediaUrl(
        context: Context,
        url: String,
        forceInAppWeb: Boolean = false
    ): Boolean {
        val normalized = UrlValidator.normalizeShareUrl(url)
        val platform = UrlValidator.detectPlatform(normalized) ?: return false
        val hasSession = SocialMediaExtractor.hasSessionCookie(normalized)
        val route = MediaPlaybackRouter.planRoute(
            rawUrl = normalized,
            audioOnlyMode = false,
            hasSessionCookie = hasSession,
            isPackageInstalled = { pkg -> isPackageInstalled(context, pkg) }
        ) ?: return false

        if ((forceInAppWeb || route.routeType == PlaybackRouteType.IN_APP_WEB_VIEW) &&
            platform != MediaPlatform.SPOTIFY
        ) {
            return launchInAppWebPlayback(context, platform, normalized)
        }

        return when (platform) {
            MediaPlatform.SPOTIFY -> launchSpotify(context, normalized)
            MediaPlatform.YOUTUBE -> launchYouTube(context, normalized)
            MediaPlatform.TIKTOK,
            MediaPlatform.DAILYMOTION,
            MediaPlatform.FACEBOOK -> launchSocialExternalOrWeb(context, platform, normalized, route.targetPackages)
        }
    }

    fun launchInAppWebPlayback(
        context: Context,
        platform: MediaPlatform,
        url: String
    ): Boolean {
        return try {
            val intent = InAppWebActivity.createPlaybackIntent(
                context = context,
                platform = platform,
                url = UrlValidator.normalizeShareUrl(url),
                allowLockscreen = true
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(intent)
            nowPlayingTitle = "${platform.displayName} In-App"
            true
        } catch (e: Exception) {
            Log.e(TAG, "Failed starting InAppWebActivity playback for $url", e)
            launchBrowserFallback(context, url)
        }
    }

    private fun launchSocialExternalOrWeb(
        context: Context,
        platform: MediaPlatform,
        url: String,
        targetPackages: List<String>
    ): Boolean {
        val uri = Uri.parse(url.trim())
        for (pkg in targetPackages) {
            if (!isPackageInstalled(context, pkg)) continue
            val appIntent = Intent(Intent.ACTION_VIEW, uri).apply {
                setPackage(pkg)
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_CLEAR_TASK
                )
            }
            try {
                context.startActivity(appIntent)
                nowPlayingTitle = platform.displayName
                return true
            } catch (e: Exception) {
                Log.w(TAG, "External app $pkg failed for $platform; trying next", e)
            }
        }
        return launchInAppWebPlayback(context, platform, url)
    }

    private fun launchBrowserFallback(context: Context, url: String): Boolean {
        val browserIntent = Intent(Intent.ACTION_VIEW, Uri.parse(url.trim())).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        return try {
            context.startActivity(browserIntent)
            true
        } catch (e: Exception) {
            Log.e(TAG, "Failed to open URL in browser: $url", e)
            false
        }
    }

    fun launchSpotify(context: Context, url: String): Boolean {
        val uri = Uri.parse(url.trim())
        val spotifyIntent = Intent(Intent.ACTION_VIEW, uri).apply {
            setPackage(SPOTIFY_PACKAGE)
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_CLEAR_TASK
            )
        }
        return try {
            context.startActivity(spotifyIntent)
            true
        } catch (_: ActivityNotFoundException) {
            val browserIntent = Intent(Intent.ACTION_VIEW, uri).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            try {
                context.startActivity(browserIntent)
                true
            } catch (e: Exception) {
                Log.e(TAG, "Failed to open Spotify URL in app or browser", e)
                false
            }
        } catch (e: Exception) {
            Log.e(TAG, "Error starting Spotify activity", e)
            false
        }
    }

    fun launchYouTube(context: Context, url: String): Boolean {
        val uri = Uri.parse(url.trim())
        val ytIntent = Intent(Intent.ACTION_VIEW, uri).apply {
            setPackage(YOUTUBE_PACKAGE)
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_CLEAR_TASK
            )
        }
        return try {
            context.startActivity(ytIntent)
            true
        } catch (_: ActivityNotFoundException) {
            val browserIntent = Intent(Intent.ACTION_VIEW, uri).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            try {
                context.startActivity(browserIntent)
                true
            } catch (e: Exception) {
                Log.e(TAG, "Failed to open URL in YouTube or browser", e)
                false
            }
        } catch (e: Exception) {
            Log.e(TAG, "Error starting YouTube activity", e)
            false
        }
    }

    fun stopLocalMediaPlayer() {
        synchronized(this) {
            audioSessionToken++
            releaseMediaPlayerLocked()
        }
    }

    private fun releaseMediaPlayerLocked() {
        try {
            mediaPlayer?.let { player ->
                if (player.isPlaying) {
                    player.stop()
                }
                player.release()
            }
        } catch (_: Exception) {
        } finally {
            mediaPlayer = null
            nowPlayingTitle = ""
            currentPlayingUri = ""
        }
    }

    fun playSocialMediaAudioOnly(context: Context, url: String, platform: MediaPlatform) {
        val token = synchronized(this) { ++audioSessionToken }
        nowPlayingTitle = "Loading ${platform.displayName} audio..."
        Thread({
            try {
                val resolved = SocialMediaExtractor.resolveMedia(url, platform)
                if (audioSessionToken != token) return@Thread
                val cached = YouTubeAudioExtractor.findCachedTrackFile(context, resolved.id)
                val source = if (cached != null) Uri.fromFile(cached).toString() else resolved.streamUrl
                val headers = if (cached != null) emptyMap() else resolved.requestHeaders
                val started = playAudioSource(
                    context = context,
                    source = source,
                    title = resolved.title,
                    expectedToken = token,
                    headers = headers
                ) {
                    if (audioSessionToken == token) {
                        stopLocalMediaPlayer()
                    }
                }
                if (!started) {
                    throw IOException("MediaPlayer could not play ${platform.displayName} stream.")
                }
            } catch (e: Exception) {
                Log.w(TAG, "${platform.displayName} audio playback failed for $url", e)
                if (audioSessionToken != token) return@Thread
                nowPlayingTitle = ""
                val message = e.message?.takeIf { it.isNotBlank() }
                    ?: "${platform.displayName} audio unavailable"
                val prefs = Prefs(context)
                val fallback = prefs.localPlaylist
                if (fallback.isNotEmpty() && e !is SignInRequiredException) {
                    showToast(context, "$message; playing local playlist.")
                    navigator = PlaylistNavigator(fallback.size, prefs.loopPlaylist, prefs.shufflePlaylist)
                    playCurrentPlaylistTrack(context, fallback, prefs.preferredMusicPackage)
                } else {
                    showToast(context, message)
                }
            }
        }, "TorchTube-SocialAudio").start()
    }

    private fun playYouTubeAudioOnly(context: Context, url: String) {
        val token = synchronized(this) { ++audioSessionToken }
        nowPlayingTitle = "Loading YouTube audio..."
        Thread({
            try {
                val urls = resolvePlaybackQueueUrls(url)
                playYouTubeQueueAt(context, urls, 0, token)
            } catch (e: Exception) {
                handleYouTubeAudioFallback(context, url, token, e)
            }
        }, "TorchTube-YtAudio").start()
    }

    private fun handleYouTubeAudioFallback(
        context: Context,
        url: String,
        token: Int,
        error: Exception
    ) {
        Log.w(TAG, "YouTube audio-only failed for $url", error)
        if (audioSessionToken != token) return
        nowPlayingTitle = ""
        val prefs = Prefs(context)
        val fallback = prefs.localPlaylist
        if (fallback.isNotEmpty()) {
            showToast(context, "YouTube audio unavailable; playing local playlist.")
            navigator = PlaylistNavigator(fallback.size, prefs.loopPlaylist, prefs.shufflePlaylist)
            playCurrentPlaylistTrack(context, fallback, prefs.preferredMusicPackage)
        } else {
            showToast(context, "YouTube audio unavailable: ${error.message ?: "network error"}")
        }
    }

    internal fun resolvePlaybackQueueUrls(
        url: String,
        isPlaylistUrl: (String) -> Boolean = YouTubeAudioExtractor::isYouTubePlaylistUrl,
        playlistResolver: (String) -> List<String> = { YouTubeAudioExtractor.resolvePlaylistVideoUrls(it) },
        hasWatchVideoId: (String) -> Boolean = YouTubeAudioExtractor::hasWatchVideoId
    ): List<String> {
        val trimmed = url.trim()
        if (!isPlaylistUrl(trimmed)) return listOf(trimmed)
        return try {
            playlistResolver(trimmed).ifEmpty { listOf(trimmed) }
        } catch (e: Exception) {
            if (hasWatchVideoId(trimmed)) {
                listOf(trimmed)
            } else {
                throw e
            }
        }
    }

    internal fun resolveDirectStreamSource(
        videoUrl: String,
        audioResolver: (String) -> ResolvedAudio = YouTubeAudioExtractor::resolveAudioTrack,
        cachedFileFinder: (String) -> File? = { null },
        fileUriBuilder: (File) -> String = { Uri.fromFile(it).toString() }
    ): Pair<String, String> {
        val resolved = audioResolver(videoUrl)
        val cached = cachedFileFinder(resolved.id)
        val source = if (cached != null) fileUriBuilder(cached) else resolved.streamUrl
        return source to resolved.title
    }

    private fun playYouTubeQueueAt(
        context: Context,
        urls: List<String>,
        startIndex: Int,
        token: Int
    ) {
        var index = startIndex
        while (audioSessionToken == token && index in urls.indices) {
            val videoUrl = urls[index]
            try {
                val (source, title) = resolveDirectStreamSource(
                    videoUrl = videoUrl,
                    cachedFileFinder = { videoId ->
                        YouTubeAudioExtractor.findCachedTrackFile(context, videoId)
                    }
                )
                if (audioSessionToken != token) return

                val currentIndex = index
                val started = playAudioSource(context, source, title, token) {
                    Thread({
                        try {
                            playYouTubeQueueAt(context, urls, currentIndex + 1, token)
                        } catch (e: Exception) {
                            Log.w(TAG, "Failed advancing YouTube audio queue", e)
                            if (audioSessionToken == token) stopLocalMediaPlayer()
                        }
                    }, "TorchTube-YtNext").start()
                }
                if (started) {
                    return
                }
                if (index == 0) {
                    throw IOException("MediaPlayer failed to start playback for $title")
                }
                Log.w(TAG, "Skipping unplayable track at queue index $index: $videoUrl")
            } catch (e: Exception) {
                if (index == 0) {
                    throw e
                }
                Log.w(TAG, "Failed resolving/playing YouTube track at index $index: $videoUrl", e)
            }
            index++
        }
        if (audioSessionToken == token) {
            stopLocalMediaPlayer()
        }
    }

    private fun playAudioSource(
        context: Context,
        source: String,
        title: String,
        expectedToken: Int? = null,
        headers: Map<String, String> = emptyMap(),
        onComplete: () -> Unit
    ): Boolean {
        synchronized(this) {
            if (expectedToken != null && audioSessionToken != expectedToken) return false
            try {
                mediaPlayer?.let { player ->
                    if (player.isPlaying) player.stop()
                    player.release()
                }
            } catch (_: Exception) {
            } finally {
                mediaPlayer = null
            }

            return try {
                val player = MediaPlayer().apply {
                    setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                            .build()
                    )
                    setWakeMode(context.applicationContext, PowerManager.PARTIAL_WAKE_LOCK)
                    if (source.startsWith("http://", ignoreCase = true) ||
                        source.startsWith("https://", ignoreCase = true)
                    ) {
                        val mergedHeaders = LinkedHashMap<String, String>().apply {
                            put("User-Agent", YouTubeAudioExtractor.DEFAULT_USER_AGENT)
                            putAll(headers)
                        }
                        setDataSource(context, Uri.parse(source), mergedHeaders)
                    } else {
                        setDataSource(context, Uri.parse(source))
                    }
                    setOnCompletionListener { onComplete() }
                    prepare()
                    start()
                }
                mediaPlayer = player
                nowPlayingTitle = title
                currentPlayingUri = source
                true
            } catch (e: Exception) {
                Log.e(TAG, "Built-in MediaPlayer failed for $source", e)
                releaseMediaPlayerLocked()
                false
            }
        }
    }

    private fun ensureNavigator(playlist: List<AudioTrack>, prefs: Prefs): PlaylistNavigator {
        val current = navigator
        if (current != null &&
            current.trackCount == playlist.size &&
            current.loop == prefs.loopPlaylist &&
            current.shuffle == prefs.shufflePlaylist
        ) {
            return current
        }
        return PlaylistNavigator(
            trackCount = playlist.size,
            loop = prefs.loopPlaylist,
            shuffle = prefs.shufflePlaylist
        ).also { navigator = it }
    }

    private fun playCurrentPlaylistTrack(
        context: Context,
        playlist: List<AudioTrack>,
        preferredPackage: String
    ): Boolean {
        val nav = ensureNavigator(playlist, Prefs(context))
        val idx = nav.currentIndex() ?: return false
        val track = playlist.getOrNull(idx) ?: return false
        val uri = Uri.parse(track.uri)

        if (preferredPackage.isBlank()) {
            return playAudioSource(context, track.uri, track.name) {
                val prefs = Prefs(context)
                val latestList = prefs.localPlaylist
                val latestNav = ensureNavigator(latestList, prefs)
                if (latestNav.next() != null) {
                    playCurrentPlaylistTrack(context, latestList, prefs.preferredMusicPackage)
                } else {
                    stopLocalMediaPlayer()
                }
            }
        }

        val musicIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "audio/*")
            setPackage(preferredPackage)
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP
            )
        }
        return try {
            context.startActivity(musicIntent)
            nowPlayingTitle = track.name
            true
        } catch (e: Exception) {
            Log.w(TAG, "External music app $preferredPackage failed; falling back to built-in player", e)
            playCurrentPlaylistTrack(context, playlist, "")
        }
    }

    private fun shouldUseLocalMusic(
        context: Context,
        prefs: Prefs,
        playlist: List<AudioTrack>
    ): Boolean {
        if (playlist.isEmpty()) return false
        if (prefs.alwaysUseLocalMusic) return true
        if (!isNetworkAvailable(context)) return true
        if (isDeviceSecurelyLocked(context)) return true
        if (!isPackageInstalled(context, YOUTUBE_PACKAGE) && !UrlValidator.isValidMediaUrl(prefs.youtubeUrl)) {
            return true
        }
        return false
    }

    private fun isNetworkAvailable(context: Context): Boolean {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return false
        val network = cm.activeNetwork ?: return false
        val caps = cm.getNetworkCapabilities(network) ?: return false
        return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
    }

    private fun isDeviceSecurelyLocked(context: Context): Boolean {
        val km = context.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager ?: return false
        return km.isKeyguardLocked && km.isDeviceLocked
    }

    private fun isPackageInstalled(context: Context, packageName: String): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.packageManager.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                context.packageManager.getPackageInfo(packageName, 0)
            }
            true
        } catch (_: PackageManager.NameNotFoundException) {
            false
        }
    }

    private fun findFlashCameraId(cameraManager: CameraManager): String? {
        return cameraManager.cameraIdList.firstOrNull { id ->
            val chars = cameraManager.getCameraCharacteristics(id)
            val facing = chars.get(CameraCharacteristics.LENS_FACING)
            val hasFlash = chars.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
            facing == CameraCharacteristics.LENS_FACING_BACK && hasFlash
        } ?: cameraManager.cameraIdList.firstOrNull { id ->
            cameraManager.getCameraCharacteristics(id)
                .get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
        }
    }

    @Suppress("DEPRECATION")
    private fun wakeScreenBriefly(context: Context) {
        val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
        val wakeLock = pm.newWakeLock(
            PowerManager.SCREEN_BRIGHT_WAKE_LOCK or PowerManager.ACQUIRE_CAUSES_WAKEUP,
            "TorchTube:StartRoutineWakeLock"
        )
        try {
            wakeLock.acquire(5_000L)
        } catch (e: Exception) {
            Log.w(TAG, "Failed to acquire wake lock", e)
        } finally {
            if (wakeLock.isHeld) {
                try {
                    wakeLock.release()
                } catch (_: Exception) {
                }
            }
        }
    }

    private fun sendMediaPause(context: Context) {
        val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        try {
            audioManager.dispatchMediaKeyEvent(
                KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MEDIA_PAUSE)
            )
            audioManager.dispatchMediaKeyEvent(
                KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_MEDIA_PAUSE)
            )
        } catch (e: Exception) {
            Log.w(TAG, "Failed dispatching media pause key event", e)
        }
    }

    private fun navigateHome(context: Context) {
        val homeIntent = Intent(Intent.ACTION_MAIN).apply {
            addCategory(Intent.CATEGORY_HOME)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        try {
            context.startActivity(homeIntent)
        } catch (e: Exception) {
            Log.w(TAG, "Failed navigating to Home screen", e)
        }
    }

    private fun showToast(context: Context, message: String) {
        Handler(Looper.getMainLooper()).post {
            Toast.makeText(context.applicationContext, message, Toast.LENGTH_SHORT).show()
        }
    }
}
