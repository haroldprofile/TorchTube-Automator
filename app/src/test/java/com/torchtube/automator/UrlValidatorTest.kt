package com.torchtube.automator

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class UrlValidatorTest {

    @Test
    fun acceptsValidYouTubeAndMusicLinks() {
        assertTrue(UrlValidator.isValidYouTubeUrl("https://www.youtube.com/watch?v=jfKfPfyJRdk"))
        assertTrue(UrlValidator.isValidYouTubeUrl("https://youtu.be/jfKfPfyJRdk"))
        assertTrue(UrlValidator.isValidYouTubeUrl("https://m.youtube.com/watch?v=dQw4w9WgXcQ&t=12s"))
        assertTrue(UrlValidator.isValidYouTubeUrl("https://www.youtube.com/playlist?list=PL123456789"))
        assertTrue(UrlValidator.isValidYouTubeUrl("https://www.youtube.com/shorts/abcDEF123"))
        assertTrue(UrlValidator.isValidYouTubeUrl("https://music.youtube.com/watch?v=jfKfPfyJRdk"))
    }

    @Test
    fun acceptsValidSpotifyLinksAndPlaylists() {
        assertTrue(UrlValidator.isSpotifyUrl("https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC"))
        assertTrue(UrlValidator.isSpotifyUrl("https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=1234"))
        assertTrue(UrlValidator.isSpotifyUrl("https://open.spotify.com/album/1DFixLWuPkv3KT3TnV35m3"))
        assertTrue(UrlValidator.isSpotifyUrl("https://spotify.link/AbCdEfGhIj"))
        assertTrue(UrlValidator.isSpotifyUrl("spotify:playlist:37i9dQZF1DXcBWIGoYBM5M"))
        assertTrue(UrlValidator.isValidMediaUrl("https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M"))
    }

    @Test
    fun acceptsValidTikTokDailymotionAndFacebookLinks() {
        assertTrue(UrlValidator.isTikTokUrl("https://www.tiktok.com/@creator/video/7123456789012345678"))
        assertTrue(UrlValidator.isTikTokUrl("https://m.tiktok.com/v/7123456789012345678.html"))
        assertTrue(UrlValidator.isTikTokUrl("https://vm.tiktok.com/ZM8abc123/"))
        assertTrue(UrlValidator.isTikTokUrl("https://vt.tiktok.com/ZS8xyz789/"))
        assertTrue(UrlValidator.isTikTokUrl("https://www.tiktok.com/t/ZT8abc123/"))

        assertTrue(UrlValidator.isDailymotionUrl("https://www.dailymotion.com/video/x8abcde"))
        assertTrue(UrlValidator.isDailymotionUrl("https://m.dailymotion.com/video/x8abcde_sample-title"))
        assertTrue(UrlValidator.isDailymotionUrl("https://geo.dailymotion.com/embed/video/x8abcde"))
        assertTrue(UrlValidator.isDailymotionUrl("https://dai.ly/x8abcde"))

        assertTrue(UrlValidator.isFacebookUrl("https://www.facebook.com/watch/?v=1234567890"))
        assertTrue(UrlValidator.isFacebookUrl("https://www.facebook.com/reel/9876543210"))
        assertTrue(UrlValidator.isFacebookUrl("https://www.facebook.com/share/v/abc123XYZ/"))
        assertTrue(UrlValidator.isFacebookUrl("https://www.facebook.com/SomePage/videos/555666777"))
        assertTrue(UrlValidator.isFacebookUrl("https://m.facebook.com/story.php?story_fbid=111&id=222"))
        assertTrue(UrlValidator.isFacebookUrl("https://fb.watch/abcDEF123/"))

        assertEquals(MediaPlatform.YOUTUBE, UrlValidator.detectPlatform("https://youtu.be/jfKfPfyJRdk"))
        assertEquals(MediaPlatform.SPOTIFY, UrlValidator.detectPlatform("spotify:track:4uLU6hMCjMI75M1A2tKUQC"))
        assertEquals(MediaPlatform.TIKTOK, UrlValidator.detectPlatform("https://vm.tiktok.com/ZM8abc123/"))
        assertEquals(MediaPlatform.DAILYMOTION, UrlValidator.detectPlatform("https://dai.ly/x8abcde"))
        assertEquals(MediaPlatform.FACEBOOK, UrlValidator.detectPlatform("https://fb.watch/abcDEF123/"))
    }

    @Test
    fun normalizesShareUrlsWithoutDroppingContentParams() {
        assertEquals(
            "https://www.youtube.com/watch?v=jfKfPfyJRdk",
            UrlValidator.normalizeShareUrl("  https://www.youtube.com/watch?v=jfKfPfyJRdk&si=track123&utm_source=share  ")
        )
        assertEquals(
            "https://www.facebook.com/story.php?story_fbid=111&id=222",
            UrlValidator.normalizeShareUrl("https://www.facebook.com/story.php?story_fbid=111&id=222&fbclid=IwAR123")
        )
        assertEquals(
            "spotify:playlist:37i9dQZF1DXcBWIGoYBM5M",
            UrlValidator.normalizeShareUrl("  spotify:playlist:37i9dQZF1DXcBWIGoYBM5M  ")
        )
        assertEquals(
            "https://www.tiktok.com/%40user%20name/video/123",
            UrlValidator.normalizeShareUrl("https://www.tiktok.com/%40user%20name/video/123?tt_from=copy&is_from_webapp=1")
        )
        assertEquals(
            "https://www.facebook.com/story.php?story_fbid=111&next=https%3A%2F%2Ffb.com%2Fa%20b#frag%201",
            UrlValidator.normalizeShareUrl("https://www.facebook.com/story.php?story_fbid=111&next=https%3A%2F%2Ffb.com%2Fa%20b&fbclid=IwAR#frag%201")
        )
    }

    @Test
    fun rejectsInvalidOrUnsupportedUrls() {
        assertFalse(UrlValidator.isValidMediaUrl(""))
        assertFalse(UrlValidator.isValidMediaUrl("not a url"))
        assertFalse(UrlValidator.isValidMediaUrl("ftp://www.youtube.com/watch?v=123"))
        assertFalse(UrlValidator.isValidMediaUrl("https://www.youtube.com/"))
        assertFalse(UrlValidator.isValidMediaUrl("https://youtu.be/"))
        assertFalse(UrlValidator.isValidMediaUrl("https://open.spotify.com/"))
        assertFalse(UrlValidator.isValidMediaUrl("spotify:track:"))
        assertFalse(UrlValidator.isValidMediaUrl("https://vimeo.com/123456"))
        assertFalse(UrlValidator.isValidMediaUrl("https://www.tiktok.com/"))
        assertFalse(UrlValidator.isValidMediaUrl("https://www.tiktok.com/login"))
        assertFalse(UrlValidator.isValidMediaUrl("https://www.tiktok.com/signup"))
        assertFalse(UrlValidator.isValidMediaUrl("https://www.tiktok.com/explore"))
        assertFalse(UrlValidator.isValidMediaUrl("https://www.tiktok.com/about"))
        assertFalse(UrlValidator.isValidMediaUrl("https://www.tiktok.com/search?q=music"))
        assertFalse(UrlValidator.isValidMediaUrl("https://vm.tiktok.com/"))
        assertFalse(UrlValidator.isValidMediaUrl("https://www.dailymotion.com/"))
        assertFalse(UrlValidator.isValidMediaUrl("https://www.dailymotion.com/video/"))
        assertFalse(UrlValidator.isValidMediaUrl("https://dai.ly/"))
        assertFalse(UrlValidator.isValidMediaUrl("https://www.facebook.com/"))
        assertFalse(UrlValidator.isValidMediaUrl("https://www.facebook.com/watch/"))
        assertFalse(UrlValidator.isValidMediaUrl("https://www.facebook.com/login"))
        assertFalse(UrlValidator.isFacebookUrl("https://www.facebook.com/login?v=123"))
        assertFalse(UrlValidator.isValidMediaUrl("https://www.facebook.com/share/"))
        assertFalse(UrlValidator.isValidMediaUrl("https://www.facebook.com/share/r/"))
        assertFalse(UrlValidator.isValidMediaUrl("https://www.facebook.com/share/v/"))
        assertFalse(UrlValidator.isValidMediaUrl("https://www.facebook.com/share/p/"))
        assertTrue(UrlValidator.isValidMediaUrl("https://www.facebook.com/share/r/abc123/"))
        assertTrue(UrlValidator.isValidMediaUrl("https://www.facebook.com/share/p/xyz789/"))
        assertFalse(UrlValidator.isValidMediaUrl("https://fb.watch/"))
        assertNull(UrlValidator.detectPlatform("https://evil-tiktok.com/@user/video/123"))
    }
}
