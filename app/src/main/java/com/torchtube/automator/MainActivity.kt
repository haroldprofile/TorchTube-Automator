package com.torchtube.automator

import android.Manifest
import android.app.AlarmManager
import android.app.TimePickerDialog
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.OpenableColumns
import android.provider.Settings
import android.text.Editable
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.widget.AdapterView
import android.widget.ArrayAdapter
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatActivity
import androidx.core.content.ContextCompat
import com.google.android.material.button.MaterialButton
import com.google.android.material.chip.Chip
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.google.zxing.BarcodeFormat
import com.journeyapps.barcodescanner.BarcodeEncoder
import com.journeyapps.barcodescanner.ScanContract
import com.journeyapps.barcodescanner.ScanOptions
import com.torchtube.automator.databinding.ActivityMainBinding
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

class MainActivity : AppCompatActivity() {

    private lateinit var binding: ActivityMainBinding
    private lateinit var prefs: Prefs

    private var suppressListenerEvents = false
    private var suppressScheduleEvents = false
    private var suppressMusicSpinner = false
    private var suppressBtSpinner = false
    private var suppressTorchSwitch = false
    private var suppressVolumeSlider = false
    private var suppressRemoteHostSwitch = false

    private var pendingAfterPermissions: (() -> Unit)? = null
    private var musicAppOptions: List<Pair<String, String>> = emptyList()
    private var btDevices: List<Pair<String, String>> = emptyList()

    private var remoteSchedHour = 7
    private var remoteSchedMinute = 0

    @Volatile
    private var cancelCaching = false

