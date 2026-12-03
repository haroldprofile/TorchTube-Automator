package com.torchtube.automator

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

class ListenerService : Service() {
    private lateinit var prefs: Prefs
    private var clapDetector: ClapDetector? = null
    private var voiceListener: VoiceListener? = null
    private var remoteServer: RemoteServer? = null

    override fun onCreate() {
        super.onCreate()
        prefs = Prefs(this)
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_QUIT -> {
                prefs.listenerEnabled = false
                prefs.remoteHostEnabled = false
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_RUN_START -> {
                RoutineExecutor.executeStartRoutine(this)
                return START_STICKY
            }
            ACTION_RUN_STOP -> {
                RoutineExecutor.executeStopRoutine(this)
                return START_STICKY
            }
        }

        if (!prefs.listenerEnabled && !prefs.remoteHostEnabled) {
            stopSelf()
            return START_NOT_STICKY
        }

        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val fgType = if (prefs.listenerEnabled) {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            } else {
                0
            }
            if (fgType != 0) {
                startForeground(NOTIFICATION_ID, notification, fgType)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }

        activateConfiguredComponents()
        return START_STICKY
    }

    override fun onDestroy() {
        stopActiveListeners()
        stopRemoteServer()
        prefs.listenerEnabled = false
        prefs.remoteHostEnabled = false
        RoutineExecutor.stopLocalMediaPlayer()
        RoutineExecutor.setTorch(this, false)
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun activateConfiguredComponents() {
        stopActiveListeners()
        if (prefs.listenerEnabled) {
            when (prefs.listenerMode) {
                ListenerMode.CLAP -> {
                    clapDetector = ClapDetector(
                        sensitivityProvider = { prefs.clapSensitivity },
                        onTripleClap = { RoutineExecutor.toggleRoutine(this) }
                    ).also { it.start() }
                }
                ListenerMode.VOICE -> {
                    voiceListener = VoiceListener(
                        context = this,
                        phraseProvider = { prefs.voicePhrase },
                        onAction = { action ->
                            when (action) {
                                VoiceAction.START -> RoutineExecutor.executeStartRoutine(this)
                                VoiceAction.STOP -> RoutineExecutor.executeStopRoutine(this)
                                VoiceAction.VOLUME_UP -> RoutineExecutor.adjustVolume(this, raise = true)
                                VoiceAction.VOLUME_DOWN -> RoutineExecutor.adjustVolume(this, raise = false)
                                VoiceAction.TORCH_BRIGHTER -> RoutineExecutor.adjustTorchBrightness(this, brighter = true)
                                VoiceAction.TORCH_DIMMER -> RoutineExecutor.adjustTorchBrightness(this, brighter = false)
                            }
                        }
                    ).also { it.start() }
                }
            }
        }

        if (prefs.remoteHostEnabled) {
            if (remoteServer == null) {
                remoteServer = RemoteServer(this).also { it.start() }
            }
        } else {
            stopRemoteServer()
        }
    }

    private fun stopActiveListeners() {
        clapDetector?.stop()
        clapDetector = null
        voiceListener?.stop()
        voiceListener = null
    }

    private fun stopRemoteServer() {
        remoteServer?.stop()
        remoteServer = null
    }

    private fun createNotificationChannel() {
        val manager = getSystemService(NotificationManager::class.java) ?: return
        val channel = NotificationChannel(
            CHANNEL_ID,
            getString(R.string.notif_channel_name),
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = getString(R.string.notif_channel_desc)
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun buildNotification(): Notification {
        val openAppIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val parts = mutableListOf<String>()
        if (prefs.listenerEnabled) {
            parts.add(
                when (prefs.listenerMode) {
                    ListenerMode.CLAP -> "Listening for 3 claps"
                    ListenerMode.VOICE -> "Voice \"${prefs.voicePhrase}\""
                }
            )
        }
        if (prefs.remoteHostEnabled) {
            parts.add("Remote Host (${RemoteServer.getLocalWifiIp()})")
        }
        val statusText = if (parts.isEmpty()) "Active" else parts.joinToString(" • ")

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(getString(R.string.app_name))
            .setContentText(statusText)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openAppIntent)
            .addAction(
                0,
                getString(R.string.notif_action_start),
                serviceActionIntent(ACTION_RUN_START, 1)
            )
            .addAction(
                0,
                getString(R.string.notif_action_stop),
                serviceActionIntent(ACTION_RUN_STOP, 2)
            )
            .addAction(
                0,
                getString(R.string.notif_action_quit),
                serviceActionIntent(ACTION_QUIT, 3)
            )
            .build()
    }

    private fun serviceActionIntent(action: String, requestCode: Int): PendingIntent {
        val intent = Intent(this, ListenerService::class.java).setAction(action)
        return PendingIntent.getService(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    companion object {
        private const val CHANNEL_ID = "torchtube_listener"
        private const val NOTIFICATION_ID = 2001

        const val ACTION_RELOAD = "com.torchtube.automator.ACTION_RELOAD_LISTENER"
        const val ACTION_QUIT = "com.torchtube.automator.ACTION_QUIT_LISTENER"
        const val ACTION_RUN_START = "com.torchtube.automator.ACTION_RUN_START"
        const val ACTION_RUN_STOP = "com.torchtube.automator.ACTION_RUN_STOP"

        fun startOrReload(context: Context) {
            val prefs = Prefs(context)
            if (!prefs.listenerEnabled && !prefs.remoteHostEnabled) {
                stop(context)
                return
            }
            val intent = Intent(context, ListenerService::class.java).setAction(ACTION_RELOAD)
            ContextCompat.startForegroundService(context, intent)
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, ListenerService::class.java))
        }
    }
}
