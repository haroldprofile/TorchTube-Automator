package com.torchtube.automator

import android.content.Context
import android.content.SharedPreferences
import java.net.URI
import java.net.URLDecoder
import java.net.URLEncoder
import java.util.Calendar

enum class ListenerMode {
    CLAP,
    VOICE
}

enum class RoutineActionMode(val includesTorch: Boolean, val includesMedia: Boolean) {
    BOTH(includesTorch = true, includesMedia = true),
    MEDIA_ONLY(includesTorch = false, includesMedia = true),
    FLASHLIGHT_ONLY(includesTorch = true, includesMedia = false)
}

enum class AppThemeMode {
    DARK,
    LIGHT,
    PINK
}

data class AudioTrack(val uri: String, val name: String)

object PlaylistSerializer {
    fun encode(tracks: List<AudioTrack>): String {
        return tracks.joinToString("\n") { track ->
            val u = URLEncoder.encode(track.uri, "UTF-8")
            val n = URLEncoder.encode(track.name, "UTF-8")
            "$u\t$n"
        }
    }

    fun decode(raw: String): List<AudioTrack> {
        if (raw.isBlank()) return emptyList()
        return raw.lineSequence()
            .filter { it.isNotBlank() }
            .mapNotNull { line ->
                val parts = line.split("\t", limit = 2)
                if (parts.isEmpty() || parts[0].isBlank()) return@mapNotNull null
                val uri = try {
                    URLDecoder.decode(parts[0], "UTF-8")
                } catch (_: Exception) {
                    parts[0]
                }
                val name = if (parts.size > 1) {
                    try {
                        URLDecoder.decode(parts[1], "UTF-8")
                    } catch (_: Exception) {
                        parts[1]
                    }
                } else {
                    "Local Track"
                }
                AudioTrack(uri = uri, name = name)
            }
            .toList()
    }
}

object UrlValidator {
    private val allowedHosts = setOf(
        "youtube.com",
        "www.youtube.com",
        "m.youtube.com",
        "music.youtube.com",
        "youtu.be"
    )

    private val spotifyHosts = setOf(
        "open.spotify.com",
        "play.spotify.com",
        "spotify.link"
    )

    fun isValidMediaUrl(raw: String): Boolean = isValidYouTubeUrl(raw) || isSpotifyUrl(raw)

    fun isSpotifyUrl(raw: String): Boolean {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return false
        if (trimmed.lowercase().startsWith("spotify:")) {
            val rest = trimmed.substringAfter(":")
            val segments = rest.split(":")
            return segments.size >= 2 && segments[0].isNotBlank() && segments[1].isNotBlank()
        }
        val uri = try {
            URI(trimmed)
        } catch (_: Exception) {
            return false
        }
        val scheme = uri.scheme?.lowercase() ?: return false
        if (scheme != "http" && scheme != "https") return false
        val host = uri.host?.lowercase() ?: return false
        if (host !in spotifyHosts) return false
        return uri.path.orEmpty().trim('/').isNotEmpty()
    }

    fun isValidYouTubeUrl(raw: String): Boolean {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return false
        val uri = try {
            URI(trimmed)
        } catch (_: Exception) {
            return false
        }
        val scheme = uri.scheme?.lowercase() ?: return false
        if (scheme != "http" && scheme != "https") return false
        val host = uri.host?.lowercase() ?: return false
        if (host !in allowedHosts) return false

        val path = uri.path.orEmpty()
        val query = uri.query.orEmpty()
        return when (host) {
            "youtu.be" -> path.trim('/').isNotEmpty()
            else -> {
                val hasWatchId = query.split("&").any { it.startsWith("v=") && it.length > 2 }
                val hasPlaylistId = query.split("&").any { it.startsWith("list=") && it.length > 5 }
                val hasPathTarget = path.trim('/').isNotEmpty() && path != "/"
                hasWatchId || hasPlaylistId || hasPathTarget
            }
        }
    }
}

