package com.torchtube.automator

import android.appwidget.AppWidgetManager
import android.content.Intent
import android.content.res.ColorStateList
import android.graphics.Color
import android.os.Bundle
import androidx.appcompat.app.AppCompatActivity
import com.google.android.material.card.MaterialCardView
import com.google.android.material.color.MaterialColors
import com.torchtube.automator.databinding.ActivityWidgetConfigureBinding

class WidgetConfigureActivity : AppCompatActivity() {

    private lateinit var binding: ActivityWidgetConfigureBinding
    private var appWidgetId: Int = AppWidgetManager.INVALID_APPWIDGET_ID
    private var selectedStyle: WidgetStyle = WidgetStyle.DARK

    override fun onCreate(savedInstanceState: Bundle?) {
        val prefs = Prefs(this)
        when (prefs.themeMode) {
            AppThemeMode.DARK -> setTheme(R.style.Theme_TorchTube)
            AppThemeMode.LIGHT -> setTheme(R.style.Theme_TorchTube_Light)
            AppThemeMode.PINK -> setTheme(R.style.Theme_TorchTube_Pink)
        }
        super.onCreate(savedInstanceState)

        // Default to CANCELED if the user leaves before tapping Apply
        setResult(RESULT_CANCELED)

        appWidgetId = intent?.extras?.getInt(
            AppWidgetManager.EXTRA_APPWIDGET_ID,
            AppWidgetManager.INVALID_APPWIDGET_ID
        ) ?: AppWidgetManager.INVALID_APPWIDGET_ID

        if (appWidgetId == AppWidgetManager.INVALID_APPWIDGET_ID) {
            finish()
            return
        }

        binding = ActivityWidgetConfigureBinding.inflate(layoutInflater)
        setContentView(binding.root)

        selectedStyle = WidgetPrefs.getStyle(this, appWidgetId)
        binding.previewModeText.text = WidgetStateMapper.modeLabel(prefs.routineActionMode)

        binding.cardStyleDark.setOnClickListener { selectStyle(WidgetStyle.DARK) }
        binding.cardStyleLight.setOnClickListener { selectStyle(WidgetStyle.LIGHT) }
        binding.cardStyleGlass.setOnClickListener { selectStyle(WidgetStyle.GLASS) }

        binding.btnSaveWidget.setOnClickListener {
            WidgetPrefs.setStyle(this, appWidgetId, selectedStyle)
            TorchTubeWidgetProvider.updateSingleWidget(this, appWidgetId)

            val resultValue = Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId)
            setResult(RESULT_OK, resultValue)
            finish()
        }

        selectStyle(selectedStyle)
    }

    private fun selectStyle(style: WidgetStyle) {
        selectedStyle = style
        val state = WidgetStateMapper.forState(RoutineExecutor.isRoutineRunning, style)

        binding.previewWidgetBox.setBackgroundResource(state.containerBgRes)
        binding.previewPowerCircle.setBackgroundResource(state.buttonBgRes)
        binding.previewPowerIcon.imageTintList = ColorStateList.valueOf(state.iconTintColor)
        binding.previewStateText.text = state.label
        binding.previewStateText.setTextColor(state.stateTextColor)
        binding.previewModeText.setTextColor(state.subtitleTextColor)

        val primaryColor = MaterialColors.getColor(
            this,
            com.google.android.material.R.attr.colorPrimary,
            Color.parseColor("#FF9F1C")
        )
        val outlineColor = MaterialColors.getColor(
            this,
            com.google.android.material.R.attr.colorOutline,
            Color.parseColor("#2A3652")
        )

        fun styleCard(card: MaterialCardView, active: Boolean) {
            card.strokeColor = if (active) primaryColor else outlineColor
            card.strokeWidth = ((if (active) 2.5f else 1f) * resources.displayMetrics.density).toInt()
        }

        styleCard(binding.cardStyleDark, style == WidgetStyle.DARK)
        styleCard(binding.cardStyleLight, style == WidgetStyle.LIGHT)
        styleCard(binding.cardStyleGlass, style == WidgetStyle.GLASS)
    }
}