    private val permissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) { results ->
        val allGranted = results.values.all { it }
        if (allGranted) {
            pendingAfterPermissions?.invoke()
        } else {
            Toast.makeText(
                this,
                "Required permission was denied.",
                Toast.LENGTH_LONG
            ).show()
            syncListenerSwitch()
            syncManualControlsState()
            syncRemoteHostState()
            suppressScheduleEvents = true
            binding.switchStartEnabled.isChecked = prefs.startEnabled
            suppressScheduleEvents = false
        }
        pendingAfterPermissions = null
    }

    private val playlistPickerLauncher = registerForActivityResult(
        ActivityResultContracts.OpenMultipleDocuments()
    ) { uris ->
        if (uris.isNullOrEmpty()) return@registerForActivityResult
        val existing = prefs.localPlaylist.toMutableList()
        val existingUris = existing.map { it.uri }.toHashSet()
        for (uri in uris) {
            try {
                contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION
                )
            } catch (_: SecurityException) {
            }
            val uriStr = uri.toString()
            if (uriStr !in existingUris) {
                existing.add(AudioTrack(uri = uriStr, name = resolveDisplayName(uri)))
                existingUris.add(uriStr)
            }
        }
        prefs.localPlaylist = existing
        RoutineExecutor.invalidatePlaylist()
        renderPlaylist()
        syncHeroAndNowPlaying()
    }

    private val qrScanLauncher = registerForActivityResult(ScanContract()) { result ->
        val raw = result.contents ?: return@registerForActivityResult
        val parsed = RemoteProtocol.parsePairingQr(raw)
        if (parsed == null) {
            binding.tvRemoteStatus.text = "Invalid TorchTube QR code."
            return@registerForActivityResult
        }
        prefs.remoteUseBluetooth = false
        prefs.remoteTargetIp = parsed.ip
        prefs.remoteTargetPin = parsed.pin
        binding.toggleRemoteTransport.check(R.id.btnRemoteWifi)
        updateRemoteTransportVisibility(false)
        binding.etTargetIp.setText(parsed.ip)
        binding.etTargetPin.setText(parsed.pin)
        binding.tvRemoteStatus.text = "Paired via QR (${parsed.ip}). Testing connection..."
        sendRemoteCommand(RemoteProtocol.CMD_PING)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        binding = ActivityMainBinding.inflate(layoutInflater)
        setContentView(binding.root)
        prefs = Prefs(this)

        bindBottomNavigation()
        bindInitialState()
        bindOnboardingActions()
        bindYoutubeSection()
        bindPlaylistSection()
        bindScheduleSection()
        bindListenerSection()
        bindManualAndHardwareControls()
        bindRemoteTab()
        bindUpdaterSection()
    }

    override fun onResume() {
        super.onResume()
        refreshOnboardingCard()
        syncListenerSwitch()
        syncRemoteHostState()
        refreshScheduleSummary()
        syncManualControlsState()
        syncHeroAndNowPlaying()
    }

    private fun bindBottomNavigation() {
        binding.bottomNav.setOnItemSelectedListener { item ->
            binding.tabControl.visibility =
                if (item.itemId == R.id.nav_control) View.VISIBLE else View.GONE
            binding.tabMediaSchedule.visibility =
                if (item.itemId == R.id.nav_media) View.VISIBLE else View.GONE
            binding.tabRemote.visibility =
                if (item.itemId == R.id.nav_remote) View.VISIBLE else View.GONE
            true
        }
        binding.bottomNav.selectedItemId = R.id.nav_control
    }

    private fun bindInitialState() {
        val versionName = currentAppVersion()
        binding.tvAppVersion.text = "v$versionName"
        binding.tvAboutVersion.text = "Version $versionName"

        binding.etYoutubeUrl.setText(prefs.youtubeUrl)
        updateUrlError(prefs.youtubeUrl)
        binding.switchYoutubeAudioOnly.isChecked = prefs.youtubeAudioOnlyMode

        binding.switchLoopPlaylist.isChecked = prefs.loopPlaylist
        binding.switchShufflePlaylist.isChecked = prefs.shufflePlaylist
        binding.switchAlwaysLocalMusic.isChecked = prefs.alwaysUseLocalMusic
        renderPlaylist()

        binding.tvStartTime.text = formatTime(prefs.startHour, prefs.startMinute)
        binding.tvStopTime.text = formatTime(prefs.stopHour, prefs.stopMinute)
        binding.switchStartEnabled.isChecked = prefs.startEnabled
        binding.switchStopEnabled.isChecked = prefs.stopEnabled

        dayChipMap().forEach { (chip, dayConst) ->
            chip.isChecked = dayConst in prefs.repeatDays
        }

        val modeButtonId = if (prefs.listenerMode == ListenerMode.CLAP) {
            R.id.btnModeClap
        } else {
            R.id.btnModeVoice
        }
        binding.toggleListenerMode.check(modeButtonId)
        updateListenerModeVisibility(prefs.listenerMode)

        binding.sliderSensitivity.value = prefs.clapSensitivity.toFloat()
        binding.tvSensitivityValue.text = "${prefs.clapSensitivity} / 100"

        binding.etVoicePhrase.setText(prefs.voicePhrase)
        updateVoiceHint(prefs.voicePhrase)

        val routineModeBtnId = when (prefs.routineActionMode) {
            RoutineActionMode.BOTH -> R.id.btnModeBoth
            RoutineActionMode.MEDIA_ONLY -> R.id.btnModeMediaOnly
            RoutineActionMode.FLASHLIGHT_ONLY -> R.id.btnModeFlashlightOnly
        }
        binding.toggleRoutineMode.check(routineModeBtnId)
        binding.switchApplyVolumeOnStart.isChecked = prefs.applyVolumeOnStart

        val maxTorchLevel = RoutineExecutor.getMaxTorchStrengthLevel(this)
        if (maxTorchLevel > 1) {
            binding.sliderTorchBrightness.isEnabled = true
            binding.sliderTorchBrightness.valueFrom = 1f
            binding.sliderTorchBrightness.valueTo = maxTorchLevel.toFloat()
            binding.sliderTorchBrightness.value = maxTorchLevel.toFloat()
            binding.tvTorchBrightness.text = "${getString(R.string.torch_brightness_label)} (1–$maxTorchLevel)"
        } else {
            binding.sliderTorchBrightness.isEnabled = false
            binding.tvTorchBrightness.text = getString(R.string.torch_brightness_unsupported)
        }

        binding.etHostPin.setText(prefs.remotePin)
        binding.etTargetIp.setText(prefs.remoteTargetIp)
        binding.etTargetPin.setText(prefs.remoteTargetPin)
        binding.toggleRemoteTransport.check(
            if (prefs.remoteUseBluetooth) R.id.btnRemoteBluetooth else R.id.btnRemoteWifi
        )
        updateRemoteTransportVisibility(prefs.remoteUseBluetooth)
        binding.tvRemoteStartTime.text = formatTime(remoteSchedHour, remoteSchedMinute)

        syncListenerSwitch()
        syncRemoteHostState()
        refreshScheduleSummary()
        syncManualControlsState()
        syncHeroAndNowPlaying()
    }

    private fun bindOnboardingActions() {
        binding.btnGrantOverlay.setOnClickListener {
            startActivity(
                Intent(
                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    Uri.parse("package:$packageName")
                )
            )
        }

        binding.btnDisableBatteryOpt.setOnClickListener {
            startActivity(
                Intent(
                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:$packageName")
                )
            )
        }

        binding.btnGrantExactAlarm.setOnClickListener {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                startActivity(
                    Intent(
                        Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                        Uri.parse("package:$packageName")
                    )
                )
            }
        }
    }

    private fun refreshOnboardingCard() {
        val needsOverlay = !Settings.canDrawOverlays(this)
        val pm = getSystemService(PowerManager::class.java)
        val needsBatteryOpt = pm != null && !pm.isIgnoringBatteryOptimizations(packageName)
        val alarmManager = getSystemService(AlarmManager::class.java)
        val needsExactAlarm = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            alarmManager != null && !alarmManager.canScheduleExactAlarms()

        binding.rowOverlayPermission.visibility = if (needsOverlay) View.VISIBLE else View.GONE
        binding.rowBatteryOptimization.visibility = if (needsBatteryOpt) View.VISIBLE else View.GONE
        binding.rowExactAlarm.visibility = if (needsExactAlarm) View.VISIBLE else View.GONE

        binding.cardOnboarding.visibility =
            if (needsOverlay || needsBatteryOpt || needsExactAlarm) View.VISIBLE else View.GONE
    }

    private fun bindYoutubeSection() {
        binding.etYoutubeUrl.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(s: Editable?) {
                val url = s?.toString().orEmpty()
                prefs.youtubeUrl = url
                updateUrlError(url)
            }
        })

        binding.switchYoutubeAudioOnly.setOnCheckedChangeListener { _, isChecked ->
            prefs.youtubeAudioOnlyMode = isChecked
        }

        binding.btnCancelCache.setOnClickListener {
            cancelCaching = true
            binding.tvCacheProgress.text = "Cancelling download..."
        }

        binding.btnCacheYoutubeOffline.setOnClickListener {
            val url = binding.etYoutubeUrl.text?.toString().orEmpty().trim()
            if (!UrlValidator.isValidYouTubeUrl(url)) {
                Toast.makeText(
                    this,
                    "Offline caching supports YouTube video and playlist links.",
                    Toast.LENGTH_SHORT
                ).show()
                return@setOnClickListener
            }
            prefs.youtubeUrl = url
            startCachingYouTubeOffline(url)
        }

        binding.btnTestLink.setOnClickListener {
            val url = binding.etYoutubeUrl.text?.toString().orEmpty().trim()
            if (!UrlValidator.isValidMediaUrl(url)) {
                binding.tilYoutubeUrl.error = getString(R.string.youtube_url_error)
                return@setOnClickListener
            }
            prefs.youtubeUrl = url
            RoutineExecutor.launchMediaUrl(this, url)
        }
    }

    private fun startCachingYouTubeOffline(url: String) {
        cancelCaching = false
        binding.btnCacheYoutubeOffline.isEnabled = false
        binding.rowCacheProgress.visibility = View.VISIBLE
        binding.tvCacheProgress.text = "Resolving YouTube audio..."

        Thread({
            var addedCount = 0
            try {
                val urls = if (YouTubeAudioExtractor.isYouTubePlaylistUrl(url)) {
                    YouTubeAudioExtractor.resolvePlaylistVideoUrls(url)
                } else {
                    listOf(url)
                }
                if (urls.isEmpty()) {
                    throw IllegalStateException("No tracks found in link")
                }

                for ((idx, videoUrl) in urls.withIndex()) {
                    if (cancelCaching) break
                    runOnUiThread {
                        binding.tvCacheProgress.text = "Caching ${idx + 1} / ${urls.size}..."
                    }
                    val resolved = YouTubeAudioExtractor.resolveAudioTrack(videoUrl)
                    if (cancelCaching) break
                    runOnUiThread {
                        binding.tvCacheProgress.text = "Downloading ${idx + 1}/${urls.size}: ${resolved.title}"
                    }
                    val track = YouTubeAudioExtractor.cacheTrackToOffline(
                        context = this,
                        resolved = resolved,
                        isCancelled = { cancelCaching }
                    )
                    val currentList = prefs.localPlaylist.toMutableList()
                    if (currentList.none { it.uri == track.uri }) {
                        currentList.add(track)
                        prefs.localPlaylist = currentList
                        RoutineExecutor.invalidatePlaylist()
                        addedCount++
                        runOnUiThread {
                            renderPlaylist()
                            syncHeroAndNowPlaying()
                        }
                    }
                }
                runOnUiThread {
                    val status = if (cancelCaching) {
                        "Cancelled ($addedCount cached)."
                    } else {
                        "Cached $addedCount track(s) to Local Playlist."
                    }
                    binding.tvCacheProgress.text = status
                }
            } catch (e: Exception) {
                runOnUiThread {
                    binding.tvCacheProgress.text = if (cancelCaching) {
                        "Cancelled ($addedCount cached)."
                    } else {
                        "Cache failed: ${e.message ?: "error"}"
                    }
                }
            } finally {
                runOnUiThread {
                    binding.btnCacheYoutubeOffline.isEnabled = true
                }
            }
        }, "TorchTube-CacheOffline").start()
    }

    private fun updateUrlError(url: String) {
        binding.tilYoutubeUrl.error = if (url.isBlank() || UrlValidator.isValidMediaUrl(url)) {
            null
        } else {
            getString(R.string.youtube_url_error)
        }
    }

    private fun bindPlaylistSection() {
        binding.btnAddPlaylistTracks.setOnClickListener {
            playlistPickerLauncher.launch(arrayOf("audio/*"))
        }

        binding.btnClearPlaylist.setOnClickListener {
            prefs.localPlaylist.forEach { track ->
                YouTubeAudioExtractor.deleteIfPrivateCacheFile(this, track.uri)
            }
            prefs.localPlaylist = emptyList()
            RoutineExecutor.invalidatePlaylist()
            RoutineExecutor.stopLocalMediaPlayer()
            renderPlaylist()
            syncHeroAndNowPlaying()
        }

        binding.switchLoopPlaylist.setOnCheckedChangeListener { _, isChecked ->
            prefs.loopPlaylist = isChecked
            RoutineExecutor.invalidatePlaylist()
        }

        binding.switchShufflePlaylist.setOnCheckedChangeListener { _, isChecked ->
            prefs.shufflePlaylist = isChecked
            RoutineExecutor.invalidatePlaylist()
        }

        binding.switchAlwaysLocalMusic.setOnCheckedChangeListener { _, isChecked ->
            prefs.alwaysUseLocalMusic = isChecked
        }

        val options = mutableListOf(getString(R.string.music_app_builtin) to "")
        val audioIntent = Intent(Intent.ACTION_VIEW).setDataAndType(Uri.parse("content://"), "audio/*")
        @Suppress("DEPRECATION")
        val resolved = packageManager.queryIntentActivities(audioIntent, PackageManager.MATCH_DEFAULT_ONLY)
        val seenPackages = HashSet<String>()
        for (info in resolved) {
            val pkg = info.activityInfo?.packageName ?: continue
            if (pkg == packageName || !seenPackages.add(pkg)) continue
            val label = info.loadLabel(packageManager)?.toString()?.trim().orEmpty().ifEmpty { pkg }
            options.add(label to pkg)
        }
        musicAppOptions = options

        val adapter = ArrayAdapter(
            this,
            android.R.layout.simple_spinner_item,
            options.map { it.first }
        ).apply {
            setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item)
        }
        suppressMusicSpinner = true
        binding.spinnerMusicApp.adapter = adapter
        val selectedIdx = options.indexOfFirst { it.second == prefs.preferredMusicPackage }.coerceAtLeast(0)
        binding.spinnerMusicApp.setSelection(selectedIdx, false)
        suppressMusicSpinner = false

        binding.spinnerMusicApp.onItemSelectedListener = object : AdapterView.OnItemSelectedListener {
            override fun onItemSelected(parent: AdapterView<*>?, view: View?, position: Int, id: Long) {
                if (suppressMusicSpinner) return
                prefs.preferredMusicPackage = musicAppOptions.getOrNull(position)?.second.orEmpty()
            }

            override fun onNothingSelected(parent: AdapterView<*>?) {}
        }
    }

    private fun renderPlaylist() {
        val tracks = prefs.localPlaylist
        binding.playlistContainer.removeAllViews()
        binding.tvPlaylistEmpty.visibility = if (tracks.isEmpty()) View.VISIBLE else View.GONE
        binding.btnClearPlaylist.isEnabled = tracks.isNotEmpty()

        tracks.forEachIndexed { index, track ->
            val row = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setBackgroundColor(ContextCompat.getColor(this@MainActivity, R.color.tt_surface_elevated))
                setPadding(24, 12, 12, 12)
                val lp = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                ).apply {
                    bottomMargin = 10
                }
                layoutParams = lp
            }

            val label = TextView(this).apply {
                text = "${index + 1}. ${track.name}"
                setTextColor(ContextCompat.getColor(this@MainActivity, R.color.tt_text_primary))
                textSize = 13f
                maxLines = 1
                ellipsize = android.text.TextUtils.TruncateAt.END
                layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
            }

            val removeBtn = MaterialButton(
                this,
                null,
                com.google.android.material.R.attr.borderlessButtonStyle
            ).apply {
                text = "✕"
                minWidth = 0
                minimumWidth = 0
                setTextColor(ContextCompat.getColor(this@MainActivity, R.color.tt_secondary))
                setOnClickListener {
                    val updated = prefs.localPlaylist.toMutableList()
                    if (index in updated.indices) {
                        val removed = updated.removeAt(index)
                        YouTubeAudioExtractor.deleteIfPrivateCacheFile(this@MainActivity, removed.uri)
                        prefs.localPlaylist = updated
                        RoutineExecutor.invalidatePlaylist()
                        renderPlaylist()
                        syncHeroAndNowPlaying()
                    }
                }
            }

            row.addView(label)
            row.addView(removeBtn)
            binding.playlistContainer.addView(row)
        }
    }

    private fun resolveDisplayName(uri: Uri): String {
        try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0 && cursor.moveToFirst()) {
                    val name = cursor.getString(idx)
                    if (!name.isNullOrBlank()) return name
                }
            }
        } catch (_: Exception) {
        }
        return uri.lastPathSegment ?: "Local Track"
    }

    private fun bindScheduleSection() {
        binding.rowStartTime.setOnClickListener {
            TimePickerDialog(
                this,
                { _, hour, minute ->
                    prefs.startHour = hour
                    prefs.startMinute = minute
                    binding.tvStartTime.text = formatTime(hour, minute)
                    AlarmScheduler.scheduleAll(this)
                    refreshScheduleSummary()
                },
                prefs.startHour,
                prefs.startMinute,
                true
            ).show()
        }

        binding.rowStopTime.setOnClickListener {
            TimePickerDialog(
                this,
                { _, hour, minute ->
                    prefs.stopHour = hour
                    prefs.stopMinute = minute
                    binding.tvStopTime.text = formatTime(hour, minute)
                    AlarmScheduler.scheduleAll(this)
                    refreshScheduleSummary()
                },
                prefs.stopHour,
                prefs.stopMinute,
                true
            ).show()
        }

        binding.switchStartEnabled.setOnCheckedChangeListener { _, isChecked ->
            if (suppressScheduleEvents) return@setOnCheckedChangeListener
            if (isChecked) {
                ensurePermissions(requiredRoutinePermissions()) {
                    prefs.startEnabled = true
                    AlarmScheduler.scheduleAll(this)
                    refreshScheduleSummary()
                }
            } else {
                prefs.startEnabled = false
                AlarmScheduler.scheduleAll(this)
                refreshScheduleSummary()
            }
        }

        binding.switchStopEnabled.setOnCheckedChangeListener { _, isChecked ->
            prefs.stopEnabled = isChecked
            AlarmScheduler.scheduleAll(this)
            refreshScheduleSummary()
        }

        dayChipMap().forEach { (chip, _) ->
            chip.setOnCheckedChangeListener { _, _ ->
                val selected = dayChipMap()
                    .filter { (c, _) -> c.isChecked }
                    .map { (_, day) -> day }
                    .toSet()
                prefs.repeatDays = selected
                AlarmScheduler.scheduleAll(this)
                refreshScheduleSummary()
            }
        }
    }

    private fun bindListenerSection() {
        binding.switchListenerEnabled.setOnCheckedChangeListener { _, isChecked ->
            if (suppressListenerEvents) return@setOnCheckedChangeListener
            if (isChecked) {
                ensurePermissions(requiredRoutinePermissions()) {
                    prefs.listenerEnabled = true
                    ListenerService.startOrReload(this)
                    syncListenerSwitch()
                    syncHeroAndNowPlaying()
                }
            } else {
                prefs.listenerEnabled = false
                ListenerService.startOrReload(this)
                syncListenerSwitch()
                syncHeroAndNowPlaying()
            }
        }

        binding.toggleListenerMode.addOnButtonCheckedListener { _, checkedId, isChecked ->
            if (!isChecked) return@addOnButtonCheckedListener
            val mode = if (checkedId == R.id.btnModeVoice) ListenerMode.VOICE else ListenerMode.CLAP
            prefs.listenerMode = mode
            updateListenerModeVisibility(mode)
            if (prefs.listenerEnabled) {
                ListenerService.startOrReload(this)
            }
            syncListenerSwitch()
            syncHeroAndNowPlaying()
        }

        binding.sliderSensitivity.addOnChangeListener { _, value, _ ->
            val sensitivity = value.toInt().coerceIn(1, 100)
            prefs.clapSensitivity = sensitivity
            binding.tvSensitivityValue.text = "$sensitivity / 100"
        }

        binding.etVoicePhrase.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(s: Editable?) {
                val phrase = s?.toString().orEmpty()
                prefs.voicePhrase = phrase
                updateVoiceHint(prefs.voicePhrase)
            }
        })
    }

    private fun bindManualAndHardwareControls() {
        binding.toggleRoutineMode.addOnButtonCheckedListener { _, checkedId, isChecked ->
            if (!isChecked) return@addOnButtonCheckedListener
            prefs.routineActionMode = when (checkedId) {
                R.id.btnModeMediaOnly -> RoutineActionMode.MEDIA_ONLY
                R.id.btnModeFlashlightOnly -> RoutineActionMode.FLASHLIGHT_ONLY
                else -> RoutineActionMode.BOTH
            }
        }

        binding.sliderVolume.addOnChangeListener { _, value, fromUser ->
            val percent = value.toInt().coerceIn(0, 100)
            binding.tvVolumePercent.text = "$percent%"
            if (!fromUser || suppressVolumeSlider) return@addOnChangeListener
            prefs.targetVolumePercent = percent
            RoutineExecutor.setVolumePercent(this, percent, showUi = false)
        }

        binding.switchApplyVolumeOnStart.setOnCheckedChangeListener { _, isChecked ->
            prefs.applyVolumeOnStart = isChecked
        }

        binding.switchManualFlashlight.setOnCheckedChangeListener { _, isChecked ->
            if (suppressTorchSwitch) return@setOnCheckedChangeListener
            if (isChecked) {
                ensurePermissions(listOf(Manifest.permission.CAMERA)) {
                    val ok = RoutineExecutor.setTorch(this, true)
                    if (!ok) syncManualControlsState()
                    syncHeroAndNowPlaying()
                }
            } else {
                RoutineExecutor.setTorch(this, false)
                syncHeroAndNowPlaying()
            }
        }

        binding.sliderTorchBrightness.addOnChangeListener { _, value, fromUser ->
            if (!fromUser) return@addOnChangeListener
            val level = value.toInt().coerceAtLeast(1)
            ensurePermissions(listOf(Manifest.permission.CAMERA)) {
                RoutineExecutor.setTorchStrengthLevel(this, level)
                syncManualControlsState()
                syncHeroAndNowPlaying()
            }
        }

        binding.btnManualStart.setOnClickListener {
            ensurePermissions(requiredRoutinePermissions()) {
                RoutineExecutor.executeStartRoutine(this)
                syncManualControlsState()
                syncHeroAndNowPlaying()
            }
        }

        binding.btnManualStop.setOnClickListener {
            RoutineExecutor.executeStopRoutine(this)
            syncManualControlsState()
            syncHeroAndNowPlaying()
        }

        binding.btnPrevTrack.setOnClickListener {
            RoutineExecutor.previousTrack(this)
            syncHeroAndNowPlaying()
        }

        binding.btnNextTrack.setOnClickListener {
            RoutineExecutor.nextTrack(this)
            syncHeroAndNowPlaying()
        }
    }

    private fun bindRemoteTab() {
        binding.etHostPin.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(s: Editable?) {
                prefs.remotePin = s?.toString().orEmpty()
                if (prefs.remoteHostEnabled) {
                    syncRemoteHostState()
                }
            }
        })

        binding.etTargetIp.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(s: Editable?) {
                prefs.remoteTargetIp = s?.toString().orEmpty()
            }
        })

        binding.etTargetPin.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(s: Editable?) {
                prefs.remoteTargetPin = s?.toString().orEmpty()
            }
        })

        binding.switchRemoteHost.setOnCheckedChangeListener { _, isChecked ->
            if (suppressRemoteHostSwitch) return@setOnCheckedChangeListener
            if (isChecked) {
                val perms = requiredBluetoothPermissions()
                ensurePermissions(perms) {
                    prefs.remoteHostEnabled = true
                    ListenerService.startOrReload(this)
                    syncRemoteHostState()
                    syncHeroAndNowPlaying()
                }
            } else {
                prefs.remoteHostEnabled = false
                ListenerService.startOrReload(this)
                syncRemoteHostState()
                syncHeroAndNowPlaying()
            }
        }

        binding.toggleRemoteTransport.addOnButtonCheckedListener { _, checkedId, isChecked ->
            if (!isChecked) return@addOnButtonCheckedListener
            val useBt = checkedId == R.id.btnRemoteBluetooth
            prefs.remoteUseBluetooth = useBt
            updateRemoteTransportVisibility(useBt)
            if (useBt) {
                ensurePermissions(requiredBluetoothPermissions()) {
                    loadPairedBluetoothDevices()
                }
            }
        }

        binding.btnScanWifi.setOnClickListener {
            binding.tvRemoteStatus.text = "Scanning same Wi-Fi network..."
            Thread {
                val hosts = RemoteClient.discoverWifiHosts()
                runOnUiThread {
                    if (hosts.isEmpty()) {
                        binding.tvRemoteStatus.text =
                            "No hosts found. Ensure Host is enabled on the other phone."
                    } else {
                        val first = hosts.first()
                        binding.etTargetIp.setText(first.ip)
                        prefs.remoteTargetIp = first.ip
                        binding.tvRemoteStatus.text =
                            "Found ${hosts.size} host(s): ${first.name} (${first.ip})"
                    }
                }
            }.start()
        }

        binding.btnScanQr.setOnClickListener {
            ensurePermissions(listOf(Manifest.permission.CAMERA)) {
                val options = ScanOptions().apply {
                    setDesiredBarcodeFormats(ScanOptions.QR_CODE)
                    setPrompt("Scan TorchTube Host QR Code")
                    setBeepEnabled(false)
                    setOrientationLocked(false)
                }
                qrScanLauncher.launch(options)
            }
        }

        binding.btnRefreshBt.setOnClickListener {
            ensurePermissions(requiredBluetoothPermissions()) {
                loadPairedBluetoothDevices()
            }
        }

        binding.btnPingHost.setOnClickListener { sendRemoteCommand(RemoteProtocol.CMD_PING) }
        binding.btnRemoteStart.setOnClickListener { sendRemoteCommand(RemoteProtocol.CMD_START) }
        binding.btnRemoteStop.setOnClickListener { sendRemoteCommand(RemoteProtocol.CMD_STOP) }
        binding.btnRemoteTorchOn.setOnClickListener { sendRemoteCommand(RemoteProtocol.CMD_TORCH_ON) }
        binding.btnRemoteTorchOff.setOnClickListener { sendRemoteCommand(RemoteProtocol.CMD_TORCH_OFF) }
        binding.btnRemoteVolDown.setOnClickListener { sendRemoteCommand(RemoteProtocol.CMD_VOL_DOWN) }
        binding.btnRemoteVolUp.setOnClickListener { sendRemoteCommand(RemoteProtocol.CMD_VOL_UP) }

        binding.toggleRemoteMode.addOnButtonCheckedListener { _, checkedId, isChecked ->
            if (!isChecked) return@addOnButtonCheckedListener
            val modeStr = when (checkedId) {
                R.id.btnRemoteModeMedia -> RoutineActionMode.MEDIA_ONLY.name
                R.id.btnRemoteModeTorch -> RoutineActionMode.FLASHLIGHT_ONLY.name
                else -> RoutineActionMode.BOTH.name
            }
            sendRemoteCommand(RemoteProtocol.CMD_SET_MODE, mapOf("mode" to modeStr))
        }

        binding.rowRemoteStartTime.setOnClickListener {
            TimePickerDialog(
                this,
                { _, hour, minute ->
                    remoteSchedHour = hour
                    remoteSchedMinute = minute
                    binding.tvRemoteStartTime.text = formatTime(hour, minute)
                },
                remoteSchedHour,
                remoteSchedMinute,
                true
            ).show()
        }

        binding.btnSyncRemoteSchedule.setOnClickListener {
            sendRemoteCommand(
                RemoteProtocol.CMD_SET_SCHEDULE,
                mapOf(
                    "startEnabled" to binding.switchRemoteStartEnabled.isChecked.toString(),
                    "startHour" to remoteSchedHour.toString(),
                    "startMinute" to remoteSchedMinute.toString()
                )
            )
        }
    }

    private fun loadPairedBluetoothDevices() {
        val paired = RemoteClient.getPairedBluetoothDevices(this)
        btDevices = paired
        val labels = if (paired.isEmpty()) {
            listOf("No paired Bluetooth devices found")
        } else {
            paired.map { it.first }
        }
        val adapter = ArrayAdapter(this, android.R.layout.simple_spinner_item, labels).apply {
            setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item)
        }
        suppressBtSpinner = true
        binding.spinnerBtDevices.adapter = adapter
        val savedIdx = paired.indexOfFirst { it.second == prefs.remoteBtAddress }.coerceAtLeast(0)
        binding.spinnerBtDevices.setSelection(savedIdx, false)
        if (paired.isNotEmpty() && prefs.remoteBtAddress.isBlank()) {
            prefs.remoteBtAddress = paired[savedIdx].second
        }
        suppressBtSpinner = false

        binding.spinnerBtDevices.onItemSelectedListener = object : AdapterView.OnItemSelectedListener {
            override fun onItemSelected(parent: AdapterView<*>?, view: View?, position: Int, id: Long) {
                if (suppressBtSpinner) return
                prefs.remoteBtAddress = btDevices.getOrNull(position)?.second.orEmpty()
            }

            override fun onNothingSelected(parent: AdapterView<*>?) {}
        }
        binding.tvRemoteStatus.text = "Loaded ${paired.size} paired Bluetooth device(s)."
    }

    private fun sendRemoteCommand(cmd: String, params: Map<String, String> = emptyMap()) {
        val pin = binding.etTargetPin.text?.toString().orEmpty().trim().ifEmpty { prefs.remoteTargetPin }
        val req = RemoteRequest(pin = pin, cmd = cmd, params = params)
        val useBt = prefs.remoteUseBluetooth
        val targetIp = binding.etTargetIp.text?.toString().orEmpty().trim()
        val btAddr = prefs.remoteBtAddress

        binding.tvRemoteStatus.text = "Sending $cmd..."
        Thread {
            val response = if (useBt) {
                RemoteClient.sendBluetooth(this, btAddr, req)
            } else {
                RemoteClient.sendWifi(targetIp, req)
            }
            runOnUiThread {
                binding.tvRemoteStatus.text = "Host reply: $response"
            }
        }.start()
    }

    private fun updateRemoteTransportVisibility(useBluetooth: Boolean) {
        binding.groupRemoteWifi.visibility = if (useBluetooth) View.GONE else View.VISIBLE
        binding.groupRemoteBluetooth.visibility = if (useBluetooth) View.VISIBLE else View.GONE
    }

    private fun syncRemoteHostState() {
        suppressRemoteHostSwitch = true
        binding.switchRemoteHost.isChecked = prefs.remoteHostEnabled
        suppressRemoteHostSwitch = false

        if (prefs.remoteHostEnabled) {
            val ip = RemoteServer.getLocalWifiIp()
            binding.tvHostAddress.text = "Host IP: $ip:${RemoteProtocol.WIFI_HTTP_PORT}"
            binding.tvHostStatus.text = "Listening on Wi-Fi :${RemoteProtocol.WIFI_HTTP_PORT} & Bluetooth RFCOMM"
            if (ip != "Unavailable") {
                try {
                    val payload = RemoteProtocol.buildPairingQr(
                        ip = ip,
                        port = RemoteProtocol.WIFI_HTTP_PORT,
                        pin = prefs.remotePin
                    )
                    val qrBmp = BarcodeEncoder().encodeBitmap(
                        payload,
                        BarcodeFormat.QR_CODE,
                        420,
                        420
                    )
                    binding.ivHostQrCode.setImageBitmap(qrBmp)
                    binding.groupHostQr.visibility = View.VISIBLE
                } catch (_: Exception) {
                    binding.groupHostQr.visibility = View.GONE
                }
            } else {
                binding.groupHostQr.visibility = View.GONE
            }
        } else {
            binding.tvHostAddress.text = "Host IP: Not active"
            binding.tvHostStatus.text = "Remote host offline"
            binding.groupHostQr.visibility = View.GONE
        }
    }

    private fun syncManualControlsState() {
        suppressTorchSwitch = true
        binding.switchManualFlashlight.isChecked = RoutineExecutor.isTorchOn
        suppressTorchSwitch = false

        val volPercent = if (prefs.applyVolumeOnStart) {
            prefs.targetVolumePercent
        } else {
            RoutineExecutor.getCurrentVolumePercent(this)
        }.coerceIn(0, 100)
        suppressVolumeSlider = true
        binding.sliderVolume.value = volPercent.toFloat()
        binding.tvVolumePercent.text = "$volPercent%"
        suppressVolumeSlider = false
    }

    private fun syncHeroAndNowPlaying() {
        val badges = mutableListOf<String>()
        badges.add(if (RoutineExecutor.isTorchOn) "Torch ON" else "Torch OFF")
        if (prefs.listenerEnabled) {
            badges.add(if (prefs.listenerMode == ListenerMode.CLAP) "3-Clap Active" else "Voice Active")
        }
        if (prefs.remoteHostEnabled) {
            badges.add("Remote Host")
        }
        binding.tvHeroStatus.text = badges.joinToString(" • ")

        val count = prefs.localPlaylist.size
        binding.tvNowPlaying.text = when {
            RoutineExecutor.nowPlayingTitle.isNotBlank() -> "Playing: ${RoutineExecutor.nowPlayingTitle}"
            count > 0 -> "Playlist ready ($count track${if (count == 1) "" else "s"})"
            else -> getString(R.string.now_playing_idle)
        }
    }

    private fun syncListenerSwitch() {
        suppressListenerEvents = true
        binding.switchListenerEnabled.isChecked = prefs.listenerEnabled
        suppressListenerEvents = false

        binding.tvListenerStatus.text = if (prefs.listenerEnabled) {
            if (prefs.listenerMode == ListenerMode.CLAP) {
                "Active: Listening for 3 claps"
            } else {
                "Active: Listening for \"${prefs.voicePhrase}\""
            }
        } else {
            getString(R.string.listener_master_label)
        }
    }

    private fun updateListenerModeVisibility(mode: ListenerMode) {
        binding.groupClapSettings.visibility = if (mode == ListenerMode.CLAP) View.VISIBLE else View.GONE
        binding.groupVoiceSettings.visibility = if (mode == ListenerMode.VOICE) View.VISIBLE else View.GONE
    }

    private fun updateVoiceHint(phrase: String) {
        binding.tvVoiceStopHint.text = getString(R.string.voice_stop_hint, phrase)
    }

    private fun refreshScheduleSummary() {
        val parts = mutableListOf<String>()
        val formatter = SimpleDateFormat("EEE HH:mm", Locale.getDefault())
        val now = System.currentTimeMillis()

        if (prefs.startEnabled) {
            val nextStart = AlarmScheduler.computeNextTriggerMillis(
                nowMillis = now,
                targetHour = prefs.startHour,
                targetMinute = prefs.startMinute,
                repeatDays = prefs.repeatDays,
                shiftDaysByOne = false
            )
            parts.add("Next Start: ${formatter.format(Date(nextStart))}")
        }

        if (prefs.stopEnabled) {
            val shift = AlarmScheduler.shouldShiftStopDay(
                startEnabled = prefs.startEnabled,
                stopEnabled = true,
                startHour = prefs.startHour,
                startMinute = prefs.startMinute,
                stopHour = prefs.stopHour,
                stopMinute = prefs.stopMinute,
                repeatDays = prefs.repeatDays
            )
            val nextStop = AlarmScheduler.computeNextTriggerMillis(
                nowMillis = now,
                targetHour = prefs.stopHour,
                targetMinute = prefs.stopMinute,
                repeatDays = prefs.repeatDays,
                shiftDaysByOne = shift
            )
            val rolloverNote = if (shift) " (overnight)" else ""
            parts.add("Next Stop: ${formatter.format(Date(nextStop))}$rolloverNote")
        }

        binding.tvScheduleSummary.text = if (parts.isEmpty()) {
            "No active schedule."
        } else {
            parts.joinToString("  •  ")
        }
    }

    private fun requiredRoutinePermissions(): List<String> {
        val list = mutableListOf(
            Manifest.permission.CAMERA,
            Manifest.permission.RECORD_AUDIO
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            list.add(Manifest.permission.POST_NOTIFICATIONS)
        }
        return list
    }

    private fun requiredBluetoothPermissions(): List<String> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            listOf(Manifest.permission.BLUETOOTH_CONNECT, Manifest.permission.BLUETOOTH_SCAN)
        } else {
            emptyList()
        }
    }

    private fun ensurePermissions(required: List<String>, onGranted: () -> Unit) {
        val missing = required.filter {
            ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED
        }
        if (missing.isEmpty()) {
            onGranted()
        } else {
            pendingAfterPermissions = onGranted
            permissionLauncher.launch(missing.toTypedArray())
        }
    }

    private fun dayChipMap(): List<Pair<Chip, Int>> = listOf(
        binding.chipMon to Calendar.MONDAY,
        binding.chipTue to Calendar.TUESDAY,
        binding.chipWed to Calendar.WEDNESDAY,
        binding.chipThu to Calendar.THURSDAY,
        binding.chipFri to Calendar.FRIDAY,
        binding.chipSat to Calendar.SATURDAY,
        binding.chipSun to Calendar.SUNDAY
    )

    private fun formatTime(hour: Int, minute: Int): String =
        String.format(Locale.US, "%02d:%02d", hour, minute)

    private fun currentAppVersion(): String {
        return try {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(packageName, 0).versionName ?: "2.3.0"
        } catch (_: Exception) {
            "2.3.0"
        }
    }

    private fun bindUpdaterSection() {
        binding.btnCheckUpdates.setOnClickListener {
            checkForUpdates(manual = true)
        }
        val now = System.currentTimeMillis()
        if (now - prefs.lastUpdateCheckMs >= AppUpdater.AUTO_CHECK_INTERVAL_MS) {
            checkForUpdates(manual = false)
        }
    }

    private fun checkForUpdates(manual: Boolean) {
        if (manual) {
            binding.btnCheckUpdates.isEnabled = false
            binding.tvUpdateStatus.visibility = View.VISIBLE
            binding.tvUpdateStatus.text = "Checking GitHub Releases..."
        }
        val current = currentAppVersion()
        Thread({
            val result = AppUpdater.checkLatestRelease(current)
            runOnUiThread {
                if (manual) binding.btnCheckUpdates.isEnabled = true
                when (result) {
                    is UpdateCheckResult.UpdateAvailable -> {
                        prefs.lastUpdateCheckMs = System.currentTimeMillis()
                        if (manual) {
                            binding.tvUpdateStatus.visibility = View.VISIBLE
                            binding.tvUpdateStatus.text = "Update available: ${result.release.tagName}"
                        }
                        if (!isFinishing && !isDestroyed) {
                            showUpdateDialog(result.release)
                        }
                    }
                    is UpdateCheckResult.UpToDate -> {
                        prefs.lastUpdateCheckMs = System.currentTimeMillis()
                        if (manual) {
                            binding.tvUpdateStatus.visibility = View.VISIBLE
                            binding.tvUpdateStatus.text = "Up to date (v${result.currentVersion})"
                        }
                    }
                    is UpdateCheckResult.Error -> {
                        if (manual) {
                            binding.tvUpdateStatus.visibility = View.VISIBLE
                            binding.tvUpdateStatus.text = result.message
                        }
                    }
                }
            }
        }, "TorchTube-UpdateCheck").start()
    }

    private fun showUpdateDialog(release: ReleaseInfo) {
        val notes = release.releaseNotes.ifBlank { "A newer version of TorchTube Automator is ready." }
            .take(800)
        MaterialAlertDialogBuilder(this)
            .setTitle(getString(R.string.update_available_title, release.tagName))
            .setMessage(notes)
            .setPositiveButton(R.string.btn_update_now) { _, _ ->
                val apkUrl = release.apkDownloadUrl
                if (apkUrl == null) {
                    startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(release.htmlUrl)))
                    return@setPositiveButton
                }
                if (!packageManager.canRequestPackageInstalls()) {
                    Toast.makeText(
                        this,
                        "Allow installing updates for TorchTube, then tap Update Now again.",
                        Toast.LENGTH_LONG
                    ).show()
                    startActivity(
                        Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:$packageName")
                        )
                    )
                    return@setPositiveButton
                }
                downloadAndInstallUpdate(apkUrl, release.versionName)
            }
            .setNegativeButton(R.string.btn_later, null)
            .show()
    }

    private fun downloadAndInstallUpdate(apkUrl: String, versionName: String) {
        binding.btnCheckUpdates.isEnabled = false
        binding.tvUpdateStatus.visibility = View.VISIBLE
        binding.tvUpdateStatus.text = "Downloading update v$versionName..."

        Thread({
            try {
                val apkFile = AppUpdater.downloadApk(this, apkUrl, versionName) { pct ->
                    runOnUiThread {
                        binding.tvUpdateStatus.text = if (pct >= 0) {
                            "Downloading update: $pct%"
                        } else {
                            "Downloading update..."
                        }
                    }
                }
                runOnUiThread {
                    binding.btnCheckUpdates.isEnabled = true
                    binding.tvUpdateStatus.text = "Ready to install v$versionName"
                    AppUpdater.installApk(this, apkFile)
                }
            } catch (e: Exception) {
                runOnUiThread {
                    binding.btnCheckUpdates.isEnabled = true
                    binding.tvUpdateStatus.text = "Download failed: ${e.message ?: "error"}"
                }
            }
        }, "TorchTube-UpdateDownload").start()
    }
}