class Prefs(context: Context) {
    private val prefs: SharedPreferences =
        context.applicationContext.getSharedPreferences("torchtube_prefs", Context.MODE_PRIVATE)

    var youtubeUrl: String
        get() = prefs.getString(KEY_YOUTUBE_URL, DEFAULT_URL) ?: DEFAULT_URL
        set(value) = prefs.edit().putString(KEY_YOUTUBE_URL, value.trim()).apply()

    var startEnabled: Boolean
        get() = prefs.getBoolean(KEY_START_ENABLED, false)
        set(value) = prefs.edit().putBoolean(KEY_START_ENABLED, value).apply()

    var startHour: Int
        get() = prefs.getInt(KEY_START_HOUR, 7)
        set(value) = prefs.edit().putInt(KEY_START_HOUR, value.coerceIn(0, 23)).apply()

    var startMinute: Int
        get() = prefs.getInt(KEY_START_MINUTE, 0)
        set(value) = prefs.edit().putInt(KEY_START_MINUTE, value.coerceIn(0, 59)).apply()

    var stopEnabled: Boolean
        get() = prefs.getBoolean(KEY_STOP_ENABLED, false)
        set(value) = prefs.edit().putBoolean(KEY_STOP_ENABLED, value).apply()

    var stopHour: Int
        get() = prefs.getInt(KEY_STOP_HOUR, 7)
        set(value) = prefs.edit().putInt(KEY_STOP_HOUR, value.coerceIn(0, 23)).apply()

    var stopMinute: Int
        get() = prefs.getInt(KEY_STOP_MINUTE, 30)
        set(value) = prefs.edit().putInt(KEY_STOP_MINUTE, value.coerceIn(0, 59)).apply()

    var repeatDays: Set<Int>
        get() = prefs.getStringSet(KEY_REPEAT_DAYS, emptySet())
            ?.mapNotNull { it.toIntOrNull() }
            ?.filter { it in Calendar.SUNDAY..Calendar.SATURDAY }
            ?.toSet()
            ?: emptySet()
        set(value) = prefs.edit()
            .putStringSet(KEY_REPEAT_DAYS, value.map { it.toString() }.toSet())
            .apply()

    var listenerEnabled: Boolean
        get() = prefs.getBoolean(KEY_LISTENER_ENABLED, false)
        set(value) = prefs.edit().putBoolean(KEY_LISTENER_ENABLED, value).apply()

    var listenerMode: ListenerMode
        get() {
            val raw = prefs.getString(KEY_LISTENER_MODE, ListenerMode.CLAP.name)
            return ListenerMode.entries.firstOrNull { it.name == raw } ?: ListenerMode.CLAP
        }
        set(value) = prefs.edit().putString(KEY_LISTENER_MODE, value.name).apply()

    var clapSensitivity: Int
        get() = prefs.getInt(KEY_CLAP_SENSITIVITY, 60).coerceIn(1, 100)
        set(value) = prefs.edit().putInt(KEY_CLAP_SENSITIVITY, value.coerceIn(1, 100)).apply()

    var voicePhrase: String
        get() = prefs.getString(KEY_VOICE_PHRASE, DEFAULT_VOICE_PHRASE)
            ?.takeIf { it.isNotBlank() } ?: DEFAULT_VOICE_PHRASE
        set(value) = prefs.edit()
            .putString(KEY_VOICE_PHRASE, value.trim().ifEmpty { DEFAULT_VOICE_PHRASE })
            .apply()

    var localAudioUri: String
        get() = prefs.getString(KEY_LOCAL_AUDIO_URI, "") ?: ""
        set(value) = prefs.edit().putString(KEY_LOCAL_AUDIO_URI, value.trim()).apply()

    var localAudioName: String
        get() = prefs.getString(KEY_LOCAL_AUDIO_NAME, "") ?: ""
        set(value) = prefs.edit().putString(KEY_LOCAL_AUDIO_NAME, value.trim()).apply()

