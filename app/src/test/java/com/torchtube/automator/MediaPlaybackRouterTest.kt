package com.torchtube.automator

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MediaPlaybackRouterTest {

    @Test
    fun decidesPlaybackRouteAcrossPlatformsAndModes() {
        assertEquals(
            PlaybackRouteType.IN_APP_AUDIO_PLAYER,
            MediaPlaybackRouter.decidePlaybackRoute(
                platform = MediaPlatform.YOUTUBE,
                audioOnlyMode = true,
                hasSessionCookie = false,
                hasInstalledApp = true
            )
        )
        assertEquals(
            PlaybackRouteType.EXTERNAL_APP_OR_BROWSER,
            MediaPlaybackRouter.decidePlaybackRoute(
                platform = MediaPlatform.SPOTIFY,
                audioOnlyMode = true,
                hasSessionCookie = true,
                hasInstalledApp = false
            )
        )
        assertEquals(
            PlaybackRouteType.EXTERNAL_APP_OR_BROWSER,
            MediaPlaybackRouter.decidePlaybackRoute(
                platform = MediaPlatform.TIKTOK,
                audioOnlyMode = false,
                hasSessionCookie = false,
                hasInstalledApp = true
            )
        )
        assertEquals(
            PlaybackRouteType.IN_APP_WEB_VIEW,
            MediaPlaybackRouter.decidePlaybackRoute(
                platform = MediaPlatform.TIKTOK,
                audioOnlyMode = false,
                hasSessionCookie = true,
                hasInstalledApp = true
            )
        )
        assertEquals(
            PlaybackRouteType.IN_APP_WEB_VIEW,
            MediaPlaybackRouter.decidePlaybackRoute(
                platform = MediaPlatform.DAILYMOTION,
                audioOnlyMode = false,
                hasSessionCookie = false,
                hasInstalledApp = false
            )
        )
        assertEquals(
            PlaybackRouteType.IN_APP_AUDIO_PLAYER,
            MediaPlaybackRouter.decidePlaybackRoute(
                platform = MediaPlatform.FACEBOOK,
                audioOnlyMode = true,
                hasSessionCookie = true,
                hasInstalledApp = false
            )
        )
    }

    @Test
    fun plansRouteWithNormalizedUrlAndPlatformPackages() {
        val fbRoute = MediaPlaybackRouter.planRoute(
            rawUrl = "https://www.facebook.com/watch/?v=998877&fbclid=tracking123",
            audioOnlyMode = false,
            hasSessionCookie = false,
            isPackageInstalled = { it == "com.facebook.katana" }
        )
        assertNotNull(fbRoute)
        assertEquals(MediaPlatform.FACEBOOK, fbRoute?.platform)
        assertEquals(PlaybackRouteType.EXTERNAL_APP_OR_BROWSER, fbRoute?.routeType)
        assertEquals("https://www.facebook.com/watch/?v=998877", fbRoute?.normalizedUrl)
        assertTrue(fbRoute?.targetPackages?.contains("com.facebook.katana") == true)

        assertNull(MediaPlaybackRouter.planRoute("https://vimeo.com/123456"))
    }

    @Test
    fun capabilityHelpersMatchPlatformSupport() {
        assertTrue(MediaPlaybackRouter.supportsOfflineCache(MediaPlatform.YOUTUBE))
        assertTrue(MediaPlaybackRouter.supportsOfflineCache(MediaPlatform.TIKTOK))
        assertTrue(MediaPlaybackRouter.supportsOfflineCache(MediaPlatform.DAILYMOTION))
        assertTrue(MediaPlaybackRouter.supportsOfflineCache(MediaPlatform.FACEBOOK))
        assertFalse(MediaPlaybackRouter.supportsOfflineCache(MediaPlatform.SPOTIFY))

        assertTrue(MediaPlaybackRouter.supportsInAppSignIn(MediaPlatform.TIKTOK))
        assertTrue(MediaPlaybackRouter.supportsInAppSignIn(MediaPlatform.DAILYMOTION))
        assertTrue(MediaPlaybackRouter.supportsInAppSignIn(MediaPlatform.FACEBOOK))
        assertTrue(MediaPlaybackRouter.signInUrlFor(MediaPlatform.FACEBOOK).contains("facebook.com"))
    }
}
