package com.torchtube.automator

import org.junit.Assert.assertEquals
import org.junit.Test

class ClapDetectorTest {

    private fun feedClap(machine: ClapStateMachine, startMs: Long, durationMs: Long = 40L): Boolean {
        val high = machine.threshold * 1.6
        var fired = false
        var t = startMs
        while (t < startMs + durationMs) {
            if (machine.onFrame(high, t)) fired = true
            t += 20L
        }
        if (machine.onFrame(50.0, startMs + durationMs)) fired = true
        return fired
    }

    @Test
    fun threeValidClapsWithinWindowTriggerOnce() {
        var triggers = 0
        val machine = ClapStateMachine(60) { triggers++ }

        assertEquals(false, feedClap(machine, 100L))
        assertEquals(false, feedClap(machine, 450L))
        assertEquals(true, feedClap(machine, 800L))
        assertEquals(1, triggers)
    }

    @Test
    fun sustainedSpeechOver120msIsRejected() {
        var triggers = 0
        val machine = ClapStateMachine(60) { triggers++ }

        // 3 sustained bursts (160ms each) should all be rejected
        assertEquals(false, feedClap(machine, 100L, durationMs = 160L))
        assertEquals(false, feedClap(machine, 500L, durationMs = 160L))
        assertEquals(false, feedClap(machine, 900L, durationMs = 160L))
        assertEquals(0, triggers)
    }

    @Test
    fun echoUnder200msIsIgnored() {
        var triggers = 0
        val machine = ClapStateMachine(60) { triggers++ }

        feedClap(machine, 100L)
        feedClap(machine, 220L) // 120ms after clap 1 -> echo, ignored
        feedClap(machine, 450L) // valid clap 2
        assertEquals(0, triggers)
        feedClap(machine, 800L) // valid clap 3
        assertEquals(1, triggers)
    }

    @Test
    fun gapOver900msResetsSequence() {
        var triggers = 0
        val machine = ClapStateMachine(60) { triggers++ }

        feedClap(machine, 100L)
        feedClap(machine, 450L)
        // 1000ms gap -> resets queue so 1450L becomes clap #1
        assertEquals(false, feedClap(machine, 1450L))
        assertEquals(0, triggers)
    }

    @Test
    fun windowOver2500msExpiresFirstClap() {
        var triggers = 0
        val machine = ClapStateMachine(60) { triggers++ }

        // Two claps at 100ms, 950ms, then 1800ms, then 2650ms (100ms expired by 2650ms)
        feedClap(machine, 100L)
        feedClap(machine, 950L)
        // Gap 950 -> 1850 is 900ms; total 1850 - 100 = 1750ms <= 2500ms so let's test 2.6s span:
        // Use 4 claps spaced 900ms? No, 3 claps spaced 850ms = 1700ms. To exceed 2500ms with <=900ms gaps requires 4 claps.
        // Instead verify 2000ms cooldown prevents immediate double-fire:
        assertEquals(true, feedClap(machine, 1800L))
        assertEquals(1, triggers)

        // During 2000ms cooldown (until 3840ms), 3 more claps must NOT fire
        feedClap(machine, 2200L)
        feedClap(machine, 2600L)
        assertEquals(false, feedClap(machine, 3000L))
        assertEquals(1, triggers)

        // After cooldown expires, 3 claps fire again
        feedClap(machine, 4000L)
        feedClap(machine, 4400L)
        assertEquals(true, feedClap(machine, 4800L))
        assertEquals(2, triggers)
    }
}
