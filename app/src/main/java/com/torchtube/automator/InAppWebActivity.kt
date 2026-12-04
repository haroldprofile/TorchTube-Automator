package com.torchtube.automator

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.os.Build
import android.os.Bundle
import android.view.View
import android.view.WindowManager
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Toast
import androidx.activity.OnBackPressedCallback
import androidx.appcompat.app.AppCompatActivity
import com.torchtube.automator.databinding.ActivityInAppWebBinding

class InAppWebActivity : AppCompatActivity() {

    private lateinit var binding: ActivityInAppWebBinding
    private var targetUrl: String = ""
    private var platformName: String = ""
    private var mode: String = MODE_SIGN_IN
    private var retryCache: Boolean = false

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        val prefs = Prefs(this)
        when (prefs.themeMode) {
            AppThemeMode.DARK -> setTheme(R.style.Theme_TorchTube)
            AppThemeMode.LIGHT -> setTheme(R.style.Theme_TorchTube_Light)
            AppThemeMode.PINK -> setTheme(R.style.Theme_TorchTube_Pink)
        }
        super.onCreate(savedInstanceState)

        if (intent.getBooleanExtra(EXTRA_ALLOW_LOCKSCREEN, false)) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                setShowWhenLocked(true)
                setTurnScreenOn(true)
            } else {
                @Suppress("DEPRECATION")
                window.addFlags(
                    WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                        WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
                )
            }
        }

        binding = ActivityInAppWebBinding.inflate(layoutInflater)
        setContentView(binding.root)

        mode = intent.getStringExtra(EXTRA_MODE) ?: MODE_SIGN_IN
        platformName = intent.getStringExtra(EXTRA_PLATFORM).orEmpty()
        retryCache = intent.getBooleanExtra(EXTRA_RETRY_CACHE, false)
        val platform = MediaPlatform.entries.firstOrNull { it.name == platformName }
        targetUrl = intent.getStringExtra(EXTRA_URL)?.trim().orEmpty()
            .ifEmpty { platform?.let(MediaPlaybackRouter::signInUrlFor).orEmpty() }

        if (targetUrl.isBlank()) {
            finish()
            return
        }

        val displayPlatform = platform?.displayName ?: "Media"
        binding.tvWebTitle.text = if (mode == MODE_SIGN_IN) {
            getString(R.string.in_app_web_title_signin, displayPlatform)
        } else {
            getString(R.string.in_app_web_title_playback, displayPlatform)
        }
        binding.tvWebSubtitle.text = targetUrl
        binding.tvWebHint.visibility = if (mode == MODE_SIGN_IN) View.VISIBLE else View.GONE

        val cookieManager = CookieManager.getInstance()
        cookieManager.setAcceptCookie(true)
        cookieManager.setAcceptThirdPartyCookies(binding.webViewInApp, true)

        binding.webViewInApp.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            mediaPlaybackRequiresUserGesture = false
            useWideViewPort = true
            loadWithOverviewMode = true
            mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
            userAgentString = SocialMediaExtractor.BROWSER_USER_AGENT
        }

        binding.webViewInApp.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                if (newProgress in 1..99) {
                    binding.progressWebLoad.visibility = View.VISIBLE
                    binding.progressWebLoad.setProgressCompat(newProgress, true)
                } else {
                    binding.progressWebLoad.visibility = View.GONE
                }
            }
        }

        binding.webViewInApp.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(
                view: WebView?,
                request: WebResourceRequest?
            ): Boolean {
                val nextUrl = request?.url?.toString().orEmpty()
                return !(nextUrl.startsWith("http://", ignoreCase = true) ||
                    nextUrl.startsWith("https://", ignoreCase = true))
            }

            override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {
                if (!url.isNullOrBlank()) {
                    binding.tvWebSubtitle.text = url
                }
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                binding.progressWebLoad.visibility = View.GONE
                if (!url.isNullOrBlank()) {
                    binding.tvWebSubtitle.text = url
                }
                CookieManager.getInstance().flush()
            }
        }

        binding.btnWebClose.setOnClickListener {
            CookieManager.getInstance().flush()
            setResult(RESULT_CANCELED)
            finish()
        }

        binding.btnWebDone.setOnClickListener {
            CookieManager.getInstance().flush()
            val resultIntent = Intent().apply {
                putExtra(EXTRA_URL, targetUrl)
                putExtra(EXTRA_PLATFORM, platformName)
                putExtra(EXTRA_RETRY_CACHE, retryCache)
            }
            setResult(RESULT_OK, resultIntent)
            finish()
        }

        binding.btnWebClearSession.setOnClickListener {
            val cm = CookieManager.getInstance()
            cm.removeAllCookies {
                cm.flush()
            }
            WebStorage.getInstance().deleteAllData()
            binding.webViewInApp.clearCache(true)
            Toast.makeText(this, "In-app session cookies cleared.", Toast.LENGTH_SHORT).show()
            binding.webViewInApp.loadUrl(targetUrl)
        }

        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                if (binding.webViewInApp.canGoBack()) {
                    binding.webViewInApp.goBack()
                } else {
                    CookieManager.getInstance().flush()
                    finish()
                }
            }
        })

        binding.webViewInApp.loadUrl(targetUrl)
    }

    override fun onPause() {
        try {
            CookieManager.getInstance().flush()
        } catch (_: Exception) {
        }
        binding.webViewInApp.onPause()
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        binding.webViewInApp.onResume()
    }

    override fun onDestroy() {
        try {
            CookieManager.getInstance().flush()
        } catch (_: Exception) {
        }
        binding.webViewInApp.apply {
            stopLoading()
            webChromeClient = null
            destroy()
        }
        super.onDestroy()
    }

    companion object {
        const val EXTRA_URL = "extra_url"
        const val EXTRA_PLATFORM = "extra_platform"
        const val EXTRA_MODE = "extra_mode"
        const val EXTRA_RETRY_CACHE = "extra_retry_cache"
        const val EXTRA_ALLOW_LOCKSCREEN = "extra_allow_lockscreen"

        const val MODE_SIGN_IN = "sign_in"
        const val MODE_PLAYBACK = "playback"

        fun createSignInIntent(
            context: Context,
            platform: MediaPlatform,
            url: String = MediaPlaybackRouter.signInUrlFor(platform),
            retryCache: Boolean = false
        ): Intent {
            return Intent(context, InAppWebActivity::class.java).apply {
                putExtra(EXTRA_URL, url)
                putExtra(EXTRA_PLATFORM, platform.name)
                putExtra(EXTRA_MODE, MODE_SIGN_IN)
                putExtra(EXTRA_RETRY_CACHE, retryCache)
            }
        }

        fun createPlaybackIntent(
            context: Context,
            platform: MediaPlatform,
            url: String,
            allowLockscreen: Boolean = false
        ): Intent {
            return Intent(context, InAppWebActivity::class.java).apply {
                putExtra(EXTRA_URL, url)
                putExtra(EXTRA_PLATFORM, platform.name)
                putExtra(EXTRA_MODE, MODE_PLAYBACK)
                putExtra(EXTRA_ALLOW_LOCKSCREEN, allowLockscreen)
            }
        }
    }
}
