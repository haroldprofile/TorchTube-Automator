package com.torchtube.automator

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class WidgetStateMapperTest {

    @Test
    fun `running state maps to ON label and active 3D drawable across all styles`() {
        val dark = WidgetStateMapper.forState(isRunning = true, style = WidgetStyle.DARK)
        val light = WidgetStateMapper.forState(isRunning = true, style = WidgetStyle.LIGHT)
        val glass = WidgetStateMapper.forState(isRunning = true, style = WidgetStyle.GLASS)

        listOf(dark, light, glass).forEach { state ->
            assertTrue(state.isRunning)
            assertEquals("ON", state.label)
            assertEquals(R.drawable.bg_power_3d_on, state.buttonBgRes)
            assertEquals(WidgetStateMapper.COLOR_ON_ICON, state.iconTintColor)
        }

        assertEquals(R.drawable.bg_widget_container, dark.containerBgRes)
        assertEquals(R.drawable.bg_widget_container_light, light.containerBgRes)
        assertEquals(R.drawable.bg_widget_container_glass, glass.containerBgRes)

        assertEquals(WidgetStateMapper.COLOR_ON_LABEL_DARK, dark.stateTextColor)
        assertEquals(WidgetStateMapper.COLOR_ON_LABEL_LIGHT, light.stateTextColor)
        assertEquals(WidgetStateMapper.COLOR_ON_LABEL_GLASS, glass.stateTextColor)
    }

    @Test
    fun `stopped state maps to distinct OFF 3D drawables for Dark, Light, and Glassmorphism`() {
        val dark = WidgetStateMapper.forState(isRunning = false, style = WidgetStyle.DARK)
        val light = WidgetStateMapper.forState(isRunning = false, style = WidgetStyle.LIGHT)
        val glass = WidgetStateMapper.forState(isRunning = false, style = WidgetStyle.GLASS)

        assertFalse(dark.isRunning)
        assertEquals("OFF", dark.label)
        assertEquals(R.drawable.bg_power_3d_off, dark.buttonBgRes)
        assertEquals(WidgetStateMapper.COLOR_OFF_DARK, dark.iconTintColor)

        assertEquals(R.drawable.bg_power_3d_off_light, light.buttonBgRes)
        assertEquals(WidgetStateMapper.COLOR_OFF_LIGHT, light.iconTintColor)

        assertEquals(R.drawable.bg_power_3d_off_glass, glass.buttonBgRes)
        assertEquals(WidgetStateMapper.COLOR_OFF_GLASS, glass.iconTintColor)
    }

    @Test
    fun `widget style storage parsing defaults safely to DARK`() {
        assertEquals(WidgetStyle.DARK, WidgetStyle.fromStorage(null))
        assertEquals(WidgetStyle.DARK, WidgetStyle.fromStorage("unknown"))
        assertEquals(WidgetStyle.LIGHT, WidgetStyle.fromStorage("light"))
        assertEquals(WidgetStyle.GLASS, WidgetStyle.fromStorage("GLASS"))
    }

    @Test
    fun `responsive layout resolver selects 1x1, 2x1, 2x2 and respects fallback`() {
        assertEquals(
            WidgetLayoutKind.SIZE_1X1,
            WidgetLayoutKind.resolve(minWidthDp = 56, minHeightDp = 56, fallback = WidgetLayoutKind.SIZE_2X2)
        )
        assertEquals(
            WidgetLayoutKind.SIZE_2X1,
            WidgetLayoutKind.resolve(minWidthDp = 140, minHeightDp = 56, fallback = WidgetLayoutKind.SIZE_2X2)
        )
        assertEquals(
            WidgetLayoutKind.SIZE_2X2,
            WidgetLayoutKind.resolve(minWidthDp = 140, minHeightDp = 140, fallback = WidgetLayoutKind.SIZE_1X1)
        )
        assertEquals(
            WidgetLayoutKind.SIZE_2X1,
            WidgetLayoutKind.resolve(minWidthDp = 0, minHeightDp = 0, fallback = WidgetLayoutKind.SIZE_2X1)
        )
    }

    @Test
    fun `mode labels match expected human-readable strings`() {
        assertEquals("Torch + Media", WidgetStateMapper.modeLabel(RoutineActionMode.BOTH))
        assertEquals("Media Only", WidgetStateMapper.modeLabel(RoutineActionMode.MEDIA_ONLY))
        assertEquals("Flashlight Only", WidgetStateMapper.modeLabel(RoutineActionMode.FLASHLIGHT_ONLY))
    }

    @Test
    fun `widget toggle broadcast action is namespaced`() {
        assertTrue(
            TorchTubeWidgetProvider.ACTION_TOGGLE_ROUTINE.startsWith("com.torchtube.automator.action.")
        )
    }
}
