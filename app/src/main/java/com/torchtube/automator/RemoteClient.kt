package com.torchtube.automator

import android.annotation.SuppressLint
import android.bluetooth.BluetoothManager
import android.content.Context
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.SocketTimeoutException
import java.net.URL
import java.util.UUID

data class DiscoveredHost(val name: String, val ip: String, val port: Int)

object RemoteClient {

    fun discoverWifiHosts(timeoutMs: Int = 1500): List<DiscoveredHost> {
        val found = LinkedHashMap<String, DiscoveredHost>()
        var socket: DatagramSocket? = null
        try {
            socket = DatagramSocket().apply {
                broadcast = true
                soTimeout = timeoutMs
            }
            val msg = RemoteProtocol.DISCOVER_PING.toByteArray()
            val packet = DatagramPacket(
                msg,
                msg.size,
                InetAddress.getByName("255.255.255.255"),
                RemoteProtocol.WIFI_DISCOVERY_PORT
            )
            socket.send(packet)

            val deadline = System.currentTimeMillis() + timeoutMs
            val buf = ByteArray(256)
            while (System.currentTimeMillis() < deadline) {
                try {
                    val reply = DatagramPacket(buf, buf.size)
                    socket.receive(reply)
                    val text = String(reply.data, 0, reply.length).trim()
                    val parts = text.split("|")
                    if (parts.size >= 4 && parts[0] == RemoteProtocol.DISCOVER_PREFIX) {
                        val ip = parts[2].ifBlank { reply.address.hostAddress.orEmpty() }
                        val port = parts[3].toIntOrNull() ?: RemoteProtocol.WIFI_HTTP_PORT
                        found[ip] = DiscoveredHost(name = parts[1], ip = ip, port = port)
                    }
                } catch (_: SocketTimeoutException) {
                    break
                }
            }
        } catch (_: Exception) {
        } finally {
            try { socket?.close() } catch (_: Exception) {}
        }
        return found.values.toList()
    }

    fun sendWifi(
        ip: String,
        request: RemoteRequest,
        port: Int = RemoteProtocol.WIFI_HTTP_PORT
    ): String {
        val cleanIp = ip.trim()
        if (cleanIp.isEmpty()) return "ERR:Enter Host IP first"
        val query = RemoteProtocol.encode(request)
        var conn: HttpURLConnection? = null
        return try {
            val url = URL("http://$cleanIp:$port/cmd?$query")
            conn = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 3_000
                readTimeout = 3_000
            }
            val stream = if (conn.responseCode in 200..299) conn.inputStream else conn.errorStream
            stream?.bufferedReader()?.use { it.readText().trim() } ?: "ERR:HTTP_${conn.responseCode}"
        } catch (e: Exception) {
            "ERR:${e.message ?: "Wi-Fi connection failed"}"
        } finally {
            conn?.disconnect()
        }
    }

    @SuppressLint("MissingPermission")
    fun getPairedBluetoothDevices(context: Context): List<Pair<String, String>> {
        if (!RemoteServer.hasBluetoothConnectPermission(context)) return emptyList()
        val btManager = context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
            ?: return emptyList()
        val adapter = btManager.adapter ?: return emptyList()
        if (!adapter.isEnabled) return emptyList()
        return try {
            adapter.bondedDevices.map { device ->
                val label = (device.name ?: "Bluetooth Device") + " (${device.address})"
                label to device.address
            }.sortedBy { it.first }
        } catch (_: SecurityException) {
            emptyList()
        }
    }

    @SuppressLint("MissingPermission")
    fun sendBluetooth(context: Context, address: String, request: RemoteRequest): String {
        if (!RemoteServer.hasBluetoothConnectPermission(context)) {
            return "ERR:Bluetooth permission required"
        }
        val cleanAddr = address.trim()
        if (cleanAddr.isEmpty()) return "ERR:Select a paired Bluetooth device"
        val btManager = context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
            ?: return "ERR:Bluetooth unavailable"
        val adapter = btManager.adapter ?: return "ERR:Bluetooth unavailable"
        if (!adapter.isEnabled) return "ERR:Turn Bluetooth ON first"

        return try {
            val device = adapter.getRemoteDevice(cleanAddr)
            val socket = device.createRfcommSocketToServiceRecord(
                UUID.fromString(RemoteProtocol.BT_UUID_STRING)
            )
            socket.use { s ->
                s.connect()
                val writer = OutputStreamWriter(s.outputStream)
                writer.write("${RemoteProtocol.encode(request)}\n")
                writer.flush()
                val reader = BufferedReader(InputStreamReader(s.inputStream))
                reader.readLine()?.trim() ?: "ERR:Empty response"
            }
        } catch (e: Exception) {
            "ERR:${e.message ?: "Bluetooth connection failed"}"
        }
    }
}
