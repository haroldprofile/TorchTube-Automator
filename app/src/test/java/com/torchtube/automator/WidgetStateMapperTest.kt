package com.torchtube.automator

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class WidgetStateMapperTest {

    @Test
    fun `running state maps to ON label and active 3D drawable`() {
        val state = WidgetStateMapper.forRunningState(isRunning = true)

        assertTrue(state.isRunning)
        assertEquals("ON", state.label)
        assertEquals(R.drawable.bg_power_3d_on, state.buttonBgRes)
        assertEquals(WidgetStateMapper.COLOR_ON_ICON, state.iconTintColor)
        assertEquals(WidgetStateMapper.COLOR_ON_LABEL, state.stateTextColor)
    }

    @Test
    fun `stopped state maps to OFF label and standby 3D drawable`() {
        val state = WidgetStateMapper.forRunningState(isRunning = false)

        assertFalse(state.isRunning)
        assertEquals("OFF", state.label)
        assertEquals(R.drawable.bg_power_3d_off, state.buttonBgRes)
        assertEquals(WidgetStateMapper.COLOR_OFF_MUTED, state.iconTintColor)
        assertEquals(WidgetStateMapper.COLOR_OFF_MUTED, state.stateTextColor)
    }

    @Test
    fun `widget toggle broadcast action is namespaced`() {
        assertTrue(
            TorchTubeWidgetProvider.ACTION_TOGGLE_ROUTINE.startsWith("com.torchtube.automator.action.")
        )
    }
}
