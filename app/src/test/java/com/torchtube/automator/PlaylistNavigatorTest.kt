package com.torchtube.automator

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PlaylistNavigatorTest {

    @Test
    fun sequentialPlaybackWithoutLoopStopsAtEnd() {
        val nav = PlaylistNavigator(trackCount = 3, loop = false, shuffle = false)
        assertEquals(0, nav.currentIndex())
        assertEquals(1, nav.next())
        assertEquals(2, nav.next())
        assertNull(nav.next())
    }

    @Test
    fun loopWrapsForwardAndBackward() {
        val nav = PlaylistNavigator(trackCount = 3, loop = true, shuffle = false)
        assertEquals(0, nav.currentIndex())
        assertEquals(2, nav.previous())
        assertEquals(0, nav.next())
        assertEquals(1, nav.next())
        assertEquals(2, nav.next())
        assertEquals(0, nav.next())
    }

    @Test
    fun shuffleVisitsEveryTrackOncePerPass() {
        val nav = PlaylistNavigator(trackCount = 4, loop = false, shuffle = true, seed = 42L)
        val visited = mutableListOf<Int>()
        nav.currentIndex()?.let { visited.add(it) }
        while (true) {
            val n = nav.next() ?: break
            visited.add(n)
        }
        assertEquals(4, visited.size)
        assertTrue(visited.containsAll(listOf(0, 1, 2, 3)))
    }

    @Test
    fun playlistSerializerRoundTripPreservesSpecialCharacters() {
        val tracks = listOf(
            AudioTrack("content://media/external/audio/101?name=a&b", "Song 1 - Morning.mp3"),
            AudioTrack("content://docs/tree/music/202", "Track\tTwo")
        )
        val encoded = PlaylistSerializer.encode(tracks)
        val decoded = PlaylistSerializer.decode(encoded)
        assertEquals(tracks, decoded)
    }
}
