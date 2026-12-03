package com.torchtube.automator

import java.net.URLDecoder
import java.net.URLEncoder

data class RemoteRequest(
    val pin: String,
    val cmd: String,
    val params: Map<String, String> = emptyMap()
)

data class PairingQrPayload(
    val ip: String,
    val port: Int,
    val pin: String
)

object RemoteProtocol {
    const val WIFI_HTTP_PORT = 8765
    const val WIFI_DISCOVERY_PORT = 8766
    const val DISCOVER_PING = "TORCHTUBE_DISCOVER"
    const val DISCOVER_PREFIX = "TORCHTUBE_HOST"
    const val BT_SERVICE_NAME = "TorchTubeRemote"
    const val BT_UUID_STRING = "8f4b2c10-6a9d-4e3b-9c2f-7d1e5a8b4c90"
    const val PAIRING_QR_PREFIX = "torchtube://pair?"

    const val CMD_PING = "PING"
    const val CMD_STATUS = "STATUS"
    const val CMD_START = "START"
    const val CMD_STOP = "STOP"
    const val CMD_TORCH_ON = "TORCH_ON"
    const val CMD_TORCH_OFF = "TORCH_OFF"
    const val CMD_VOL_UP = "VOL_UP"
    const val CMD_VOL_DOWN = "VOL_DOWN"
    const val CMD_SET_VOL = "SET_VOL"
    const val CMD_PREV_TRACK = "PREV_TRACK"
    const val CMD_NEXT_TRACK = "NEXT_TRACK"
    const val CMD_SET_MODE = "SET_MODE"
    const val CMD_SET_SCHEDULE = "SET_SCHEDULE"

    fun encode(request: RemoteRequest): String {
        val parts = mutableListOf(
            "pin=${URLEncoder.encode(request.pin, "UTF-8")}",
            "cmd=${URLEncoder.encode(request.cmd, "UTF-8")}"
        )
        request.params.forEach { (k, v) ->
            parts.add("${URLEncoder.encode(k, "UTF-8")}=${URLEncoder.encode(v, "UTF-8")}")
        }
        return parts.joinToString("&")
    }

    fun decode(raw: String): RemoteRequest? {
        val query = raw.trim().substringAfter("?", raw.trim())
        if (query.isBlank()) return null

        val map = LinkedHashMap<String, String>()
        for (pair in query.split("&")) {
            val eqIdx = pair.indexOf('=')
            if (eqIdx <= 0) continue
            val key = try {
                URLDecoder.decode(pair.substring(0, eqIdx), "UTF-8")
            } catch (_: Exception) {
                continue
            }
            val value = try {
                URLDecoder.decode(pair.substring(eqIdx + 1), "UTF-8")
            } catch (_: Exception) {
                continue
            }
            map[key] = value
        }

        val cmd = map.remove("cmd")?.trim()?.uppercase().orEmpty()
        if (cmd.isEmpty()) return null
        val pin = map.remove("pin")?.trim().orEmpty()
        return RemoteRequest(pin = pin, cmd = cmd, params = map)
    }

    fun validatePin(expectedPin: String, providedPin: String): Boolean {
        val expected = expectedPin.trim()
        val provided = providedPin.trim()
        return expected.isNotEmpty() && expected == provided
    }

    fun buildPairingQr(ip: String, port: Int = WIFI_HTTP_PORT, pin: String): String {
        val encodedIp = URLEncoder.encode(ip.trim(), "UTF-8")
        val encodedPin = URLEncoder.encode(pin.trim(), "UTF-8")
        return "${PAIRING_QR_PREFIX}ip=$encodedIp&port=$port&pin=$encodedPin"
    }

    fun parsePairingQr(raw: String): PairingQrPayload? {
        val trimmed = raw.trim()
        if (!trimmed.startsWith(PAIRING_QR_PREFIX, ignoreCase = true)) return null
        val query = trimmed.substring(PAIRING_QR_PREFIX.length)
        if (query.isBlank()) return null

        val map = LinkedHashMap<String, String>()
        for (pair in query.split("&")) {
            val eqIdx = pair.indexOf('=')
            if (eqIdx <= 0) continue
            val key = try {
                URLDecoder.decode(pair.substring(0, eqIdx), "UTF-8").lowercase()
            } catch (_: Exception) {
                continue
            }
            val value = try {
                URLDecoder.decode(pair.substring(eqIdx + 1), "UTF-8")
            } catch (_: Exception) {
                continue
            }
            map[key] = value
        }

        val ip = map["ip"]?.trim().orEmpty()
        val pin = map["pin"]?.trim().orEmpty()
        if (ip.isEmpty() || pin.isEmpty()) return null
        val port = map["port"]?.toIntOrNull()?.takeIf { it in 1..65535 } ?: WIFI_HTTP_PORT
        return PairingQrPayload(ip = ip, port = port, pin = pin)
    }

    fun parseStatusReply(reply: String): Map<String, String> {
        val prefix = "OK:STATUS:"
        if (!reply.startsWith(prefix)) return emptyMap()
        val payload = reply.removePrefix(prefix)
        val map = LinkedHashMap<String, String>()
        for (entry in payload.split("|")) {
            val eq = entry.indexOf('=')
            if (eq <= 0) continue
            map[entry.substring(0, eq).trim()] = entry.substring(eq + 1).trim()
        }
        return map
    }
}
