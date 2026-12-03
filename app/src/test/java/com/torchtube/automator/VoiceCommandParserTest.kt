package com.torchtube.automator

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class VoiceCommandParserTest {

    @Test
    fun parsesStartAndStopCommands() {
        assertEquals(
            VoiceAction.START,
            VoiceCommandParser.parse(listOf("please lights and video now"), "lights and video")
        )
        assertEquals(
            VoiceAction.STOP,
            VoiceCommandParser.parse(listOf("STOP ROUTINE"), "lights and video")
        )
        assertEquals(
            VoiceAction.STOP,
            VoiceCommandParser.parse(listOf("turn off"), "lights and video")
        )
    }

    @Test
    fun parsesVolumeUpAndDownCommands() {
        assertEquals(
            VoiceAction.VOLUME_UP,
            VoiceCommandParser.parse(listOf("Volume Up"), "lights and video")
        )
        assertEquals(
            VoiceAction.VOLUME_UP,
            VoiceCommandParser.parse(listOf("make it louder"), "lights and video")
        )
        assertEquals(
            VoiceAction.VOLUME_DOWN,
            VoiceCommandParser.parse(listOf("volume down please"), "lights and video")
        )
        assertEquals(
            VoiceAction.VOLUME_DOWN,
            VoiceCommandParser.parse(listOf("lower volume"), "lights and video")
        )
    }

    @Test
    fun parsesFlashlightBrightnessCommands() {
        assertEquals(
            VoiceAction.TORCH_BRIGHTER,
            VoiceCommandParser.parse(listOf("flashlight brighter"), "lights and video")
        )
        assertEquals(
            VoiceAction.TORCH_BRIGHTER,
            VoiceCommandParser.parse(listOf("increase brightness"), "lights and video")
        )
        assertEquals(
            VoiceAction.TORCH_DIMMER,
            VoiceCommandParser.parse(listOf("flashlight dimmer"), "lights and video")
        )
        assertEquals(
            VoiceAction.TORCH_DIMMER,
            VoiceCommandParser.parse(listOf("torch dimmer"), "lights and video")
        )
    }

    @Test
    fun ignoresUnrecognizedSpeech() {
        assertNull(VoiceCommandParser.parse(listOf("hello world", "weather today"), "lights and video"))
        assertNull(VoiceCommandParser.parse(emptyList(), "lights and video"))
    }
}