    var localPlaylist: List<AudioTrack>
        get() {
            val raw = prefs.getString(KEY_LOCAL_PLAYLIST, null)
            if (raw != null) {
                return PlaylistSerializer.decode(raw)
            }
            val legacyUri = localAudioUri
            if (legacyUri.isNotBlank()) {
                val migrated = listOf(AudioTrack(legacyUri, localAudioName.ifBlank { "Local Audio" }))
                localPlaylist = migrated
                return migrated
            }
            return emptyList()
        }
        set(value) = prefs.edit().putString(KEY_LOCAL_PLAYLIST, PlaylistSerializer.encode(value)).apply()

    var loopPlaylist: Boolean
        get() = prefs.getBoolean(KEY_LOOP_PLAYLIST, true)
        set(value) = prefs.edit().putBoolean(KEY_LOOP_PLAYLIST, value).apply()

    var shufflePlaylist: Boolean
        get() = prefs.getBoolean(KEY_SHUFFLE_PLAYLIST, false)
        set(value) = prefs.edit().putBoolean(KEY_SHUFFLE_PLAYLIST, value).apply()

    var alwaysUseLocalMusic: Boolean
        get() = prefs.getBoolean(KEY_ALWAYS_LOCAL_MUSIC, false)
        set(value) = prefs.edit().putBoolean(KEY_ALWAYS_LOCAL_MUSIC, value).apply()

    var preferredMusicPackage: String
        get() = prefs.getString(KEY_PREFERRED_MUSIC_PACKAGE, "") ?: ""
        set(value) = prefs.edit().putString(KEY_PREFERRED_MUSIC_PACKAGE, value.trim()).apply()

    var routineActionMode: RoutineActionMode
        get() {
            val raw = prefs.getString(KEY_ROUTINE_ACTION_MODE, RoutineActionMode.BOTH.name)
            return RoutineActionMode.entries.firstOrNull { it.name == raw } ?: RoutineActionMode.BOTH
        }
        set(value) = prefs.edit().putString(KEY_ROUTINE_ACTION_MODE, value.name).apply()

    var targetVolumePercent: Int
        get() = prefs.getInt(KEY_TARGET_VOLUME_PERCENT, 70).coerceIn(0, 100)
        set(value) = prefs.edit().putInt(KEY_TARGET_VOLUME_PERCENT, value.coerceIn(0, 100)).apply()

    var applyVolumeOnStart: Boolean
        get() = prefs.getBoolean(KEY_APPLY_VOLUME_ON_START, false)
        set(value) = prefs.edit().putBoolean(KEY_APPLY_VOLUME_ON_START, value).apply()

    var remoteHostEnabled: Boolean
        get() = prefs.getBoolean(KEY_REMOTE_HOST_ENABLED, false)
        set(value) = prefs.edit().putBoolean(KEY_REMOTE_HOST_ENABLED, value).apply()

    var remotePin: String
        get() = prefs.getString(KEY_REMOTE_PIN, DEFAULT_REMOTE_PIN)
            ?.takeIf { it.isNotBlank() } ?: DEFAULT_REMOTE_PIN
        set(value) = prefs.edit()
            .putString(KEY_REMOTE_PIN, value.trim().ifEmpty { DEFAULT_REMOTE_PIN })
            .apply()

    var remoteTargetIp: String
        get() = prefs.getString(KEY_REMOTE_TARGET_IP, "") ?: ""
        set(value) = prefs.edit().putString(KEY_REMOTE_TARGET_IP, value.trim()).apply()

    var remoteTargetPin: String
        get() = prefs.getString(KEY_REMOTE_TARGET_PIN, DEFAULT_REMOTE_PIN)
            ?.takeIf { it.isNotBlank() } ?: DEFAULT_REMOTE_PIN
        set(value) = prefs.edit()
            .putString(KEY_REMOTE_TARGET_PIN, value.trim().ifEmpty { DEFAULT_REMOTE_PIN })
            .apply()

