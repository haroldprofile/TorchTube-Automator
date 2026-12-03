package com.torchtube.automator

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class StartRoutineReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        RoutineExecutor.executeStartRoutine(context)
        val prefs = Prefs(context)
        if (prefs.repeatDays.isEmpty()) {
            prefs.startEnabled = false
        } else {
            AlarmScheduler.scheduleStart(context)
        }
    }
}

class StopRoutineReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        RoutineExecutor.executeStopRoutine(context)
        val prefs = Prefs(context)
        if (prefs.repeatDays.isEmpty()) {
            prefs.stopEnabled = false
        } else {
            AlarmScheduler.scheduleStop(context)
        }
    }
}

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        when (intent?.action) {
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_LOCKED_BOOT_COMPLETED,
            "android.intent.action.QUICKBOOT_POWERON",
            "com.htc.intent.action.QUICKBOOT_POWERON" -> {
                AlarmScheduler.scheduleAll(context)
            }
        }
    }
}
