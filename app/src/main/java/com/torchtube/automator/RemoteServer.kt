package com.torchtube.automator

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothServerSocket
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import androidx.core.content.ContextCompat
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.ServerSocket
import java.util.UUID

class RemoteServer(private val context: Context) {

    @Volatile
    private var running = false

    private var httpSocket: ServerSocket? = null
    private var udpSocket: DatagramSocket? = null
    private var btServerSocket: BluetoothServerSocket? = null

    private var httpThread: Thread? = null
    private var udpThread: Thread? = null
    private var btThread: Thread? = null

    fun start() {
        if (running) return
        running = true
        startHttpServer()
        startUdpDiscoveryResponder()
        startBluetoothServer()
    }

    fun stop() {
        running = false
        try { httpSocket?.close() } catch (_: Exception) {}
        try { udpSocket?.close() } catch (_: Exception) {}
        try { btServerSocket?.close() } catch (_: Exception) {}
        httpSocket = null
        udpSocket = null
        btServerSocket = null

        httpThread?.interrupt()
        udpThread?.interrupt()
        btThread?.interrupt()
        httpThread = null
        udpThread = null
        btThread = null
    }

    private fun startHttpServer() {
        httpThread = Thread({
            try {
                val server = ServerSocket(RemoteProtocol.WIFI_HTTP_PORT).also { httpSocket = it }
                while (running && !Thread.currentThread().isInterrupted) {
                    val client = server.accept()
                    Thread({
                        try {
                            client.soTimeout = 3_000
                            val reader = BufferedReader(InputStreamReader(client.getInputStream()))
                            val firstLine = reader.readLine().orEmpty()
                            val path = firstLine.split(" ").getOrNull(1).orEmpty()
                            val responseText = handleRequest(context, path)
                            val writer = OutputStreamWriter(client.getOutputStream())
                            writer.write(
                                "HTTP/1.1 200 OK\r\n" +
                                    "Content-Type: text/plain; charset=utf-8\r\n" +
                                    "Connection: close\r\n\r\n" +
                                    responseText
                            )
                            writer.flush()
                        } catch (e: Exception) {
                            Log.w(TAG, "HTTP client error", e)
                        } finally {
                            try { client.close() } catch (_: Exception) {}
                        }
                    }, "TorchTube-HttpClient").start()
                }
            } catch (e: Exception) {
                if (running) Log.w(TAG, "Wi-Fi HTTP server stopped", e)
            }
        }, "TorchTube-HttpServer").apply { start() }
    }

    private fun startUdpDiscoveryResponder() {
        udpThread = Thread({
            try {
                val socket = DatagramSocket(RemoteProtocol.WIFI_DISCOVERY_PORT).apply {
                    broadcast = true
                }.also { udpSocket = it }
                val buf = ByteArray(256)
                while (running && !Thread.currentThread().isInterrupted) {
                    val packet = DatagramPacket(buf, buf.size)
                    socket.receive(packet)
                    val msg = String(packet.data, 0, packet.length).trim()
                    if (msg == RemoteProtocol.DISCOVER_PING) {
                        val ip = getLocalWifiIp()
                        val payload = "${RemoteProtocol.DISCOVER_PREFIX}|${Build.MODEL}|$ip|${RemoteProtocol.WIFI_HTTP_PORT}"
                        val bytes = payload.toByteArray()
                        val reply = DatagramPacket(bytes, bytes.size, packet.address, packet.port)
                        socket.send(reply)
                    }
                }
            } catch (e: Exception) {
                if (running) Log.w(TAG, "UDP discovery stopped", e)
            }
        }, "TorchTube-UdpDiscovery").apply { start() }
    }

    @SuppressLint("MissingPermission")
    private fun startBluetoothServer() {
        if (!hasBluetoothConnectPermission(context)) return
        val btManager = context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager ?: return
        val adapter = btManager.adapter ?: return
        if (!adapter.isEnabled) return

        btThread = Thread({
            try {
                val server = adapter.listenUsingRfcommWithServiceRecord(
                    RemoteProtocol.BT_SERVICE_NAME,
                    UUID.fromString(RemoteProtocol.BT_UUID_STRING)
                ).also { btServerSocket = it }

                while (running && !Thread.currentThread().isInterrupted) {
                    val socket = server.accept()
                    try {
                        val reader = BufferedReader(InputStreamReader(socket.inputStream))
                        val rawLine = reader.readLine().orEmpty()
                        val responseText = handleRequest(context, rawLine)
                        val writer = OutputStreamWriter(socket.outputStream)
                        writer.write("$responseText\n")
                        writer.flush()
                    } catch (e: Exception) {
                        Log.w(TAG, "BT client error", e)
                    } finally {
                        try { socket.close() } catch (_: Exception) {}
                    }
                }
            } catch (e: Exception) {
                if (running) Log.w(TAG, "BT server stopped", e)
            }
        }, "TorchTube-BtServer").apply { start() }
    }

    companion object {
        private const val TAG = "RemoteServer"

        fun hasBluetoothConnectPermission(context: Context): Boolean {
            return Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
                ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.BLUETOOTH_CONNECT
                ) == PackageManager.PERMISSION_GRANTED
        }

