package com.torchtube.automator

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

data class WidgetVisualState(
    val isRunning: Boolean,
    val label: String,
    val buttonBgRes: Int,
    val iconTintColor: Int,
    val stateTextColor: Int
)

object WidgetStateMapper {
    const val COLOR_ON_ICON = 0xFF1A1000.toInt()
    const val COLOR_ON_LABEL = 0xFFFF9F1C.toInt()
    const val COLOR_OFF_MUTED = 0xFF94A3B8.toInt()

    fun forRunningState(isRunning: Boolean): WidgetVisualState {
        return if (isRunning) {
            WidgetVisualState(
                isRunning = true,
                label = "ON",
                buttonBgRes = R.drawable.bg_power_3d_on,
                iconTintColor = COLOR_ON_ICON,
                stateTextColor = COLOR_ON_LABEL
            )
        } else {
            WidgetVisualState(
                isRunning = false,
                label = "OFF",
                buttonBgRes = R.drawable.bg_power_3d_off,
                iconTintColor = COLOR_OFF_MUTED,
                stateTextColor = COLOR_OFF_MUTED
            )
        }
    }
}

class TorchTubeWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (widgetId in appWidgetIds) {
            appWidgetManager.updateAppWidget(widgetId, buildRemoteViews(context))
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_TOGGLE_ROUTINE) {
            RoutineExecutor.toggleRoutine(context.applicationContext)
            updateAllWidgets(context.applicationContext)
        }
    }

    companion object {
        const val ACTION_TOGGLE_ROUTINE = "com.torchtube.automator.action.WIDGET_TOGGLE_ROUTINE"

        fun updateAllWidgets(context: Context) {
            try {
                val appContext = context.applicationContext
                val manager = AppWidgetManager.getInstance(appContext)
                val component = ComponentName(appContext, TorchTubeWidgetProvider::class.java)
                val ids = manager.getAppWidgetIds(component)
                if (ids.isEmpty()) return
                val views = buildRemoteViews(appContext)
                for (id in ids) {
                    manager.updateAppWidget(id, views)
                }
            } catch (_: Exception) {
                // Safe no-op in unit tests or environments without AppWidgetManager
            }
        }

        private fun buildRemoteViews(context: Context): RemoteViews {
            val state = WidgetStateMapper.forRunningState(RoutineExecutor.isRoutineRunning)
            val toggleIntent = Intent(context, TorchTubeWidgetProvider::class.java).apply {
                action = ACTION_TOGGLE_ROUTINE
            }
            val pendingIntent = PendingIntent.getBroadcast(
                context,
                REQUEST_CODE_TOGGLE,
                toggleIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )

            return RemoteViews(context.packageName, R.layout.widget_torchtube_toggle).apply {
                setOnClickPendingIntent(R.id.widgetRoot, pendingIntent)
                setInt(R.id.widgetPowerCircle, "setBackgroundResource", state.buttonBgRes)
                setInt(R.id.widgetPowerIcon, "setColorFilter", state.iconTintColor)
                setTextViewText(R.id.widgetStateText, state.label)
                setTextColor(R.id.widgetStateText, state.stateTextColor)
            }
        }

        private const val REQUEST_CODE_TOGGLE = 4101
    }
}
