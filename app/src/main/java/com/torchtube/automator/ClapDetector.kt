package com.torchtube.automator

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.util.Log
import kotlin.math.pow
import kotlin.math.sqrt

class ClapStateMachine(
    initialSensitivity: Int,
    private val onTripleClap: () -> Unit
) {
    @Volatile
    var threshold: Double = sensitivityToThreshold(initialSensitivity)
        private set

    private val clapTimestamps = ArrayDeque<Long>()
    private var inSpike = false
    private var spikeStartMs = 0L
    private var spikeInvalidated = false
    private var cooldownUntilMs = 0L

    fun updateSensitivity(sensitivity: Int) {
        threshold = sensitivityToThreshold(sensitivity)
    }

    fun onFrame(rms: Double, timestampMs: Long): Boolean {
        if (timestampMs < cooldownUntilMs) {
            inSpike = false
            spikeInvalidated = false
            return false
        }

        val onThresh = threshold
        val offThresh = onThresh * HYSTERESIS_RATIO

        if (!inSpike) {
            if (rms >= onThresh) {
                inSpike = true
                spikeStartMs = timestampMs
                spikeInvalidated = false
            }
            return false
        }

        if (rms >= offThresh) {
            if (timestampMs - spikeStartMs >= MAX_SPIKE_DURATION_MS) {
                spikeInvalidated = true
            }
            return false
        }

        val duration = timestampMs - spikeStartMs
        inSpike = false
        if (spikeInvalidated || duration >= MAX_SPIKE_DURATION_MS) {
            return false
        }

        return registerClap(timestampMs)
    }

    private fun registerClap(timestampMs: Long): Boolean {
        val last = clapTimestamps.lastOrNull()
        if (last != null) {
            val dt = timestampMs - last
            if (dt < MIN_CLAP_INTERVAL_MS) {
                return false
            }
            if (dt > MAX_CLAP_INTERVAL_MS) {
                clapTimestamps.clear()
            }
        }

        clapTimestamps.addLast(timestampMs)
        while (clapTimestamps.isNotEmpty() && timestampMs - clapTimestamps.first() > TOTAL_WINDOW_MS) {
            clapTimestamps.removeFirst()
        }

        if (clapTimestamps.size >= REQUIRED_CLAPS) {
            clapTimestamps.clear()
            cooldownUntilMs = timestampMs + COOLDOWN_MS
            onTripleClap()
            return true
        }
        return false
    }

    companion object {
        const val MAX_SPIKE_DURATION_MS = 120L
        const val MIN_CLAP_INTERVAL_MS = 200L
        const val MAX_CLAP_INTERVAL_MS = 900L
        const val TOTAL_WINDOW_MS = 2500L
        const val COOLDOWN_MS = 2000L
        const val REQUIRED_CLAPS = 3
        private const val HYSTERESIS_RATIO = 0.65

        fun sensitivityToThreshold(sensitivity: Int): Double {
            val clamped = sensitivity.coerceIn(1, 100)
            val fraction = (clamped - 1) / 99.0
            return 14_000.0 * (700.0 / 14_000.0).pow(fraction)
        }
    }
}

class ClapDetector(
    private val sensitivityProvider: () -> Int,
    private val onTripleClap: () -> Unit
) {
    @Volatile
    private var running = false
    private var workerThread: Thread? = null

    @SuppressLint("MissingPermission")
    fun start() {
        if (running) return
        running = true
        workerThread = Thread({
            val frameSize = SAMPLE_RATE * FRAME_MS / 1000 // 320 samples (20ms)
            val minBufBytes = AudioRecord.getMinBufferSize(
                SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT
            ).coerceAtLeast(frameSize * 4)

            val audioRecord = try {
                AudioRecord(
                    MediaRecorder.AudioSource.MIC,
                    SAMPLE_RATE,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    minBufBytes
                )
            } catch (e: Exception) {
                Log.e(TAG, "Failed to create AudioRecord", e)
                running = false
                return@Thread
            }

            if (audioRecord.state != AudioRecord.STATE_INITIALIZED) {
                Log.e(TAG, "AudioRecord not initialized")
                audioRecord.release()
                running = false
                return@Thread
            }

            val stateMachine = ClapStateMachine(sensitivityProvider(), onTripleClap)
            val buffer = ShortArray(frameSize)
            var simTimeMs = 0L

            try {
                audioRecord.startRecording()
                while (running && !Thread.currentThread().isInterrupted) {
                    val read = audioRecord.read(buffer, 0, frameSize)
                    if (read > 0) {
                        var sumSq = 0.0
                        for (i in 0 until read) {
                            val sample = buffer[i].toDouble()
                            sumSq += sample * sample
                        }
                        val rms = sqrt(sumSq / read)
                        stateMachine.updateSensitivity(sensitivityProvider())
                        val frameDurationMs = (read * 1000L) / SAMPLE_RATE
                        simTimeMs += frameDurationMs.coerceAtLeast(1L)
                        stateMachine.onFrame(rms, simTimeMs)
                    }
                }
            } catch (e: Exception) {
                Log.w(TAG, "AudioRecord loop stopped", e)
            } finally {
                try {
                    if (audioRecord.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                        audioRecord.stop()
                    }
                } catch (_: Exception) {
                }
                audioRecord.release()
                running = false
            }
        }, "TorchTube-ClapDetector").apply { start() }
    }

    fun stop() {
        running = false
        workerThread?.interrupt()
        try {
            workerThread?.join(500L)
        } catch (_: InterruptedException) {
        }
        workerThread = null
    }

    companion object {
        private const val TAG = "ClapDetector"
        private const val SAMPLE_RATE = 16_000
        private const val FRAME_MS = 20
    }
}
