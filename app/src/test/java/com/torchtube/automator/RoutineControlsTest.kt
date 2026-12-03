package com.torchtube.automator

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RoutineControlsTest {

    @Test
    fun percentToStreamVolumeMapsAndClampsCorrectly() {
        assertEquals(0, RoutineExecutor.percentToStreamVolume(0, 15))
        assertEquals(8, RoutineExecutor.percentToStreamVolume(50, 15))
        assertEquals(15, RoutineExecutor.percentToStreamVolume(100, 15))
        assertEquals(0, RoutineExecutor.percentToStreamVolume(-20, 15))
        assertEquals(15, RoutineExecutor.percentToStreamVolume(140, 15))
        assertEquals(0, RoutineExecutor.percentToStreamVolume(50, 0))
    }

    @Test
    fun streamVolumeToPercentMapsAndClampsCorrectly() {
        assertEquals(0, RoutineExecutor.streamVolumeToPercent(0, 15))
        assertEquals(53, RoutineExecutor.streamVolumeToPercent(8, 15))
        assertEquals(100, RoutineExecutor.streamVolumeToPercent(15, 15))
        assertEquals(0, RoutineExecutor.streamVolumeToPercent(5, 0))
    }

    @Test
    fun routineActionModeFlagsMatchExpectedTargets() {
        assertTrue(RoutineActionMode.BOTH.includesTorch)
        assertTrue(RoutineActionMode.BOTH.includesMedia)

        assertFalse(RoutineActionMode.MEDIA_ONLY.includesTorch)
        assertTrue(RoutineActionMode.MEDIA_ONLY.includesMedia)

        assertTrue(RoutineActionMode.FLASHLIGHT_ONLY.includesTorch)
        assertFalse(RoutineActionMode.FLASHLIGHT_ONLY.includesMedia)
    }
}