        fun getLocalWifiIp(): String {
            return try {
                val interfaces = NetworkInterface.getNetworkInterfaces()
                while (interfaces.hasMoreElements()) {
                    val iface = interfaces.nextElement()
                    if (!iface.isUp || iface.isLoopback) continue
                    val addrs = iface.inetAddresses
                    while (addrs.hasMoreElements()) {
                        val addr = addrs.nextElement()
                        if (!addr.isLoopbackAddress && addr is Inet4Address) {
                            return addr.hostAddress ?: continue
                        }
                    }
                }
                "Unavailable"
            } catch (_: Exception) {
                "Unavailable"
            }
        }

        fun handleRequest(context: Context, raw: String): String {
            val appContext = context.applicationContext
            val req = RemoteProtocol.decode(raw) ?: return "ERR:INVALID_REQUEST"
            val prefs = Prefs(appContext)
            if (!RemoteProtocol.validatePin(prefs.remotePin, req.pin)) {
                return "ERR:BAD_PIN"
            }

            return when (req.cmd) {
                RemoteProtocol.CMD_PING -> "OK:PONG:${Build.MODEL}"
                RemoteProtocol.CMD_STATUS -> {
                    val torch = if (RoutineExecutor.isTorchOn) "ON" else "OFF"
                    val vol = RoutineExecutor.getCurrentVolumePercent(appContext)
                    val mode = prefs.routineActionMode.name
                    val playing = RoutineExecutor.nowPlayingTitle
                        .replace("|", " ")
                        .replace("\n", " ")
                        .ifBlank { "Idle" }
                    "OK:STATUS:torch=$torch|vol=$vol|mode=$mode|playing=$playing"
                }
                RemoteProtocol.CMD_START -> {
                    RoutineExecutor.executeStartRoutine(appContext)
                    "OK:STARTED"
                }
                RemoteProtocol.CMD_STOP -> {
                    RoutineExecutor.executeStopRoutine(appContext)
                    "OK:STOPPED"
                }
                RemoteProtocol.CMD_TORCH_ON -> {
                    val ok = RoutineExecutor.setTorch(appContext, true)
                    if (ok) "OK:TORCH_ON" else "ERR:TORCH_FAILED"
                }
                RemoteProtocol.CMD_TORCH_OFF -> {
                    val ok = RoutineExecutor.setTorch(appContext, false)
                    if (ok) "OK:TORCH_OFF" else "ERR:TORCH_FAILED"
                }
                RemoteProtocol.CMD_VOL_UP -> {
                    RoutineExecutor.adjustVolume(appContext, raise = true)
                    "OK:VOL:${RoutineExecutor.getCurrentVolumePercent(appContext)}%"
                }
                RemoteProtocol.CMD_VOL_DOWN -> {
                    RoutineExecutor.adjustVolume(appContext, raise = false)
                    "OK:VOL:${RoutineExecutor.getCurrentVolumePercent(appContext)}%"
                }
                RemoteProtocol.CMD_SET_VOL -> {
                    val pct = req.params["percent"]?.toIntOrNull()
                        ?: return "ERR:INVALID_VOLUME"
                    RoutineExecutor.setVolumePercent(appContext, pct, showUi = true)
                    "OK:VOL:${RoutineExecutor.getCurrentVolumePercent(appContext)}%"
                }
                RemoteProtocol.CMD_PREV_TRACK -> {
                    val ok = RoutineExecutor.previousTrack(appContext)
                    if (ok) "OK:TRACK:${RoutineExecutor.nowPlayingTitle.ifBlank { "Previous" }}" else "ERR:NO_PLAYLIST"
                }
                RemoteProtocol.CMD_NEXT_TRACK -> {
                    val ok = RoutineExecutor.nextTrack(appContext)
                    if (ok) "OK:TRACK:${RoutineExecutor.nowPlayingTitle.ifBlank { "Next" }}" else "ERR:NO_PLAYLIST"
                }
                RemoteProtocol.CMD_SET_MODE -> {
                    val modeName = req.params["mode"]?.uppercase().orEmpty()
                    val mode = RoutineActionMode.entries.firstOrNull { it.name == modeName }
                        ?: return "ERR:INVALID_MODE"
                    prefs.routineActionMode = mode
                    "OK:MODE:${mode.name}"
                }
                RemoteProtocol.CMD_SET_SCHEDULE -> {
                    req.params["startEnabled"]?.toBooleanStrictOrNull()?.let { prefs.startEnabled = it }
                    req.params["startHour"]?.toIntOrNull()?.let { prefs.startHour = it }
                    req.params["startMinute"]?.toIntOrNull()?.let { prefs.startMinute = it }
                    req.params["stopEnabled"]?.toBooleanStrictOrNull()?.let { prefs.stopEnabled = it }
                    req.params["stopHour"]?.toIntOrNull()?.let { prefs.stopHour = it }
                    req.params["stopMinute"]?.toIntOrNull()?.let { prefs.stopMinute = it }
                    AlarmScheduler.scheduleAll(appContext)
                    "OK:SCHEDULED"
                }
                else -> "ERR:UNKNOWN_CMD"
            }
        }
    }
}
