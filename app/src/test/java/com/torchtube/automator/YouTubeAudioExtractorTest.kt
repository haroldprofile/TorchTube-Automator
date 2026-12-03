package com.torchtube.automator

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class YouTubeAudioExtractorTest {

    @Test
    fun pickBestAudioStreamPrefersM4aOverWebmAndHighestBitrate() {
        val candidates = listOf(
            AudioStreamCandidate("https://example.com/160.webm", "webm", 160),
            AudioStreamCandidate("https://example.com/64.m4a", "m4a", 64),
            AudioStreamCandidate("https://example.com/128.m4a", "m4a", 128)
        )
        val best = YouTubeAudioExtractor.pickBestAudioStream(candidates)
        assertEquals("https://example.com/128.m4a", best?.url)
    }

    @Test
    fun pickBestAudioStreamFallsBackToWebmAndNullOnEmpty() {
        val webmOnly = listOf(
            AudioStreamCandidate("https://example.com/96.webm", "webm", 96),
            AudioStreamCandidate("https://example.com/160.opus", "opus", 160)
        )
        assertEquals("https://example.com/160.opus", YouTubeAudioExtractor.pickBestAudioStream(webmOnly)?.url)
        assertNull(YouTubeAudioExtractor.pickBestAudioStream(emptyList()))
    }

    @Test
    fun sanitizeFileNameCleansAndCapsLength() {
        assertEquals("yt_audio", YouTubeAudioExtractor.sanitizeFileName("   !!!   "))
        assertEquals("abc_123-XYZ", YouTubeAudioExtractor.sanitizeFileName("abc:123-XYZ/.."))
        assertEquals(48, YouTubeAudioExtractor.sanitizeFileName("a".repeat(80)).length)
    }

    @Test
    fun capPlaylistUrlsDeduplicatesAndCapsAtLimit() {
        val raw = (1..30).map { "https://www.youtube.com/watch?v=id_$it" } +
            listOf("https://www.youtube.com/watch?v=id_1", "")
        val capped = YouTubeAudioExtractor.capPlaylistUrls(raw)
        assertEquals(YouTubeAudioExtractor.MAX_PLAYLIST_CACHE_ITEMS, capped.size)
        assertEquals("https://www.youtube.com/watch?v=id_1", capped.first())
    }

    @Test
    fun isYouTubePlaylistUrlDetectsPlaylistsAccurately() {
        assertTrue(YouTubeAudioExtractor.isYouTubePlaylistUrl("https://www.youtube.com/playlist?list=PL123456"))
        assertTrue(YouTubeAudioExtractor.isYouTubePlaylistUrl("https://www.youtube.com/watch?v=abc&list=PL123456"))
        assertFalse(YouTubeAudioExtractor.isYouTubePlaylistUrl("https://www.youtube.com/watch?v=jfKfPfyJRdk"))
        assertFalse(YouTubeAudioExtractor.isYouTubePlaylistUrl("https://open.spotify.com/playlist/123"))
    }
}