    var remoteUseBluetooth: Boolean
        get() = prefs.getBoolean(KEY_REMOTE_USE_BT, false)
        set(value) = prefs.edit().putBoolean(KEY_REMOTE_USE_BT, value).apply()

    var remoteBtAddress: String
        get() = prefs.getString(KEY_REMOTE_BT_ADDRESS, "") ?: ""
        set(value) = prefs.edit().putString(KEY_REMOTE_BT_ADDRESS, value.trim()).apply()

    var youtubeAudioOnlyMode: Boolean
        get() = prefs.getBoolean(KEY_YOUTUBE_AUDIO_ONLY, false)
        set(value) = prefs.edit().putBoolean(KEY_YOUTUBE_AUDIO_ONLY, value).apply()

    var lastUpdateCheckMs: Long
        get() = prefs.getLong(KEY_LAST_UPDATE_CHECK_MS, 0L)
        set(value) = prefs.edit().putLong(KEY_LAST_UPDATE_CHECK_MS, value).apply()

    var themeMode: AppThemeMode
        get() {
            val raw = prefs.getString(KEY_THEME_MODE, AppThemeMode.DARK.name)
            return AppThemeMode.entries.firstOrNull { it.name == raw } ?: AppThemeMode.DARK
        }
        set(value) = prefs.edit().putString(KEY_THEME_MODE, value.name).apply()

    companion object {
        const val DEFAULT_URL = "https://www.youtube.com/watch?v=jfKfPfyJRdk"
        const val DEFAULT_VOICE_PHRASE = "lights and video"
        const val DEFAULT_REMOTE_PIN = "1234"

        private const val KEY_YOUTUBE_URL = "youtube_url"
        private const val KEY_START_ENABLED = "start_enabled"
        private const val KEY_START_HOUR = "start_hour"
        private const val KEY_START_MINUTE = "start_minute"
        private const val KEY_STOP_ENABLED = "stop_enabled"
        private const val KEY_STOP_HOUR = "stop_hour"
        private const val KEY_STOP_MINUTE = "stop_minute"
        private const val KEY_REPEAT_DAYS = "repeat_days"
        private const val KEY_LISTENER_ENABLED = "listener_enabled"
        private const val KEY_LISTENER_MODE = "listener_mode"
        private const val KEY_CLAP_SENSITIVITY = "clap_sensitivity"
        private const val KEY_VOICE_PHRASE = "voice_phrase"
        private const val KEY_LOCAL_AUDIO_URI = "local_audio_uri"
        private const val KEY_LOCAL_AUDIO_NAME = "local_audio_name"
        private const val KEY_LOCAL_PLAYLIST = "local_playlist"
        private const val KEY_LOOP_PLAYLIST = "loop_playlist"
        private const val KEY_SHUFFLE_PLAYLIST = "shuffle_playlist"
        private const val KEY_ALWAYS_LOCAL_MUSIC = "always_local_music"
        private const val KEY_PREFERRED_MUSIC_PACKAGE = "preferred_music_package"
        private const val KEY_ROUTINE_ACTION_MODE = "routine_action_mode"
        private const val KEY_TARGET_VOLUME_PERCENT = "target_volume_percent"
        private const val KEY_APPLY_VOLUME_ON_START = "apply_volume_on_start"
        private const val KEY_REMOTE_HOST_ENABLED = "remote_host_enabled"
        private const val KEY_REMOTE_PIN = "remote_pin"
        private const val KEY_REMOTE_TARGET_IP = "remote_target_ip"
        private const val KEY_REMOTE_TARGET_PIN = "remote_target_pin"
        private const val KEY_REMOTE_USE_BT = "remote_use_bt"
        private const val KEY_REMOTE_BT_ADDRESS = "remote_bt_address"
        private const val KEY_YOUTUBE_AUDIO_ONLY = "youtube_audio_only"
        private const val KEY_LAST_UPDATE_CHECK_MS = "last_update_check_ms"
        private const val KEY_THEME_MODE = "theme_mode"
    }
}
