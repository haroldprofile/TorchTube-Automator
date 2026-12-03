package com.torchtube.automator

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RemoteProtocolTest {

    @Test
    fun encodeAndDecodeRoundTripPreservesCommandAndParams() {
        val req = RemoteRequest(
            pin = "4821",
            cmd = RemoteProtocol.CMD_SET_SCHEDULE,
            params = mapOf(
                "startEnabled" to "true",
                "startHour" to "6",
                "startMinute" to "45"
            )
        )
        val encoded = RemoteProtocol.encode(req)
        val decoded = RemoteProtocol.decode("/cmd?$encoded")
        assertNotNull(decoded)
        assertEquals("4821", decoded?.pin)
        assertEquals(RemoteProtocol.CMD_SET_SCHEDULE, decoded?.cmd)
        assertEquals("true", decoded?.params?.get("startEnabled"))
        assertEquals("6", decoded?.params?.get("startHour"))
        assertEquals("45", decoded?.params?.get("startMinute"))
    }

    @Test
    fun validatePinChecksExactMatchAndNonEmpty() {
        assertTrue(RemoteProtocol.validatePin("1234", " 1234 "))
        assertFalse(RemoteProtocol.validatePin("1234", "9999"))
        assertFalse(RemoteProtocol.validatePin("", ""))
    }

    @Test
    fun malformedInputReturnsNull() {
        assertNull(RemoteProtocol.decode(""))
        assertNull(RemoteProtocol.decode("pin=1234"))
    }

    @Test
    fun pairingQrRoundTripAndValidation() {
        val qr = RemoteProtocol.buildPairingQr(ip = "192.168.1.42", port = 8765, pin = "4821")
        val parsed = RemoteProtocol.parsePairingQr(qr)
        assertNotNull(parsed)
        assertEquals("192.168.1.42", parsed?.ip)
        assertEquals(8765, parsed?.port)
        assertEquals("4821", parsed?.pin)

        assertNull(RemoteProtocol.parsePairingQr("https://example.com"))
        assertNull(RemoteProtocol.parsePairingQr("torchtube://pair?ip=192.168.1.42"))
    }

    @Test
    fun parseStatusReplyExtractsLiveHostMetrics() {
        val status = RemoteProtocol.parseStatusReply(
            "OK:STATUS:torch=ON|vol=80|mode=BOTH|playing=Morning Track.mp3"
        )
        assertEquals("ON", status["torch"])
        assertEquals("80", status["vol"])
        assertEquals("BOTH", status["mode"])
        assertEquals("Morning Track.mp3", status["playing"])
        assertTrue(RemoteProtocol.parseStatusReply("ERR:BAD_PIN").isEmpty())
    }

    @Test
    fun setVolumeAndTrackCommandsEncodeAndDecodeCleanly() {
        val volReq = RemoteRequest(pin = "1234", cmd = RemoteProtocol.CMD_SET_VOL, params = mapOf("percent" to "65"))
        val decodedVol = RemoteProtocol.decode(RemoteProtocol.encode(volReq))
        assertEquals(RemoteProtocol.CMD_SET_VOL, decodedVol?.cmd)
        assertEquals("65", decodedVol?.params?.get("percent"))

        val nextReq = RemoteProtocol.decode(RemoteProtocol.encode(RemoteRequest("1234", RemoteProtocol.CMD_NEXT_TRACK)))
        assertEquals(RemoteProtocol.CMD_NEXT_TRACK, nextReq?.cmd)
    }
}
