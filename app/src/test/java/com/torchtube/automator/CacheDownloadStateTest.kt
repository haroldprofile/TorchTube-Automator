package com.torchtube.automator

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CacheDownloadStateTest {

    @Test
    fun idleStateIsHiddenAndStopped() {
        val idle = CacheDownloadReducer.initial()
        assertEquals(CacheDownloadPhase.IDLE, idle.phase)
        assertFalse(idle.isAnimating)
        assertFalse(idle.showRow)
        assertFalse(idle.showCancelButton)
        assertTrue(idle.isStartButtonEnabled)
        assertFalse(idle.requiresSignIn)
    }

    @Test
    fun activeStatesAnimateAndEnableCancel() {
        val resolving = CacheDownloadReducer.onStart(MediaPlatform.TIKTOK)
        assertEquals(CacheDownloadPhase.RESOLVING, resolving.phase)
        assertTrue(resolving.isAnimating)
        assertTrue(resolving.showRow)
        assertTrue(resolving.showCancelButton)
        assertFalse(resolving.isStartButtonEnabled)
        assertTrue(resolving.statusText.contains("TikTok"))

        val itemResolving = CacheDownloadReducer.onResolvingItem(1, 5, MediaPlatform.YOUTUBE)
        assertTrue(itemResolving.isAnimating)
        assertEquals("Caching 2 / 5...", itemResolving.statusText)

        val downloading = CacheDownloadReducer.onDownloading("My Video", 0, 1)
        assertEquals(CacheDownloadPhase.DOWNLOADING, downloading.phase)
        assertTrue(downloading.isAnimating)
        assertTrue(downloading.showCancelButton)
        assertFalse(downloading.isStartButtonEnabled)
        assertEquals("Downloading: My Video", downloading.statusText)
    }

    @Test
    fun terminalStatesStopAnimationAndHideCancelButton() {
        val cancelling = CacheDownloadReducer.onCancelling()
        assertEquals(CacheDownloadPhase.CANCELLING, cancelling.phase)
        assertTrue(cancelling.isAnimating)
        assertFalse(cancelling.showCancelButton)

        val cancelled = CacheDownloadReducer.onCancelled(addedCount = 2)
        assertEquals(CacheDownloadPhase.CANCELLED, cancelled.phase)
        assertFalse(cancelled.isAnimating)
        assertTrue(cancelled.showRow)
        assertFalse(cancelled.showCancelButton)
        assertTrue(cancelled.isStartButtonEnabled)
        assertEquals("Cancelled (2 cached).", cancelled.statusText)

        val completed = CacheDownloadReducer.onCompleted(addedCount = 1)
        assertEquals(CacheDownloadPhase.COMPLETED, completed.phase)
        assertFalse(completed.isAnimating)
        assertFalse(completed.showCancelButton)
        assertTrue(completed.isStartButtonEnabled)
        assertEquals("Cached 1 track(s) to Local Playlist.", completed.statusText)

        val failed = CacheDownloadReducer.onFailed("Network timeout")
        assertEquals(CacheDownloadPhase.FAILED, failed.phase)
        assertFalse(failed.isAnimating)
        assertFalse(failed.showCancelButton)
        assertTrue(failed.isStartButtonEnabled)
        assertFalse(failed.requiresSignIn)
        assertNull(failed.signInPlatform)
        assertEquals("Cache failed: Network timeout", failed.statusText)

        val signInFailed = CacheDownloadReducer.onFailed(
            message = "Sign in to Facebook first.",
            requiresSignIn = true,
            signInPlatform = MediaPlatform.FACEBOOK
        )
        assertEquals(CacheDownloadPhase.FAILED, signInFailed.phase)
        assertFalse(signInFailed.isAnimating)
        assertTrue(signInFailed.requiresSignIn)
        assertEquals(MediaPlatform.FACEBOOK, signInFailed.signInPlatform)
        assertEquals("Sign in to Facebook first.", signInFailed.statusText)
    }
}
