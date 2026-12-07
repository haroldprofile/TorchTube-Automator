package com.torchtube.automator

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.widget.RemoteViews

enum class WidgetStyle(val displayName: String) {
    DARK("Dark Mode"),
    LIGHT("Light Mode"),
    GLASS("Glassmorphism");

    companion object {
        fun fromStorage(raw: String?): WidgetStyle {
            return entries.firstOrNull { it.name.equals(raw, ignoreCase = true) } ?: DARK
        }
    }
}

enum class WidgetLayoutKind(val layoutRes: Int) {
    SIZE_1X1(R.layout.widget_torchtube_1x1),
    SIZE_2X1(R.layout.widget_torchtube_2x1),
    SIZE_2X2(R.layout.widget_torchtube_toggle);

    companion object {
        fun resolve(minWidthDp: Int, minHeightDp: Int, fallback: WidgetLayoutKind): WidgetLayoutKind {
            if (minWidthDp <= 0 || minHeightDp <= 0) return fallback
            return when {
                minWidthDp < 100 && minHeightDp < 100 -> SIZE_1X1
                minHeightDp < 100 && minWidthDp >= 100 -> SIZE_2X1
                else -> SIZE_2X2
            }
        }
    }
}

data class WidgetVisualState(
    val isRunning: Boolean,
    val style: WidgetStyle,
    val label: String,
    val containerBgRes: Int,
    val buttonBgRes: Int,
    val iconTintColor: Int,
    val stateTextColor: Int,
    val subtitleTextColor: Int
)

object WidgetStateMapper {
    const val COLOR_ON_ICON = 0xFF1A1000.toInt()
    const val COLOR_ON_LABEL_DARK = 0xFFFF9F1C.toInt()
    const val COLOR_ON_LABEL_LIGHT = 0xFFD97706.toInt()
    const val COLOR_ON_LABEL_GLASS = 0xFFFFD166.toInt()

    const val COLOR_OFF_DARK = 0xFF94A3B8.toInt()
    const val COLOR_OFF_LIGHT = 0xFF475569.toInt()
    const val COLOR_OFF_GLASS = 0xFFF8FAFC.toInt()

    const val COLOR_SUBTITLE_DARK = 0xFF64748B.toInt()
    const val COLOR_SUBTITLE_LIGHT = 0xFF64748B.toInt()
    const val COLOR_SUBTITLE_GLASS = 0xFFE2E8F0.toInt()

    fun forState(isRunning: Boolean, style: WidgetStyle = WidgetStyle.DARK): WidgetVisualState {
        val containerBg = when (style) {
            WidgetStyle.DARK -> R.drawable.bg_widget_container
            WidgetStyle.LIGHT -> R.drawable.bg_widget_container_light
            WidgetStyle.GLASS -> R.drawable.bg_widget_container_glass
        }
        val subtitleColor = when (style) {
            WidgetStyle.DARK -> COLOR_SUBTITLE_DARK
            WidgetStyle.LIGHT -> COLOR_SUBTITLE_LIGHT
            WidgetStyle.GLASS -> COLOR_SUBTITLE_GLASS
        }

        return if (isRunning) {
            WidgetVisualState(
                isRunning = true,
                style = style,
                label = "ON",
                containerBgRes = containerBg,
                buttonBgRes = R.drawable.bg_power_3d_on,
                iconTintColor = COLOR_ON_ICON,
                stateTextColor = when (style) {
                    WidgetStyle.DARK -> COLOR_ON_LABEL_DARK
                    WidgetStyle.LIGHT -> COLOR_ON_LABEL_LIGHT
                    WidgetStyle.GLASS -> COLOR_ON_LABEL_GLASS
                },
                subtitleTextColor = subtitleColor
            )
        } else {
            WidgetVisualState(
                isRunning = false,
                style = style,
                label = "OFF",
                containerBgRes = containerBg,
                buttonBgRes = when (style) {
                    WidgetStyle.DARK -> R.drawable.bg_power_3d_off
                    WidgetStyle.LIGHT -> R.drawable.bg_power_3d_off_light
                    WidgetStyle.GLASS -> R.drawable.bg_power_3d_off_glass
                },
                iconTintColor = when (style) {
                    WidgetStyle.DARK -> COLOR_OFF_DARK
                    WidgetStyle.LIGHT -> COLOR_OFF_LIGHT
                    WidgetStyle.GLASS -> COLOR_OFF_GLASS
                },
                stateTextColor = when (style) {
                    WidgetStyle.DARK -> COLOR_OFF_DARK
                    WidgetStyle.LIGHT -> COLOR_OFF_LIGHT
                    WidgetStyle.GLASS -> COLOR_OFF_GLASS
                },
                subtitleTextColor = subtitleColor
            )
        }
    }

