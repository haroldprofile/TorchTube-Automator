package com.torchtube.automator

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.util.Log

enum class VoiceAction {
    START,
    STOP,
    VOLUME_UP,
    VOLUME_DOWN,
    TORCH_BRIGHTER,
    TORCH_DIMMER
}

object VoiceCommandParser {
    fun parse(matches: List<String>, startPhrase: String): VoiceAction? {
        val normalizedPhrase = startPhrase.trim().lowercase()
        for (raw in matches) {
            val text = raw.trim().lowercase()
            if (text.isEmpty()) continue
            when {
                text.contains("stop routine") || text.contains("turn off") -> return VoiceAction.STOP
                text.contains("volume up") || text.contains("louder") || text.contains("increase volume") ->
                    return VoiceAction.VOLUME_UP
                text.contains("volume down") || text.contains("quieter") ||
                    text.contains("lower volume") || text.contains("decrease volume") ->
                    return VoiceAction.VOLUME_DOWN
                text.contains("flashlight brighter") || text.contains("torch brighter") ||
                    text.contains("brighter light") || text.contains("increase brightness") ->
                    return VoiceAction.TORCH_BRIGHTER
                text.contains("flashlight dimmer") || text.contains("torch dimmer") ||
                    text.contains("dimmer light") || text.contains("decrease brightness") ->
                    return VoiceAction.TORCH_DIMMER
                normalizedPhrase.isNotEmpty() && text.contains(normalizedPhrase) ->
                    return VoiceAction.START
            }
        }
        return null
    }
}

class VoiceListener(
    private val context: Context,
    private val phraseProvider: () -> String,
    private val onAction: (VoiceAction) -> Unit
) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var recognizer: SpeechRecognizer? = null
    private var active = false
    private var lastTriggerElapsedMs = 0L

    private val restartRunnable = Runnable {
        if (active) startListeningInternal()
    }

    fun start() {
        mainHandler.post {
            if (active) return@post
            if (!SpeechRecognizer.isRecognitionAvailable(context)) {
                Log.w(TAG, "Speech recognition unavailable on this device")
                return@post
            }
            active = true
            ensureRecognizer()
            startListeningInternal()
        }
    }

    fun stop() {
        mainHandler.post {
            active = false
            mainHandler.removeCallbacks(restartRunnable)
            try {
                recognizer?.cancel()
                recognizer?.destroy()
            } catch (_: Exception) {
            }
            recognizer = null
        }
    }

    private fun ensureRecognizer() {
        if (recognizer != null) return
        recognizer = SpeechRecognizer.createSpeechRecognizer(context.applicationContext).apply {
            setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {}
                override fun onEvent(eventType: Int, params: Bundle?) {}

                override fun onError(error: Int) {
                    if (!active) return
                    if (error == SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS) {
                        Log.e(TAG, "Missing RECORD_AUDIO permission for SpeechRecognizer")
                        active = false
                        return
                    }
                    scheduleRestart(ERROR_RESTART_DELAY_MS)
                }

                override fun onPartialResults(partialResults: Bundle?) {
                    handleMatches(partialResults)
                }

                override fun onResults(results: Bundle?) {
                    handleMatches(results)
                    if (active) scheduleRestart(NORMAL_RESTART_DELAY_MS)
                }
            })
        }
    }

    private fun startListeningInternal() {
        if (!active) return
        ensureRecognizer()
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
        }
        try {
            recognizer?.startListening(intent)
        } catch (e: Exception) {
            Log.w(TAG, "startListening failed; retrying", e)
            scheduleRestart(ERROR_RESTART_DELAY_MS)
        }
    }

    private fun scheduleRestart(delayMs: Long) {
        mainHandler.removeCallbacks(restartRunnable)
        mainHandler.postDelayed(restartRunnable, delayMs)
    }

    private fun handleMatches(bundle: Bundle?) {
        val matches = bundle?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION) ?: return
        val action = VoiceCommandParser.parse(matches, phraseProvider()) ?: return
        val now = SystemClock.elapsedRealtime()
        val debounce = when (action) {
            VoiceAction.START, VoiceAction.STOP -> ROUTINE_DEBOUNCE_MS
            else -> ADJUST_DEBOUNCE_MS
        }
        if (now - lastTriggerElapsedMs < debounce) return
        lastTriggerElapsedMs = now
        onAction(action)
    }

    companion object {
        private const val TAG = "VoiceListener"
        private const val NORMAL_RESTART_DELAY_MS = 300L
        private const val ERROR_RESTART_DELAY_MS = 1000L
        private const val ROUTINE_DEBOUNCE_MS = 2000L
        private const val ADJUST_DEBOUNCE_MS = 1200L
    }
}
