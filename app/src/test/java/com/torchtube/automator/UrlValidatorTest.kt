package com.torchtube.automator

import org.junit.Assert.assertFalse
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
    fun rejectsInvalidOrUnsupportedUrls() {
        assertFalse(UrlValidator.isValidMediaUrl(""))
        assertFalse(UrlValidator.isValidMediaUrl("not a url"))
        assertFalse(UrlValidator.isValidMediaUrl("ftp://www.youtube.com/watch?v=123"))
        assertFalse(UrlValidator.isValidMediaUrl("https://www.youtube.com/"))
        assertFalse(UrlValidator.isValidMediaUrl("https://youtu.be/"))
        assertFalse(UrlValidator.isValidMediaUrl("https://open.spotify.com/"))
        assertFalse(UrlValidator.isValidMediaUrl("spotify:track:"))
        assertFalse(UrlValidator.isValidMediaUrl("https://vimeo.com/123456"))
    }
}