    fun forRunningState(isRunning: Boolean): WidgetVisualState = forState(isRunning, WidgetStyle.DARK)

    fun modeLabel(mode: RoutineActionMode): String = when (mode) {
        RoutineActionMode.BOTH -> "Torch + Media"
        RoutineActionMode.MEDIA_ONLY -> "Media Only"
        RoutineActionMode.FLASHLIGHT_ONLY -> "Flashlight Only"
    }
}

object WidgetPrefs {
    private const val PREFS_NAME = "torchtube_widget_prefs"
    private const val KEY_PREFIX = "widget_style_"

    fun getStyle(context: Context, appWidgetId: Int): WidgetStyle {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return WidgetStyle.fromStorage(prefs.getString("$KEY_PREFIX$appWidgetId", null))
    }

    fun setStyle(context: Context, appWidgetId: Int, style: WidgetStyle) {
        context.applicationContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString("$KEY_PREFIX$appWidgetId", style.name)
            .apply()
    }

    fun deleteStyle(context: Context, appWidgetId: Int) {
        context.applicationContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .remove("$KEY_PREFIX$appWidgetId")
            .apply()
    }
}

abstract class BaseTorchTubeWidgetProvider(
    private val defaultLayoutKind: WidgetLayoutKind
) : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (widgetId in appWidgetIds) {
            TorchTubeWidgetProvider.updateWidgetInstance(
                context = context,
                appWidgetManager = appWidgetManager,
                appWidgetId = widgetId,
                defaultKind = defaultLayoutKind
            )
        }
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle
    ) {
        super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
        TorchTubeWidgetProvider.updateWidgetInstance(
            context = context,
            appWidgetManager = appWidgetManager,
            appWidgetId = appWidgetId,
            defaultKind = defaultLayoutKind
        )
    }

    override fun onDeleted(context: Context, appWidgetIds: IntArray) {
        super.onDeleted(context, appWidgetIds)
        for (widgetId in appWidgetIds) {
            WidgetPrefs.deleteStyle(context, widgetId)
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == TorchTubeWidgetProvider.ACTION_TOGGLE_ROUTINE) {
            RoutineExecutor.toggleRoutine(context.applicationContext)
            TorchTubeWidgetProvider.updateAllWidgets(context.applicationContext)
        }
    }
}

class TorchTubeWidget1x1Provider : BaseTorchTubeWidgetProvider(WidgetLayoutKind.SIZE_1X1)

class TorchTubeWidget2x1Provider : BaseTorchTubeWidgetProvider(WidgetLayoutKind.SIZE_2X1)

class TorchTubeWidgetProvider : BaseTorchTubeWidgetProvider(WidgetLayoutKind.SIZE_2X2) {

