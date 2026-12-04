package com.torchtube.automator

import org.junit.Assert.assertEquals
import org.junit.Test

class PlaylistSourceTest {

    @Test
    fun resolvesExplicitPlatformTagsAndLocalFallback() {
        assertEquals(
            PlaylistSource.YOUTUBE,
            PlaylistSourceResolver.resolve(AudioTrack("file:///offline/yt.m4a", "YT", "YOUTUBE"))
        )
        assertEquals(
            PlaylistSource.SPOTIFY,
            PlaylistSourceResolver.resolve(AudioTrack("https://open.spotify.com/track/123", "SP", "spotify"))
        )
        assertEquals(
            PlaylistSource.TIKTOK,
            PlaylistSourceResolver.resolve(AudioTrack("file:///offline/tt.mp4", "TT", "TIKTOK"))
        )
        assertEquals(
            PlaylistSource.DAILYMOTION,
            PlaylistSourceResolver.resolve(AudioTrack("file:///offline/dm.mp4", "DM", "DAILYMOTION"))
        )
        assertEquals(
            PlaylistSource.FACEBOOK,
            PlaylistSourceResolver.resolve(AudioTrack("file:///offline/fb.mp4", "FB", "FACEBOOK"))
        )
        assertEquals(
            PlaylistSource.LOCAL,
            PlaylistSourceResolver.resolve(AudioTrack("content://media/external/audio/1", "Local", "LOCAL"))
        )
    }

    @Test
    fun fallsBackToUriPlatformDetectionAndLocalForLegacyOrUnknownTracks() {
        assertEquals(
            PlaylistSource.YOUTUBE,
            PlaylistSourceResolver.resolve(AudioTrack("https://youtu.be/dQw4w9WgXcQ", "YT Link"))
        )
        assertEquals(
            PlaylistSource.TIKTOK,
            PlaylistSourceResolver.resolve(AudioTrack("https://vm.tiktok.com/ZM8abc/", "TT Link"))
        )
        assertEquals(
            PlaylistSource.DAILYMOTION,
            PlaylistSourceResolver.resolve(AudioTrack("https://dai.ly/x8abcde", "DM Link"))
        )
        assertEquals(
            PlaylistSource.FACEBOOK,
            PlaylistSourceResolver.resolve(AudioTrack("https://fb.watch/abc123/", "FB Link"))
        )
        assertEquals(
            PlaylistSource.LOCAL,
            PlaylistSourceResolver.resolve(AudioTrack("file:///data/user/0/app/files/offline_audio/legacy.m4a", "Legacy Cached"))
        )
        assertEquals(
            PlaylistSource.LOCAL,
            PlaylistSourceResolver.resolve(AudioTrack("content://docs/1", "Picked Audio", "UNKNOWN_SOURCE"))
        )
    }

    @Test
    fun serializerRoundTripsTaggedTracksAndDecodesLegacyTwoColumnEntries() {
        val tracks = listOf(
            AudioTrack("file:///offline/yt1.m4a", "YouTube Song", "YOUTUBE"),
            AudioTrack("file:///offline/tt1.mp4", "TikTok Clip", "TIKTOK"),
            AudioTrack("file:///offline/dm1.mp4", "Dailymotion Clip", "DAILYMOTION"),
            AudioTrack("file:///offline/fb1.mp4", "Facebook Clip", "FACEBOOK"),
            AudioTrack("content://media/1", "Local Song", "LOCAL")
        )
        val encoded = PlaylistSerializer.encode(tracks)
        val decoded = PlaylistSerializer.decode(encoded)
        assertEquals(tracks, decoded)

        val legacyRaw = "content%3A%2F%2Fmedia%2F99\tLegacy+Track\nfile%3A%2F%2F%2Foffline%2Fold.m4a\tOld+Cached"
        val legacyDecoded = PlaylistSerializer.decode(legacyRaw)
        assertEquals(2, legacyDecoded.size)
        assertEquals("", legacyDecoded[0].source)
        assertEquals(PlaylistSource.LOCAL, PlaylistSourceResolver.resolve(legacyDecoded[0]))
        assertEquals(PlaylistSource.LOCAL, PlaylistSourceResolver.resolve(legacyDecoded[1]))
    }
}
