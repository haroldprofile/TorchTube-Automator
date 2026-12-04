package com.torchtube.automator

enum class PlaybackRouteType {
    EXTERNAL_APP_OR_BROWSER,
    IN_APP_AUDIO_PLAYER,
    IN_APP_WEB_VIEW
}

data class PlaybackRoute(
    val platform: MediaPlatform,
    val routeType: PlaybackRouteType,
    val targetPackages: List<String>,
    val normalizedUrl: String
)

object MediaPlaybackRouter {
    private val youtubePackages = listOf("com.google.android.youtube")
    private val spotifyPackages = listOf("com.spotify.music")
    private val tiktokPackages = listOf("com.zhiliaoapp.musically", "com.ss.android.ugc.trill")
    private val dailymotionPackages = listOf("com.dailymotion.dailymotion")
    private val facebookPackages = listOf("com.facebook.katana", "com.facebook.lite")

    fun packagesFor(platform: MediaPlatform): List<String> = when (platform) {
        MediaPlatform.YOUTUBE -> youtubePackages
        MediaPlatform.SPOTIFY -> spotifyPackages
        MediaPlatform.TIKTOK -> tiktokPackages
        MediaPlatform.DAILYMOTION -> dailymotionPackages
        MediaPlatform.FACEBOOK -> facebookPackages
    }

    fun signInUrlFor(platform: MediaPlatform): String = when (platform) {
        MediaPlatform.YOUTUBE -> "https://accounts.google.com/ServiceLogin?service=youtube"
        MediaPlatform.SPOTIFY -> "https://accounts.spotify.com/login"
        MediaPlatform.TIKTOK -> "https://www.tiktok.com/login"
        MediaPlatform.DAILYMOTION -> "https://www.dailymotion.com/signin"
        MediaPlatform.FACEBOOK -> "https://m.facebook.com/login/"
    }

    fun supportsOfflineCache(platform: MediaPlatform): Boolean =
        platform != MediaPlatform.SPOTIFY

    fun supportsInAppSignIn(platform: MediaPlatform): Boolean =
        platform == MediaPlatform.TIKTOK ||
            platform == MediaPlatform.DAILYMOTION ||
            platform == MediaPlatform.FACEBOOK

    fun decidePlaybackRoute(
        platform: MediaPlatform,
        audioOnlyMode: Boolean,
        hasSessionCookie: Boolean,
        hasInstalledApp: Boolean
    ): PlaybackRouteType {
        return when (platform) {
            MediaPlatform.SPOTIFY -> PlaybackRouteType.EXTERNAL_APP_OR_BROWSER
            MediaPlatform.YOUTUBE -> if (audioOnlyMode) {
                PlaybackRouteType.IN_APP_AUDIO_PLAYER
            } else {
                PlaybackRouteType.EXTERNAL_APP_OR_BROWSER
            }
            MediaPlatform.TIKTOK,
            MediaPlatform.DAILYMOTION,
            MediaPlatform.FACEBOOK -> when {
                audioOnlyMode -> PlaybackRouteType.IN_APP_AUDIO_PLAYER
                hasSessionCookie -> PlaybackRouteType.IN_APP_WEB_VIEW
                hasInstalledApp -> PlaybackRouteType.EXTERNAL_APP_OR_BROWSER
                else -> PlaybackRouteType.IN_APP_WEB_VIEW
            }
        }
    }

    fun planRoute(
        rawUrl: String,
        audioOnlyMode: Boolean = false,
        hasSessionCookie: Boolean = false,
        isPackageInstalled: (String) -> Boolean = { false }
    ): PlaybackRoute? {
        val platform = UrlValidator.detectPlatform(rawUrl) ?: return null
        val packages = packagesFor(platform)
        val hasApp = packages.any { isPackageInstalled(it) }
        val routeType = decidePlaybackRoute(
            platform = platform,
            audioOnlyMode = audioOnlyMode,
            hasSessionCookie = hasSessionCookie,
            hasInstalledApp = hasApp
        )
        return PlaybackRoute(
            platform = platform,
            routeType = routeType,
            targetPackages = packages,
            normalizedUrl = UrlValidator.normalizeShareUrl(rawUrl)
        )
    }
}