    companion object {
        const val ACTION_TOGGLE_ROUTINE = "com.torchtube.automator.action.WIDGET_TOGGLE_ROUTINE"
        private const val REQUEST_CODE_TOGGLE = 4101

        private val ALL_PROVIDERS: List<Pair<Class<out AppWidgetProvider>, WidgetLayoutKind>> = listOf(
            TorchTubeWidgetProvider::class.java to WidgetLayoutKind.SIZE_2X2,
            TorchTubeWidget2x1Provider::class.java to WidgetLayoutKind.SIZE_2X1,
            TorchTubeWidget1x1Provider::class.java to WidgetLayoutKind.SIZE_1X1
        )

        fun updateAllWidgets(context: Context) {
            try {
                val appContext = context.applicationContext
                val manager = AppWidgetManager.getInstance(appContext)
                for ((providerClass, defaultKind) in ALL_PROVIDERS) {
                    val component = ComponentName(appContext, providerClass)
                    val ids = manager.getAppWidgetIds(component)
                    for (id in ids) {
                        updateWidgetInstance(appContext, manager, id, defaultKind)
                    }
                }
            } catch (_: Exception) {
                // Safe no-op in unit tests or environments without AppWidgetManager
            }
        }

        fun updateSingleWidget(context: Context, appWidgetId: Int) {
            try {
                val appContext = context.applicationContext
                val manager = AppWidgetManager.getInstance(appContext)
                val info = manager.getAppWidgetInfo(appWidgetId)
                val className = info?.provider?.className.orEmpty()
                val defaultKind = when {
                    className.endsWith("TorchTubeWidget1x1Provider") -> WidgetLayoutKind.SIZE_1X1
                    className.endsWith("TorchTubeWidget2x1Provider") -> WidgetLayoutKind.SIZE_2X1
                    else -> WidgetLayoutKind.SIZE_2X2
                }
                updateWidgetInstance(appContext, manager, appWidgetId, defaultKind)
            } catch (_: Exception) {
            }
        }

        internal fun updateWidgetInstance(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int,
            defaultKind: WidgetLayoutKind
        ) {
            val options = appWidgetManager.getAppWidgetOptions(appWidgetId)
            val minW = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 0)
            val minH = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 0)
            val layoutKind = WidgetLayoutKind.resolve(minW, minH, defaultKind)
            val style = WidgetPrefs.getStyle(context, appWidgetId)
            val views = buildRemoteViews(context, layoutKind, style)
            appWidgetManager.updateAppWidget(appWidgetId, views)
        }

        private fun buildRemoteViews(
            context: Context,
            layoutKind: WidgetLayoutKind,
            style: WidgetStyle
        ): RemoteViews {
            val state = WidgetStateMapper.forState(RoutineExecutor.isRoutineRunning, style)
            val toggleIntent = Intent(context, TorchTubeWidgetProvider::class.java).apply {
                action = ACTION_TOGGLE_ROUTINE
            }
            val pendingIntent = PendingIntent.getBroadcast(
                context,
                REQUEST_CODE_TOGGLE,
                toggleIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )

            return RemoteViews(context.packageName, layoutKind.layoutRes).apply {
                setOnClickPendingIntent(R.id.widgetRoot, pendingIntent)
                setInt(R.id.widgetRoot, "setBackgroundResource", state.containerBgRes)
                setInt(R.id.widgetPowerCircle, "setBackgroundResource", state.buttonBgRes)
                setInt(R.id.widgetPowerIcon, "setColorFilter", state.iconTintColor)

                when (layoutKind) {
                    WidgetLayoutKind.SIZE_1X1 -> {
                        // Pure 3D power icon
                    }
                    WidgetLayoutKind.SIZE_2X1 -> {
                        setTextViewText(R.id.widgetStateText, state.label)
                        setTextColor(R.id.widgetStateText, state.stateTextColor)
                        setTextColor(R.id.widgetAppLabel, state.subtitleTextColor)
                    }
                    WidgetLayoutKind.SIZE_2X2 -> {
                        setTextViewText(R.id.widgetStateText, state.label)
                        setTextColor(R.id.widgetStateText, state.stateTextColor)
                        val modeText = WidgetStateMapper.modeLabel(Prefs(context).routineActionMode)
                        setTextViewText(R.id.widgetModeText, modeText)
                        setTextColor(R.id.widgetModeText, state.subtitleTextColor)
                    }
                }
            }
        }
    }
}
