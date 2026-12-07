package com.torchtube.automator

import android.Manifest
import android.animation.Animator
import android.animation.ObjectAnimator
import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.TimePickerDialog
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.ColorStateList
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.OpenableColumns
import android.provider.Settings
import android.text.Editable
import android.text.TextWatcher
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.animation.AccelerateDecelerateInterpolator
import android.view.animation.LinearInterpolator
import android.view.animation.OvershootInterpolator
import android.widget.AdapterView
import android.widget.ArrayAdapter
import android.widget.EditText
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.PopupMenu
import android.widget.TextView
import android.widget.Toast
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatActivity
import androidx.core.content.ContextCompat
import androidx.recyclerview.widget.ItemTouchHelper
import androidx.recyclerview.widget.LinearLayoutManager
import com.google.android.material.button.MaterialButton
import com.google.android.material.chip.Chip
import com.google.android.material.color.MaterialColors
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.google.android.material.progressindicator.LinearProgressIndicator
import com.google.android.material.slider.Slider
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
    private var suppressRemoteVolSlider = false
    private var suppressRemoteHostSwitch = false
    private var suppressThemeEvents = false
    private var playlistAdapter: PlaylistAdapter? = null
    private var playlistTouchHelper: ItemTouchHelper? = null
    private var homeGlowAnimators: List<ObjectAnimator> = emptyList()

    private var pendingAfterPermissions: (() -> Unit)? = null
    private var pendingAfterBtEnable: (() -> Unit)? = null
    private var musicAppOptions: List<Pair<String, String>> = emptyList()
    private var btDevices: List<Pair<String, String>> = emptyList()
    private val discoveredBtDevices = LinkedHashMap<String, BluetoothDevice>()

    private var remoteSchedHour = 7
    private var remoteSchedMinute = 0
    private var remoteSchedStopHour = 7
    private var remoteSchedStopMinute = 30

    @Volatile
    private var cancelCaching = false

    private var cacheUiState: CacheDownloadUiState = CacheDownloadReducer.initial()
    private var pendingSignInRetryUrl: String = ""

    private val inAppWebLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult()
    ) { result ->
        if (result.resultCode == RESULT_OK) {
            val data = result.data
            val retryCache = data?.getBooleanExtra(InAppWebActivity.EXTRA_RETRY_CACHE, false) == true
            val platformName = data?.getStringExtra(InAppWebActivity.EXTRA_PLATFORM).orEmpty()
            val platform = MediaPlatform.entries.firstOrNull { it.name == platformName }
            val retryUrl = pendingSignInRetryUrl.ifBlank {
                binding.etYoutubeUrl.text?.toString().orEmpty().trim()
            }
            pendingSignInRetryUrl = ""
            if (retryCache && platform != null && MediaPlaybackRouter.supportsOfflineCache(platform) &&
                UrlValidator.isValidMediaUrl(retryUrl)
            ) {
                startCachingMediaOffline(retryUrl, platform)
            } else {
                Toast.makeText(this, "In-app session updated.", Toast.LENGTH_SHORT).show()
            }
        } else {
            pendingSignInRetryUrl = ""
        }
    }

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
                existing.add(
                    AudioTrack(
                        uri = uriStr,
                        name = resolveDisplayName(uri),
                        source = PlaylistSource.LOCAL.name
                    )
                )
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

    private val btEnableLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult()
    ) {
        val adapter = getBluetoothAdapter()
        if (adapter?.isEnabled == true) {
            pendingAfterBtEnable?.invoke()
        } else {
            binding.tvRemoteStatus.text = "Bluetooth was not turned on."
        }
        pendingAfterBtEnable = null
    }

    private val btDiscoveryReceiver = object : BroadcastReceiver() {
        @SuppressLint("MissingPermission")
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                BluetoothDevice.ACTION_FOUND -> {
                    val device: BluetoothDevice? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE, BluetoothDevice::class.java)
                    } else {
                        @Suppress("DEPRECATION")
                        intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE)
                    }
                    if (device != null && !device.address.isNullOrBlank()) {
                        discoveredBtDevices[device.address] = device
                        renderDiscoveredBtDevices()
                    }
                }
                BluetoothAdapter.ACTION_DISCOVERY_FINISHED -> {
                    binding.tvRemoteStatus.text = if (discoveredBtDevices.isEmpty()) {
                        "Bluetooth scan finished. No nearby devices found."
                    } else {
                        "Found ${discoveredBtDevices.size} nearby Bluetooth device(s). Tap to pair."
                    }
                }
                BluetoothDevice.ACTION_BOND_STATE_CHANGED -> {
                    val device: BluetoothDevice? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE, BluetoothDevice::class.java)
                    } else {
                        @Suppress("DEPRECATION")
                        intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE)
                    }
                    val state = intent.getIntExtra(BluetoothDevice.EXTRA_BOND_STATE, BluetoothDevice.ERROR)
                    if (state == BluetoothDevice.BOND_BONDED && device != null) {
                        prefs.remoteBtAddress = device.address
                        loadPairedBluetoothDevices()
                        renderDiscoveredBtDevices()
                        binding.tvRemoteStatus.text =
                            "Paired with ${device.name ?: device.address}."
                    }
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        prefs = Prefs(this)
        when (prefs.themeMode) {
            AppThemeMode.DARK -> setTheme(R.style.Theme_TorchTube)
            AppThemeMode.LIGHT -> setTheme(R.style.Theme_TorchTube_Light)
            AppThemeMode.PINK -> setTheme(R.style.Theme_TorchTube_Pink)
        }
        super.onCreate(savedInstanceState)
        binding = ActivityMainBinding.inflate(layoutInflater)
        setContentView(binding.root)

        val btFilter = IntentFilter().apply {
            addAction(BluetoothDevice.ACTION_FOUND)
            addAction(BluetoothAdapter.ACTION_DISCOVERY_FINISHED)
            addAction(BluetoothDevice.ACTION_BOND_STATE_CHANGED)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(btDiscoveryReceiver, btFilter, Context.RECEIVER_EXPORTED)
        } else {
            registerReceiver(btDiscoveryReceiver, btFilter)
        }

        bindBottomNavigation()
        bindHomeTab()
        bindInitialState()
        bindThemeSwitcher()
        bindOnboardingActions()
        bindYoutubeSection()
        bindPlaylistSection()
        bindScheduleSection()
        bindListenerSection()
        bindManualAndHardwareControls()
        bindRemoteTab()
        bindUpdaterSection()
    }

    @SuppressLint("MissingPermission")
    override fun onDestroy() {
        stopHomeGlowAnimation()
        try {
            if (RemoteServer.hasBluetoothConnectPermission(this)) {
                getBluetoothAdapter()?.cancelDiscovery()
            }
        } catch (_: Exception) {
        }
        try {
            unregisterReceiver(btDiscoveryReceiver)
        } catch (_: Exception) {
        }
        super.onDestroy()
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

    private fun bindThemeSwitcher() {
        binding.toggleThemeMode.addOnButtonCheckedListener { _, checkedId, isChecked ->
            if (!isChecked || suppressThemeEvents) return@addOnButtonCheckedListener
            val targetMode = when (checkedId) {
                R.id.btnThemeLight -> AppThemeMode.LIGHT
                R.id.btnThemePink -> AppThemeMode.PINK
                else -> AppThemeMode.DARK
            }
            if (targetMode != prefs.themeMode) {
                prefs.themeMode = targetMode
                recreate()
            }
        }
    }

    private fun resolveThemeColor(attrResId: Int, fallback: Int): Int {
        return MaterialColors.getColor(this, attrResId, fallback)
    }

    private fun bindBottomNavigation() {
        binding.bottomNav.setOnItemSelectedListener { item ->
            binding.tabHome.visibility =
                if (item.itemId == R.id.nav_home) View.VISIBLE else View.GONE
            binding.tabControl.visibility =
                if (item.itemId == R.id.nav_control) View.VISIBLE else View.GONE
            binding.tabMediaSchedule.visibility =
                if (item.itemId == R.id.nav_media) View.VISIBLE else View.GONE
            binding.tabRemote.visibility =
                if (item.itemId == R.id.nav_remote) View.VISIBLE else View.GONE
            true
        }
        binding.bottomNav.selectedItemId = R.id.nav_home
    }

    private fun bindHomeTab() {
        attach3dPressEffect(binding.btnHomePower)
        binding.btnHomePower.setOnClickListener {
            if (RoutineExecutor.isRoutineRunning) {
                RoutineExecutor.executeStopRoutine(this)
                syncManualControlsState()
                syncHeroAndNowPlaying()
            } else {
                ensurePermissions(requiredRoutinePermissions()) {
                    RoutineExecutor.executeStartRoutine(this)
                    syncManualControlsState()
                    syncHeroAndNowPlaying()
                }
            }
        }
    }

    private fun syncHomePowerButton() {
        val isOn = RoutineExecutor.isRoutineRunning
        binding.btnHomePower.setBackgroundResource(
            if (isOn) R.drawable.bg_power_3d_on else R.drawable.bg_power_3d_off
        )
        binding.tvHomePowerLabel.text = if (isOn) "ON" else "OFF"
        val fgColor = if (isOn) Color.parseColor("#1A1000") else Color.parseColor("#CBD5E1")
        binding.tvHomePowerLabel.setTextColor(fgColor)
        binding.ivHomePowerIcon.imageTintList = ColorStateList.valueOf(
            if (isOn) Color.parseColor("#1A1000") else Color.parseColor("#94A3B8")
        )
        binding.tvHomeStateBadge.text = getString(
            if (isOn) R.string.home_state_on else R.string.home_state_off
        )
        binding.tvHomeStateBadge.setTextColor(
            if (isOn) {
                resolveThemeColor(com.google.android.material.R.attr.colorPrimary, Color.parseColor("#FF9F1C"))
            } else {
                resolveThemeColor(com.google.android.material.R.attr.colorOnSurfaceVariant, Color.parseColor("#94A3B8"))
            }
        )
        binding.tvHomeActionHint.text = getString(
            if (isOn) R.string.home_tap_to_stop else R.string.home_tap_to_start
        )

        val modeLabel = when (prefs.routineActionMode) {
            RoutineActionMode.BOTH -> "Torch + Media"
            RoutineActionMode.MEDIA_ONLY -> "Media Only"
            RoutineActionMode.FLASHLIGHT_ONLY -> "Flashlight Only"
        }
        val subtitle = when {
            isOn && RoutineExecutor.nowPlayingTitle.isNotBlank() ->
                "$modeLabel • ${RoutineExecutor.nowPlayingTitle}"
            prefs.routineActionMode.includesMedia -> {
                val activePl = prefs.getActivePlaylist()
                if (activePl.tracks.isNotEmpty()) "$modeLabel • ${activePl.name}" else modeLabel
            }
            else -> modeLabel
        }
        binding.tvHomeModeSummary.text = subtitle

        if (isOn) {
            startHomeGlowAnimation()
        } else {
            stopHomeGlowAnimation()
        }
    }

    private fun startHomeGlowAnimation() {
        if (homeGlowAnimators.isNotEmpty()) return
        val glow = binding.viewHomePowerGlow
        val sx = ObjectAnimator.ofFloat(glow, View.SCALE_X, 0.94f, 1.07f).apply {
            duration = 1500
            repeatMode = ValueAnimator.REVERSE
            repeatCount = ValueAnimator.INFINITE
            interpolator = AccelerateDecelerateInterpolator()
        }
        val sy = ObjectAnimator.ofFloat(glow, View.SCALE_Y, 0.94f, 1.07f).apply {
            duration = 1500
            repeatMode = ValueAnimator.REVERSE
            repeatCount = ValueAnimator.INFINITE
            interpolator = AccelerateDecelerateInterpolator()
        }
        val alpha = ObjectAnimator.ofFloat(glow, View.ALPHA, 0.55f, 1.0f).apply {
            duration = 1500
            repeatMode = ValueAnimator.REVERSE
            repeatCount = ValueAnimator.INFINITE
            interpolator = AccelerateDecelerateInterpolator()
        }
        homeGlowAnimators = listOf(sx, sy, alpha)
        homeGlowAnimators.forEach { it.start() }
    }

    private fun stopHomeGlowAnimation() {
        homeGlowAnimators.forEach { it.cancel() }
        homeGlowAnimators = emptyList()
        if (::binding.isInitialized) {
            binding.viewHomePowerGlow.alpha = 0f
            binding.viewHomePowerGlow.scaleX = 1f
            binding.viewHomePowerGlow.scaleY = 1f
        }
    }

    private fun bindInitialState() {
        val versionName = currentAppVersion()
        binding.tvAppVersion.text = "v$versionName"
        binding.tvAboutVersion.text = "Version $versionName"

        suppressThemeEvents = true
        val themeBtnId = when (prefs.themeMode) {
            AppThemeMode.DARK -> R.id.btnThemeDark
            AppThemeMode.LIGHT -> R.id.btnThemeLight
            AppThemeMode.PINK -> R.id.btnThemePink
        }
        binding.toggleThemeMode.check(themeBtnId)
        suppressThemeEvents = false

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
        binding.tvRemoteStopTime.text = formatTime(remoteSchedStopHour, remoteSchedStopMinute)
        binding.tvRemoteVolPercent.text = "${binding.sliderRemoteVolume.value.toInt()}%"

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
            applyCacheDownloadState(CacheDownloadReducer.onCancelling())
        }

        binding.btnCacheSignIn.setOnClickListener {
            val platform = cacheUiState.signInPlatform
                ?: UrlValidator.detectPlatform(binding.etYoutubeUrl.text?.toString().orEmpty().trim())
                ?: return@setOnClickListener
            pendingSignInRetryUrl = binding.etYoutubeUrl.text?.toString().orEmpty().trim()
            inAppWebLauncher.launch(
                InAppWebActivity.createSignInIntent(
                    context = this,
                    platform = platform,
                    retryCache = true
                )
            )
        }

        binding.btnCacheYoutubeOffline.setOnClickListener {
            val url = binding.etYoutubeUrl.text?.toString().orEmpty().trim()
            val platform = UrlValidator.detectPlatform(url)
            when {
                platform == null -> {
                    Toast.makeText(
                        this,
                        "Enter a valid YouTube, TikTok, Dailymotion, or Facebook link.",
                        Toast.LENGTH_SHORT
                    ).show()
                }
                !MediaPlaybackRouter.supportsOfflineCache(platform) -> {
                    Toast.makeText(
                        this,
                        "Spotify links cannot be cached offline (DRM). Use Test Link to open Spotify.",
                        Toast.LENGTH_SHORT
                    ).show()
                }
                else -> {
                    prefs.youtubeUrl = url
                    startCachingMediaOffline(url, platform)
                }
            }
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

        binding.btnSocialSignIn.setOnClickListener {
            val currentUrl = binding.etYoutubeUrl.text?.toString().orEmpty().trim()
            val detected = UrlValidator.detectPlatform(currentUrl)
            if (detected != null && MediaPlaybackRouter.supportsInAppSignIn(detected)) {
                pendingSignInRetryUrl = currentUrl
                inAppWebLauncher.launch(
                    InAppWebActivity.createSignInIntent(
                        context = this,
                        platform = detected,
                        retryCache = false
                    )
                )
            } else {
                showSocialSignInChooser(currentUrl)
            }
        }

        binding.btnPlayInApp.setOnClickListener {
            val url = binding.etYoutubeUrl.text?.toString().orEmpty().trim()
            val platform = UrlValidator.detectPlatform(url)
            if (platform == null) {
                binding.tilYoutubeUrl.error = getString(R.string.youtube_url_error)
                return@setOnClickListener
            }
            prefs.youtubeUrl = url
            if (platform == MediaPlatform.SPOTIFY) {
                Toast.makeText(
                    this,
                    "Spotify playback opens via the Spotify app.",
                    Toast.LENGTH_SHORT
                ).show()
                RoutineExecutor.launchMediaUrl(this, url)
            } else {
                RoutineExecutor.launchInAppWebPlayback(this, platform, url)
            }
        }
    }

    private fun showSocialSignInChooser(currentUrl: String) {
        val platforms = arrayOf(
            MediaPlatform.TIKTOK,
            MediaPlatform.DAILYMOTION,
            MediaPlatform.FACEBOOK
        )
        val labels = platforms.map { it.displayName }.toTypedArray()
        MaterialAlertDialogBuilder(this)
            .setTitle(R.string.btn_social_signin)
            .setItems(labels) { _, which ->
                val chosen = platforms[which]
                pendingSignInRetryUrl = currentUrl
                inAppWebLauncher.launch(
                    InAppWebActivity.createSignInIntent(
                        context = this,
                        platform = chosen,
                        retryCache = false
                    )
                )
            }
            .setNegativeButton(R.string.btn_close, null)
            .show()
    }

    private fun applyCacheDownloadState(state: CacheDownloadUiState) {
        if (isFinishing || isDestroyed) return
        cacheUiState = state
        binding.rowCacheProgress.visibility = if (state.showRow) View.VISIBLE else View.GONE
        if (state.isAnimating) {
            binding.progressCacheInline.isIndeterminate = true
            binding.progressCacheInline.visibility = View.VISIBLE
            binding.progressCacheInline.show()
        } else {
            if (binding.progressCacheInline.visibility == View.VISIBLE) {
                binding.progressCacheInline.hide()
            }
            binding.progressCacheInline.visibility = View.GONE
        }
        binding.tvCacheProgress.text = state.statusText
        binding.btnCancelCache.visibility = if (state.showCancelButton) View.VISIBLE else View.GONE
        binding.btnCancelCache.isEnabled = state.showCancelButton
        binding.btnCacheSignIn.visibility =
            if (state.requiresSignIn && state.signInPlatform != null) View.VISIBLE else View.GONE
        binding.btnCacheYoutubeOffline.isEnabled = state.isStartButtonEnabled
    }

    private fun startCachingMediaOffline(url: String, platform: MediaPlatform) {
        cancelCaching = false
        applyCacheDownloadState(CacheDownloadReducer.onStart(platform))

        Thread({
            var addedCount = 0
            var existingCount = 0
            var failedCount = 0
            var firstError: Exception? = null
            try {
                if (platform == MediaPlatform.YOUTUBE) {
                    val urls = if (YouTubeAudioExtractor.isYouTubePlaylistUrl(url)) {
                        try {
                            YouTubeAudioExtractor.resolvePlaylistVideoUrls(url)
                                .ifEmpty {
                                    if (YouTubeAudioExtractor.hasWatchVideoId(url)) listOf(url) else emptyList()
                                }
                        } catch (e: Exception) {
                            if (YouTubeAudioExtractor.hasWatchVideoId(url)) {
                                listOf(url)
                            } else {
                                throw e
                            }
                        }
                    } else {
                        listOf(url)
                    }
                    if (urls.isEmpty()) {
                        throw IllegalStateException("No tracks found in link")
                    }

                    for ((idx, videoUrl) in urls.withIndex()) {
                        if (cancelCaching) break
                        try {
                            runOnUiThread {
                                if (!cancelCaching) {
                                    applyCacheDownloadState(
                                        CacheDownloadReducer.onResolvingItem(idx, urls.size, platform)
                                    )
                                }
                            }
                            val resolved = YouTubeAudioExtractor.resolveAudioTrack(videoUrl)
                            if (cancelCaching) break
                            runOnUiThread {
                                if (!cancelCaching) {
                                    applyCacheDownloadState(
                                        CacheDownloadReducer.onDownloading(resolved.title, idx, urls.size)
                                    )
                                }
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
                                    if (!isFinishing && !isDestroyed) {
                                        renderPlaylist()
                                        syncHeroAndNowPlaying()
                                    }
                                }
                            } else {
                                existingCount++
                            }
                        } catch (_: java.util.concurrent.CancellationException) {
                            break
                        } catch (e: Exception) {
                            if (cancelCaching) break
                            failedCount++
                            if (firstError == null) firstError = e
                        }
                    }

                    if (!cancelCaching && addedCount == 0 && existingCount == 0 && failedCount > 0) {
                        throw (firstError ?: IllegalStateException("No tracks cached"))
                    }
                } else {
                    val resolved = SocialMediaExtractor.resolveMedia(
                        rawUrl = url,
                        platform = platform,
                        isCancelled = { cancelCaching }
                    )
                    if (cancelCaching) {
                        throw java.util.concurrent.CancellationException("Download cancelled")
                    }
                    runOnUiThread {
                        if (!cancelCaching) {
                            applyCacheDownloadState(
                                CacheDownloadReducer.onDownloading(resolved.title, 0, 1)
                            )
                        }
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
                            if (!isFinishing && !isDestroyed) {
                                renderPlaylist()
                                syncHeroAndNowPlaying()
                            }
                        }
                    } else {
                        existingCount++
                    }
                }

                runOnUiThread {
                    val nextState = if (cancelCaching) {
                        CacheDownloadReducer.onCancelled(addedCount)
                    } else {
                        CacheDownloadReducer.onCompleted(
                            addedCount = addedCount,
                            existingCount = existingCount,
                            failedCount = failedCount,
                            firstErrorMessage = firstError?.message
                        )
                    }
                    applyCacheDownloadState(nextState)
                }
            } catch (_: java.util.concurrent.CancellationException) {
                runOnUiThread {
                    applyCacheDownloadState(CacheDownloadReducer.onCancelled(addedCount))
                }
            } catch (e: SignInRequiredException) {
                runOnUiThread {
                    val nextState = if (cancelCaching) {
                        CacheDownloadReducer.onCancelled(addedCount)
                    } else {
                        CacheDownloadReducer.onFailed(
                            message = e.message,
                            requiresSignIn = true,
                            signInPlatform = e.platform
                        )
                    }
                    applyCacheDownloadState(nextState)
                }
            } catch (e: Exception) {
                runOnUiThread {
                    val nextState = if (cancelCaching) {
                        CacheDownloadReducer.onCancelled(addedCount)
                    } else {
                        CacheDownloadReducer.onFailed(e.message ?: "error")
                    }
                    applyCacheDownloadState(nextState)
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
        val trackAdapter = PlaylistAdapter(
            sourceIconProvider = ::sourceIconRes,
            onStartDrag = { holder -> playlistTouchHelper?.startDrag(holder) },
            onTrackClick = { position ->
                if (RoutineExecutor.playTrackAt(this, position)) {
                    playlistAdapter?.updatePlayingUri(RoutineExecutor.currentPlayingUri)
                    syncHeroAndNowPlaying()
                }
            },
            onTrackRemove = { index ->
                val activeId = prefs.getActivePlaylist().id
                val updated = prefs.localPlaylist.toMutableList()
                if (index in updated.indices) {
                    val removed = updated.removeAt(index)
                    prefs.localPlaylist = updated
                    if (!prefs.isTrackReferencedInOtherPlaylist(removed.uri, activeId)) {
                        YouTubeAudioExtractor.deleteIfPrivateCacheFile(this, removed.uri)
                    }
                    RoutineExecutor.invalidatePlaylist()
                    renderPlaylist()
                    syncHeroAndNowPlaying()
                }
            },
            onOrderCommitted = { fromIndex, toIndex, updatedTracks ->
                prefs.localPlaylist = updatedTracks
                RoutineExecutor.onPlaylistReordered(fromIndex, toIndex)
                syncHeroAndNowPlaying()
            }
        )
        val helper = ItemTouchHelper(PlaylistAdapter.DragCallback(trackAdapter))
        playlistAdapter = trackAdapter
        playlistTouchHelper = helper
        binding.rvPlaylist.layoutManager = LinearLayoutManager(this)
        binding.rvPlaylist.adapter = trackAdapter
        helper.attachToRecyclerView(binding.rvPlaylist)

        binding.btnPlaylistMenu.setOnClickListener { anchor ->
            showPlaylistOptionsMenu(anchor)
        }

        binding.btnAddPlaylistTracks.setOnClickListener {
            playlistPickerLauncher.launch(arrayOf("audio/*"))
        }

        binding.btnClearPlaylist.setOnClickListener {
            clearActivePlaylistTracks()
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

    private fun clearActivePlaylistTracks() {
        val activeId = prefs.getActivePlaylist().id
        val currentTracks = prefs.localPlaylist
        prefs.localPlaylist = emptyList()
        currentTracks.forEach { track ->
            if (!prefs.isTrackReferencedInOtherPlaylist(track.uri, activeId)) {
                YouTubeAudioExtractor.deleteIfPrivateCacheFile(this, track.uri)
            }
        }
        RoutineExecutor.invalidatePlaylist()
        RoutineExecutor.stopLocalMediaPlayer()
        renderPlaylist()
        syncHeroAndNowPlaying()
    }

    private fun showPlaylistOptionsMenu(anchor: View) {
        val active = prefs.getActivePlaylist()
        val all = prefs.namedPlaylists
        val popup = PopupMenu(this, anchor)
        popup.menu.add(0, 1, 0, "New Playlist")
        popup.menu.add(0, 2, 1, "Rename \"${active.name}\"")
        if (active.tracks.isNotEmpty()) {
            popup.menu.add(0, 3, 2, "Clear Tracks")
        }
        if (all.size > 1) {
            popup.menu.add(0, 4, 3, "Delete \"${active.name}\"")
        }
        popup.setOnMenuItemClickListener { item ->
            when (item.itemId) {
                1 -> showCreatePlaylistDialog()
                2 -> showRenamePlaylistDialog(active)
                3 -> clearActivePlaylistTracks()
                4 -> {
                    val orphans = prefs.deletePlaylist(active.id)
                    orphans.forEach { YouTubeAudioExtractor.deleteIfPrivateCacheFile(this, it.uri) }
                    RoutineExecutor.invalidatePlaylist()
                    RoutineExecutor.stopLocalMediaPlayer()
                    renderPlaylist()
                    syncHeroAndNowPlaying()
                    Toast.makeText(this, "Deleted \"${active.name}\"", Toast.LENGTH_SHORT).show()
                }
            }
            true
        }
        popup.show()
    }

    private fun showCreatePlaylistDialog() {
        val input = EditText(this).apply {
            hint = "Playlist name (e.g. Workout, Chill)"
            setSingleLine(true)
            setPadding(48, 32, 48, 24)
        }
        MaterialAlertDialogBuilder(this)
            .setTitle("Create Playlist")
            .setView(input)
            .setPositiveButton("Create") { _, _ ->
                val name = input.text?.toString()?.trim().orEmpty()
                if (name.isNotEmpty()) {
                    prefs.createPlaylist(name)
                    RoutineExecutor.invalidatePlaylist()
                    renderPlaylist()
                    syncHeroAndNowPlaying()
                }
            }
            .setNegativeButton("Cancel", null)
            .show()
    }

    private fun showRenamePlaylistDialog(playlist: NamedPlaylist) {
        val input = EditText(this).apply {
            setText(playlist.name)
            setSelection(playlist.name.length)
            setSingleLine(true)
            setPadding(48, 32, 48, 24)
        }
        MaterialAlertDialogBuilder(this)
            .setTitle("Rename Playlist")
            .setView(input)
            .setPositiveButton("Save") { _, _ ->
                val name = input.text?.toString()?.trim().orEmpty()
                if (name.isNotEmpty()) {
                    prefs.renamePlaylist(playlist.id, name)
                    renderPlaylist()
                    syncHeroAndNowPlaying()
                }
            }
            .setNegativeButton("Cancel", null)
            .show()
    }

    private fun renderPlaylist() {
        val allPlaylists = prefs.namedPlaylists
        val active = prefs.getActivePlaylist()
        val tracks = active.tracks

        binding.tvPlaylistCountBadge.text = "${tracks.size} track${if (tracks.size == 1) "" else "s"}"
        binding.tvPlaylistEmpty.visibility = if (tracks.isEmpty()) View.VISIBLE else View.GONE
        binding.tvPlaylistDragHint.visibility = if (tracks.size > 1) View.VISIBLE else View.GONE
        binding.btnClearPlaylist.isEnabled = tracks.isNotEmpty()

        binding.chipGroupPlaylists.removeAllViews()
        allPlaylists.forEach { pl ->
            val chip = Chip(this).apply {
                text = "${pl.name} (${pl.tracks.size})"
                isCheckable = true
                isChecked = pl.id == active.id
                isClickable = true
                setOnClickListener {
                    if (prefs.activePlaylistId != pl.id) {
                        prefs.activePlaylistId = pl.id
                        RoutineExecutor.invalidatePlaylist()
                        renderPlaylist()
                        syncHeroAndNowPlaying()
                    } else {
                        isChecked = true
                    }
                }
            }
            binding.chipGroupPlaylists.addView(chip)
        }
        val addChip = Chip(this).apply {
            text = getString(R.string.btn_new_playlist)
            isCheckable = false
            isClickable = true
            setOnClickListener { showCreatePlaylistDialog() }
        }
        binding.chipGroupPlaylists.addView(addChip)

        playlistAdapter?.submitTracks(tracks, RoutineExecutor.currentPlayingUri)
    }

    private fun sourceIconRes(source: PlaylistSource): Int = when (source) {
        PlaylistSource.YOUTUBE -> R.drawable.ic_source_youtube
        PlaylistSource.SPOTIFY -> R.drawable.ic_source_spotify
        PlaylistSource.TIKTOK -> R.drawable.ic_source_tiktok
        PlaylistSource.DAILYMOTION -> R.drawable.ic_source_dailymotion
        PlaylistSource.FACEBOOK -> R.drawable.ic_source_facebook
        PlaylistSource.LOCAL -> R.drawable.ic_source_local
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
            syncHomePowerButton()
            TorchTubeWidgetProvider.updateAllWidgets(this)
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
                ensurePermissions(requiredBluetoothPermissions()) {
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

        binding.btnMakeDiscoverable.setOnClickListener {
            ensureBluetoothReady {
                val discoverableIntent = Intent(BluetoothAdapter.ACTION_REQUEST_DISCOVERABLE).apply {
                    putExtra(BluetoothAdapter.EXTRA_DISCOVERABLE_DURATION, 120)
                }
                startActivity(discoverableIntent)
            }
        }

        binding.toggleRemoteTransport.addOnButtonCheckedListener { _, checkedId, isChecked ->
            if (!isChecked) return@addOnButtonCheckedListener
            val useBt = checkedId == R.id.btnRemoteBluetooth
            prefs.remoteUseBluetooth = useBt
            updateRemoteTransportVisibility(useBt)
            if (useBt) {
                ensureBluetoothReady {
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

        binding.btnScanPairBt.setOnClickListener {
            ensureBluetoothReady {
                startBluetoothScan()
            }
        }

        binding.btnRefreshBt.setOnClickListener {
            ensureBluetoothReady {
                loadPairedBluetoothDevices()
            }
        }

        binding.btnPingHost.setOnClickListener { sendRemoteCommand(RemoteProtocol.CMD_PING) }
        binding.btnRefreshRemoteStatus.setOnClickListener { sendRemoteCommand(RemoteProtocol.CMD_STATUS) }
        binding.btnRemoteStart.setOnClickListener { sendRemoteCommand(RemoteProtocol.CMD_START) }
        binding.btnRemoteStop.setOnClickListener { sendRemoteCommand(RemoteProtocol.CMD_STOP) }
        binding.btnRemotePrev.setOnClickListener { sendRemoteCommand(RemoteProtocol.CMD_PREV_TRACK) }
        binding.btnRemoteNext.setOnClickListener { sendRemoteCommand(RemoteProtocol.CMD_NEXT_TRACK) }
        binding.btnRemoteTorchOn.setOnClickListener { sendRemoteCommand(RemoteProtocol.CMD_TORCH_ON) }
        binding.btnRemoteTorchOff.setOnClickListener { sendRemoteCommand(RemoteProtocol.CMD_TORCH_OFF) }
        binding.btnRemoteVolDown.setOnClickListener { sendRemoteCommand(RemoteProtocol.CMD_VOL_DOWN) }
        binding.btnRemoteVolUp.setOnClickListener { sendRemoteCommand(RemoteProtocol.CMD_VOL_UP) }
        attach3dPressEffect(
            binding.btnRemoteStart,
            binding.btnRemoteStop,
            binding.btnRemotePrev,
            binding.btnRemoteNext,
            binding.btnRemoteTorchOn,
            binding.btnRemoteTorchOff,
            binding.btnRemoteVolDown,
            binding.btnRemoteVolUp
        )

        binding.sliderRemoteVolume.addOnChangeListener { _, value, _ ->
            binding.tvRemoteVolPercent.text = "${value.toInt()}%"
        }
        binding.sliderRemoteVolume.addOnSliderTouchListener(object : Slider.OnSliderTouchListener {
            override fun onStartTrackingTouch(slider: Slider) {}
            override fun onStopTrackingTouch(slider: Slider) {
                if (suppressRemoteVolSlider) return
                sendRemoteCommand(
                    RemoteProtocol.CMD_SET_VOL,
                    mapOf("percent" to slider.value.toInt().toString())
                )
            }
        })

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

        binding.rowRemoteStopTime.setOnClickListener {
            TimePickerDialog(
                this,
                { _, hour, minute ->
                    remoteSchedStopHour = hour
                    remoteSchedStopMinute = minute
                    binding.tvRemoteStopTime.text = formatTime(hour, minute)
                },
                remoteSchedStopHour,
                remoteSchedStopMinute,
                true
            ).show()
        }

        binding.btnSyncRemoteSchedule.setOnClickListener {
            sendRemoteCommand(
                RemoteProtocol.CMD_SET_SCHEDULE,
                mapOf(
                    "startEnabled" to binding.switchRemoteStartEnabled.isChecked.toString(),
                    "startHour" to remoteSchedHour.toString(),
                    "startMinute" to remoteSchedMinute.toString(),
                    "stopEnabled" to binding.switchRemoteStopEnabled.isChecked.toString(),
                    "stopHour" to remoteSchedStopHour.toString(),
                    "stopMinute" to remoteSchedStopMinute.toString()
                )
            )
        }
    }

    private fun getBluetoothAdapter(): BluetoothAdapter? {
        val manager = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        return manager?.adapter
    }

    @SuppressLint("MissingPermission")
    private fun ensureBluetoothReady(onReady: () -> Unit) {
        ensurePermissions(requiredBluetoothPermissions()) {
            val adapter = getBluetoothAdapter()
            if (adapter == null) {
                binding.tvRemoteStatus.text = "Bluetooth hardware unavailable on this device."
                return@ensurePermissions
            }
            if (!adapter.isEnabled) {
                pendingAfterBtEnable = onReady
                btEnableLauncher.launch(Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE))
            } else {
                onReady()
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun startBluetoothScan() {
        val adapter = getBluetoothAdapter() ?: return
        discoveredBtDevices.clear()
        renderDiscoveredBtDevices()
        if (adapter.isDiscovering) {
            adapter.cancelDiscovery()
        }
        val started = adapter.startDiscovery()
        binding.tvRemoteStatus.text = if (started) {
            "Scanning nearby Bluetooth devices (make the other phone Discoverable)..."
        } else {
            "Could not start Bluetooth scan. Check Location/Bluetooth permissions."
        }
    }

    @SuppressLint("MissingPermission")
    private fun renderDiscoveredBtDevices() {
        binding.btDiscoveredContainer.removeAllViews()
        if (discoveredBtDevices.isEmpty()) return

        val cardBg = resolveThemeColor(com.google.android.material.R.attr.colorSurfaceVariant, Color.DKGRAY)
        val textColor = resolveThemeColor(com.google.android.material.R.attr.colorOnSurface, Color.WHITE)

        discoveredBtDevices.values.forEach { device ->
            val name = device.name ?: "Unnamed Device"
            val isBonded = device.bondState == BluetoothDevice.BOND_BONDED
            val row = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setBackgroundColor(cardBg)
                setPadding(24, 10, 12, 10)
                val lp = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                ).apply { bottomMargin = 8 }
                layoutParams = lp
            }

            val label = TextView(this).apply {
                text = "$name (${device.address})"
                setTextColor(textColor)
                textSize = 12f
                maxLines = 1
                ellipsize = android.text.TextUtils.TruncateAt.END
                layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
            }

            val actionBtn = MaterialButton(
                this,
                null,
                com.google.android.material.R.attr.borderlessButtonStyle
            ).apply {
                text = if (isBonded) "Select" else "Pair"
                setOnClickListener {
                    if (device.bondState == BluetoothDevice.BOND_BONDED) {
                        prefs.remoteBtAddress = device.address
                        loadPairedBluetoothDevices()
                        binding.tvRemoteStatus.text = "Selected $name."
                    } else {
                        binding.tvRemoteStatus.text = "Pairing with $name..."
                        device.createBond()
                    }
                }
            }

            row.addView(label)
            row.addView(actionBtn)
            binding.btDiscoveredContainer.addView(row)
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
                val statusMap = RemoteProtocol.parseStatusReply(response)
                if (statusMap.isNotEmpty()) {
                    val torch = statusMap["torch"] ?: "?"
                    val vol = statusMap["vol"] ?: "?"
                    val mode = statusMap["mode"] ?: "?"
                    val playing = statusMap["playing"] ?: "Idle"
                    binding.tvRemoteLiveStatus.text =
                        "Torch: $torch • Vol: $vol% • Mode: $mode • $playing"
                    vol.toIntOrNull()?.let { v ->
                        val snapped = ((v.coerceIn(0, 100) + 2) / 5) * 5
                        suppressRemoteVolSlider = true
                        binding.sliderRemoteVolume.value = snapped.coerceIn(0, 100).toFloat()
                        binding.tvRemoteVolPercent.text = "$v%"
                        suppressRemoteVolSlider = false
                    }
                }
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

        val activePl = prefs.getActivePlaylist()
        val count = activePl.tracks.size
        binding.tvNowPlaying.text = when {
            RoutineExecutor.nowPlayingTitle.isNotBlank() -> "Playing: ${RoutineExecutor.nowPlayingTitle}"
            count > 0 -> "${activePl.name} ready ($count track${if (count == 1) "" else "s"})"
            else -> getString(R.string.now_playing_idle)
        }
        playlistAdapter?.updatePlayingUri(RoutineExecutor.currentPlayingUri)
        syncHomePowerButton()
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
            listOf(Manifest.permission.ACCESS_FINE_LOCATION)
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
        binding.btnShareApp.setOnClickListener {
            showShareAppDialog()
        }
        val now = System.currentTimeMillis()
        if (now - prefs.lastUpdateCheckMs >= AppUpdater.AUTO_CHECK_INTERVAL_MS) {
            checkForUpdates(manual = false)
        }
    }

    private fun showShareAppDialog() {
        val shareUrl = AppUpdater.DIRECT_APK_DOWNLOAD_URL
        val dialogView = layoutInflater.inflate(R.layout.dialog_share_app, null)
        val ivQr = dialogView.findViewById<ImageView>(R.id.ivShareQr)
        val tvUrl = dialogView.findViewById<TextView>(R.id.tvShareUrl)
        val btnCopy = dialogView.findViewById<MaterialButton>(R.id.btnShareCopyLink)
        val btnSend = dialogView.findViewById<MaterialButton>(R.id.btnShareSendLink)

        tvUrl.text = shareUrl
        try {
            ivQr.setImageBitmap(BarcodeEncoder().encodeBitmap(shareUrl, BarcodeFormat.QR_CODE, 560, 560))
        } catch (_: Exception) {
            Toast.makeText(this, "Could not generate Share QR code", Toast.LENGTH_SHORT).show()
        }

        btnCopy.setOnClickListener {
            val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
            clipboard.setPrimaryClip(ClipData.newPlainText("TorchTube APK Download", shareUrl))
            Toast.makeText(this, "Download link copied", Toast.LENGTH_SHORT).show()
        }

        btnSend.setOnClickListener {
            val sendIntent = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_SUBJECT, "TorchTube Automator APK")
                putExtra(Intent.EXTRA_TEXT, "Download TorchTube Automator:\n$shareUrl")
            }
            startActivity(Intent.createChooser(sendIntent, getString(R.string.share_dialog_title)))
        }

        MaterialAlertDialogBuilder(this)
            .setView(dialogView)
            .setNegativeButton("Close", null)
            .show()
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

    @SuppressLint("ClickableViewAccessibility")
    private fun attach3dPressEffect(vararg views: View) {
        val pressShiftPx = 3f * resources.displayMetrics.density
        views.forEach { button ->
            button.setOnTouchListener { v, event ->
                when (event.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        v.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
                        v.animate()
                            .translationY(pressShiftPx)
                            .scaleX(0.97f)
                            .scaleY(0.97f)
                            .setDuration(65)
                            .setInterpolator(AccelerateDecelerateInterpolator())
                            .start()
                    }
                    MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                        v.animate()
                            .translationY(0f)
                            .scaleX(1f)
                            .scaleY(1f)
                            .setDuration(140)
                            .setInterpolator(OvershootInterpolator(1.6f))
                            .start()
                    }
                }
                false
            }
        }
    }

    private fun startPulseRingAnimators(view: View, delayMs: Long): List<ObjectAnimator> {
        val sx = ObjectAnimator.ofFloat(view, View.SCALE_X, 0.78f, 1.55f).apply {
            duration = 1400
            repeatCount = ValueAnimator.INFINITE
            startDelay = delayMs
        }
        val sy = ObjectAnimator.ofFloat(view, View.SCALE_Y, 0.78f, 1.55f).apply {
            duration = 1400
            repeatCount = ValueAnimator.INFINITE
            startDelay = delayMs
        }
        val alpha = ObjectAnimator.ofFloat(view, View.ALPHA, 0.75f, 0f).apply {
            duration = 1400
            repeatCount = ValueAnimator.INFINITE
            startDelay = delayMs
        }
        sx.start()
        sy.start()
        alpha.start()
        return listOf(sx, sy, alpha)
    }

    private fun downloadAndInstallUpdate(apkUrl: String, versionName: String) {
        binding.btnCheckUpdates.isEnabled = false
        binding.tvUpdateStatus.visibility = View.VISIBLE
        binding.tvUpdateStatus.text = "Downloading update v$versionName..."

        val dialogView = layoutInflater.inflate(R.layout.dialog_updating, null)
        val pulse1 = dialogView.findViewById<View>(R.id.viewUpdatePulse1)
        val pulse2 = dialogView.findViewById<View>(R.id.viewUpdatePulse2)
        val orbit = dialogView.findViewById<View>(R.id.viewUpdateOrbit)
        val logoCard = dialogView.findViewById<View>(R.id.cardUpdateLogo)
        val tvTitle = dialogView.findViewById<TextView>(R.id.tvUpdateDialogTitle)
        val tvVersion = dialogView.findViewById<TextView>(R.id.tvUpdateDialogVersion)
        val progressBar = dialogView.findViewById<LinearProgressIndicator>(R.id.progressUpdateDialog)
        val tvPercent = dialogView.findViewById<TextView>(R.id.tvUpdateDialogPercent)

        tvVersion.text = "v$versionName"

        val dialog = MaterialAlertDialogBuilder(this)
            .setView(dialogView)
            .setCancelable(false)
            .create()

        val orbitAnim = ObjectAnimator.ofFloat(orbit, View.ROTATION, 0f, 360f).apply {
            duration = 1500
            interpolator = LinearInterpolator()
            repeatCount = ValueAnimator.INFINITE
        }
        val floatPx = 5f * resources.displayMetrics.density
        val floatAnim = ObjectAnimator.ofFloat(logoCard, View.TRANSLATION_Y, floatPx, -floatPx).apply {
            duration = 1200
            interpolator = AccelerateDecelerateInterpolator()
            repeatCount = ValueAnimator.INFINITE
            repeatMode = ValueAnimator.REVERSE
        }

        val activeAnimators = mutableListOf<Animator>(orbitAnim, floatAnim)
        dialog.setOnDismissListener {
            activeAnimators.forEach { it.cancel() }
            activeAnimators.clear()
        }
        dialog.show()

        orbitAnim.start()
        floatAnim.start()
        activeAnimators.addAll(startPulseRingAnimators(pulse1, 0L))
        activeAnimators.addAll(startPulseRingAnimators(pulse2, 700L))

        Thread({
            try {
                val apkFile = AppUpdater.downloadApk(this, apkUrl, versionName) { pct ->
                    runOnUiThread {
                        if (isFinishing || isDestroyed) return@runOnUiThread
                        if (pct >= 0) {
                            if (progressBar.isIndeterminate) progressBar.isIndeterminate = false
                            progressBar.setProgressCompat(pct, true)
                            tvPercent.text = "$pct%"
                            binding.tvUpdateStatus.text = "Downloading update: $pct%"
                        } else {
                            tvPercent.text = "Downloading..."
                            binding.tvUpdateStatus.text = "Downloading update..."
                        }
                    }
                }
                runOnUiThread {
                    binding.btnCheckUpdates.isEnabled = true
                    binding.tvUpdateStatus.text = "Ready to install v$versionName"
                    if (isFinishing || isDestroyed) {
                        AppUpdater.installApk(this, apkFile)
                        return@runOnUiThread
                    }
                    activeAnimators.forEach { it.cancel() }
                    progressBar.isIndeterminate = false
                    progressBar.setProgressCompat(100, true)
                    tvTitle.text = "Update Ready!"
                    tvPercent.text = "Launching installer..."
                    logoCard.animate()
                        .translationY(0f)
                        .scaleX(1.14f)
                        .scaleY(1.14f)
                        .setDuration(220)
                        .setInterpolator(OvershootInterpolator(2.2f))
                        .withEndAction {
                            logoCard.animate().scaleX(1f).scaleY(1f).setDuration(150).start()
                        }
                        .start()
                    dialogView.postDelayed({
                        if (!isFinishing && !isDestroyed && dialog.isShowing) {
                            dialog.dismiss()
                        }
                        AppUpdater.installApk(this, apkFile)
                    }, 550L)
                }
            } catch (e: Exception) {
                runOnUiThread {
                    binding.btnCheckUpdates.isEnabled = true
                    binding.tvUpdateStatus.text = "Download failed: ${e.message ?: "error"}"
                    if (!isFinishing && !isDestroyed && dialog.isShowing) {
                        dialog.dismiss()
                    }
                }
            }
        }, "TorchTube-UpdateDownload").start()
    }
}
