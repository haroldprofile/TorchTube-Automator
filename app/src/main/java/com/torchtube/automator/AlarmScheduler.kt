package com.torchtube.automator

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import java.util.Calendar
import java.util.TimeZone

object AlarmScheduler {
    private const val REQUEST_START = 1001
    private const val REQUEST_STOP = 1002

    fun scheduleAll(context: Context, nowMillis: Long = System.currentTimeMillis()) {
        val prefs = Prefs(context)
        if (prefs.startEnabled) {
            scheduleStart(context, nowMillis)
        } else {
            cancelStart(context)
        }

        if (prefs.stopEnabled) {
            scheduleStop(context, nowMillis)
        } else {
            cancelStop(context)
        }
    }

    fun scheduleStart(context: Context, nowMillis: Long = System.currentTimeMillis()): Long? {
        val prefs = Prefs(context)
        if (!prefs.startEnabled) {
            cancelStart(context)
            return null
        }
        val triggerAt = computeNextTriggerMillis(
            nowMillis = nowMillis,
            targetHour = prefs.startHour,
            targetMinute = prefs.startMinute,
            repeatDays = prefs.repeatDays,
            shiftDaysByOne = false
        )
        scheduleExact(context, REQUEST_START, StartRoutineReceiver::class.java, triggerAt)
        return triggerAt
    }

    fun scheduleStop(context: Context, nowMillis: Long = System.currentTimeMillis()): Long? {
        val prefs = Prefs(context)
        if (!prefs.stopEnabled) {
            cancelStop(context)
            return null
        }
        val shift = shouldShiftStopDay(
            startEnabled = prefs.startEnabled,
            stopEnabled = true,
            startHour = prefs.startHour,
            startMinute = prefs.startMinute,
            stopHour = prefs.stopHour,
            stopMinute = prefs.stopMinute,
            repeatDays = prefs.repeatDays
        )
        val triggerAt = computeNextTriggerMillis(
            nowMillis = nowMillis,
            targetHour = prefs.stopHour,
            targetMinute = prefs.stopMinute,
            repeatDays = prefs.repeatDays,
            shiftDaysByOne = shift
        )
        scheduleExact(context, REQUEST_STOP, StopRoutineReceiver::class.java, triggerAt)
        return triggerAt
    }

    fun cancelStart(context: Context) {
        cancelAlarm(context, REQUEST_START, StartRoutineReceiver::class.java)
    }

    fun cancelStop(context: Context) {
        cancelAlarm(context, REQUEST_STOP, StopRoutineReceiver::class.java)
    }

    fun shouldShiftStopDay(
        startEnabled: Boolean,
        stopEnabled: Boolean,
        startHour: Int,
        startMinute: Int,
        stopHour: Int,
        stopMinute: Int,
        repeatDays: Set<Int>
    ): Boolean {
        if (!startEnabled || !stopEnabled || repeatDays.isEmpty()) return false
        val startTotal = startHour * 60 + startMinute
        val stopTotal = stopHour * 60 + stopMinute
        return stopTotal <= startTotal
    }

    fun computeNextTriggerMillis(
        nowMillis: Long,
        targetHour: Int,
        targetMinute: Int,
        repeatDays: Set<Int>,
        shiftDaysByOne: Boolean = false,
        timeZone: TimeZone = TimeZone.getDefault()
    ): Long {
        val candidate = Calendar.getInstance(timeZone).apply {
            timeInMillis = nowMillis
            set(Calendar.HOUR_OF_DAY, targetHour.coerceIn(0, 23))
            set(Calendar.MINUTE, targetMinute.coerceIn(0, 59))
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }

        if (repeatDays.isEmpty()) {
            if (candidate.timeInMillis <= nowMillis) {
                candidate.add(Calendar.DAY_OF_YEAR, 1)
            }
            return candidate.timeInMillis
        }

        val effectiveDays = if (shiftDaysByOne) {
            repeatDays.map { day -> if (day == Calendar.SATURDAY) Calendar.SUNDAY else day + 1 }.toSet()
        } else {
            repeatDays
        }

        for (offset in 0..7) {
            val check = (candidate.clone() as Calendar).apply {
                add(Calendar.DAY_OF_YEAR, offset)
            }
            val dow = check.get(Calendar.DAY_OF_WEEK)
            if (dow in effectiveDays && check.timeInMillis > nowMillis) {
                return check.timeInMillis
            }
        }
        return candidate.timeInMillis + 24L * 60L * 60L * 1000L
    }

    private fun scheduleExact(
        context: Context,
        requestCode: Int,
        receiverClass: Class<*>,
        triggerAtMillis: Long
    ) {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val pendingIntent = buildPendingIntent(context, requestCode, receiverClass)
        val canExact = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            alarmManager.canScheduleExactAlarms()
        } else {
            true
        }
        if (canExact) {
            alarmManager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pendingIntent)
        } else {
            alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pendingIntent)
        }
    }

    private fun cancelAlarm(context: Context, requestCode: Int, receiverClass: Class<*>) {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        alarmManager.cancel(buildPendingIntent(context, requestCode, receiverClass))
    }

    private fun buildPendingIntent(
        context: Context,
        requestCode: Int,
        receiverClass: Class<*>
    ): PendingIntent {
        val intent = Intent(context.applicationContext, receiverClass)
        return PendingIntent.getBroadcast(
            context.applicationContext,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }
}
