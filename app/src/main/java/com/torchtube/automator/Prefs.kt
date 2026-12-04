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

enum class MediaPlatform(val displayName: String) {
    YOUTUBE("YouTube"),
    SPOTIFY("Spotify"),
    TIKTOK("TikTok"),
    DAILYMOTION("Dailymotion"),
    FACEBOOK("Facebook")
}

enum class PlaylistSource {
    YOUTUBE,
    SPOTIFY,
    TIKTOK,
    DAILYMOTION,
    FACEBOOK,
    LOCAL
}

data class AudioTrack(
    val uri: String,
    val name: String,
    val source: String = ""
)

data class NamedPlaylist(
    val id: String,
    val name: String,
    val tracks: List<AudioTrack> = emptyList()
)

object NamedPlaylistSerializer {
    fun encode(playlists: List<NamedPlaylist>): String {
        val sb = StringBuilder()
        playlists.forEach { pl ->
            val idEnc = URLEncoder.encode(pl.id, "UTF-8")
            val nameEnc = URLEncoder.encode(pl.name, "UTF-8")
            sb.append("P\t").append(idEnc).append('\t').append(nameEnc).append('\n')
            pl.tracks.forEach { track ->
                val u = URLEncoder.encode(track.uri, "UTF-8")
                val n = URLEncoder.encode(track.name, "UTF-8")
                val s = track.source.trim()
                sb.append("T\t").append(u).append('\t').append(n)
                if (s.isNotEmpty()) {
                    sb.append('\t').append(URLEncoder.encode(s, "UTF-8"))
                }
                sb.append('\n')
            }
        }
        return sb.toString().trimEnd('\n')
    }

    fun decode(raw: String): List<NamedPlaylist> {
        if (raw.isBlank()) return emptyList()
        val result = mutableListOf<NamedPlaylist>()
        var currentId: String? = null
        var currentName = ""
        var currentTracks = mutableListOf<AudioTrack>()

        fun flush() {
            val id = currentId ?: return
            result.add(NamedPlaylist(id = id, name = currentName, tracks = currentTracks.toList()))
            currentId = null
            currentName = ""
            currentTracks = mutableListOf()
        }

        raw.lineSequence().forEach { line ->
            if (line.isBlank()) return@forEach
            val parts = line.split("\t")
            when (parts[0]) {
                "P" -> {
                    flush()
                    if (parts.size >= 3 && parts[1].isNotBlank()) {
                        currentId = decodePart(parts[1])
                        currentName = decodePart(parts[2]).ifBlank { "Playlist" }
                    }
                }
                "T" -> {
                    if (currentId != null && parts.size >= 2 && parts[1].isNotBlank()) {
                        val uri = decodePart(parts[1])
                        val name = if (parts.size >= 3) decodePart(parts[2]) else "Local Track"
                        val source = if (parts.size >= 4) decodePart(parts[3]).trim() else ""
                        currentTracks.add(AudioTrack(uri = uri, name = name, source = source))
                    }
                }
            }
        }
        flush()
        return result
    }

    private fun decodePart(raw: String): String = try {
        URLDecoder.decode(raw, "UTF-8")
    } catch (_: Exception) {
        raw
    }
}

object PlaylistSerializer {
    fun encode(tracks: List<AudioTrack>): String {
        return tracks.joinToString("\n") { track ->
            val u = URLEncoder.encode(track.uri, "UTF-8")
            val n = URLEncoder.encode(track.name, "UTF-8")
            val s = track.source.trim()
            if (s.isEmpty()) {
                "$u\t$n"
            } else {
                "$u\t$n\t${URLEncoder.encode(s, "UTF-8")}"
            }
        }
    }

    fun decode(raw: String): List<AudioTrack> {
        if (raw.isBlank()) return emptyList()
        return raw.lineSequence()
            .filter { it.isNotBlank() }
            .mapNotNull { line ->
                val parts = line.split("\t", limit = 3)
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
                val source = if (parts.size > 2 && parts[2].isNotBlank()) {
                    try {
                        URLDecoder.decode(parts[2], "UTF-8").trim()
                    } catch (_: Exception) {
                        parts[2].trim()
                    }
                } else {
                    ""
                }
                AudioTrack(uri = uri, name = name, source = source)
            }
            .toList()
    }
}

object PlaylistSourceResolver {
    fun fromPlatform(platform: MediaPlatform): PlaylistSource = when (platform) {
        MediaPlatform.YOUTUBE -> PlaylistSource.YOUTUBE
        MediaPlatform.SPOTIFY -> PlaylistSource.SPOTIFY
        MediaPlatform.TIKTOK -> PlaylistSource.TIKTOK
        MediaPlatform.DAILYMOTION -> PlaylistSource.DAILYMOTION
        MediaPlatform.FACEBOOK -> PlaylistSource.FACEBOOK
    }

    fun parseSourceTag(raw: String?): PlaylistSource? {
        val normalized = raw?.trim()?.uppercase().orEmpty()
        if (normalized.isEmpty()) return null
        return PlaylistSource.entries.firstOrNull { it.name == normalized }
    }

    fun resolve(track: AudioTrack): PlaylistSource {
        parseSourceTag(track.source)?.let { return it }
        UrlValidator.detectPlatform(track.uri)?.let { return fromPlatform(it) }
        return PlaylistSource.LOCAL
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

    private val tiktokHosts = setOf(
        "tiktok.com",
        "www.tiktok.com",
        "m.tiktok.com",
        "vm.tiktok.com",
        "vt.tiktok.com"
    )

    private val dailymotionHosts = setOf(
        "dailymotion.com",
        "www.dailymotion.com",
        "m.dailymotion.com",
        "geo.dailymotion.com",
        "dai.ly"
    )

    private val facebookHosts = setOf(
        "facebook.com",
        "www.facebook.com",
        "m.facebook.com",
        "mbasic.facebook.com",
        "web.facebook.com",
        "touch.facebook.com",
        "fb.watch",
        "www.fb.watch"
    )

    private val trackingParams = setOf(
        "utm_source",
        "utm_medium",
        "utm_campaign",
        "utm_term",
        "utm_content",
        "fbclid",
        "tt_from",
        "sender_device",
        "is_from_webapp",
        "is_copy_url",
        "_r",
        "si",
        "mibextid"
    )

    fun detectPlatform(raw: String): MediaPlatform? {
        return when {
            isValidYouTubeUrl(raw) -> MediaPlatform.YOUTUBE
            isSpotifyUrl(raw) -> MediaPlatform.SPOTIFY
            isTikTokUrl(raw) -> MediaPlatform.TIKTOK
            isDailymotionUrl(raw) -> MediaPlatform.DAILYMOTION
            isFacebookUrl(raw) -> MediaPlatform.FACEBOOK
            else -> null
        }
    }

    fun isValidMediaUrl(raw: String): Boolean = detectPlatform(raw) != null

    fun normalizeShareUrl(raw: String): String {
        val trimmed = raw.trim()
        if (trimmed.isEmpty() || trimmed.lowercase().startsWith("spotify:")) {
            return trimmed
        }
        val uri = try {
            URI(trimmed)
        } catch (_: Exception) {
            return trimmed
        }
        val scheme = uri.scheme?.lowercase() ?: return trimmed
        if (scheme != "http" && scheme != "https") return trimmed
        val rawQuery = uri.rawQuery
        if (rawQuery.isNullOrBlank()) return trimmed

        val keptPairs = rawQuery.split("&").filter { pair ->
            if (pair.isBlank()) return@filter false
            val key = pair.substringBefore('=').lowercase()
            key !in trackingParams
        }
        val rebuiltQuery = keptPairs.joinToString("&").ifEmpty { null }
        val authority = uri.rawAuthority
        if (authority.isNullOrBlank()) return trimmed
        return buildString {
            append(uri.scheme)
            append("://")
            append(authority)
            append(uri.rawPath.orEmpty())
            if (!rebuiltQuery.isNullOrEmpty()) {
                append('?')
                append(rebuiltQuery)
            }
            if (uri.rawFragment != null) {
                append('#')
                append(uri.rawFragment)
            }
        }
    }

    fun isSpotifyUrl(raw: String): Boolean {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return false
        if (trimmed.lowercase().startsWith("spotify:")) {
            val rest = trimmed.substringAfter(":")
            val segments = rest.split(":")
            return segments.size >= 2 && segments[0].isNotBlank() && segments[1].isNotBlank()
        }
        val uri = parseHttpUri(trimmed) ?: return false
        val host = uri.host?.lowercase() ?: return false
        if (host !in spotifyHosts) return false
        return uri.path.orEmpty().trim('/').isNotEmpty()
    }

    fun isValidYouTubeUrl(raw: String): Boolean {
        val uri = parseHttpUri(raw) ?: return false
        val host = uri.host?.lowercase() ?: return false
        if (host !in allowedHosts) return false

        val path = uri.path.orEmpty()
        val query = uri.query.orEmpty()
        return when (host) {
            "youtu.be" -> path.trim('/').isNotEmpty()
            else -> {
                val hasWatchId = hasNonBlankQueryParam(query, "v")
                val hasPlaylistId = query.split("&").any { it.startsWith("list=") && it.length > 5 }
                val hasPathTarget = path.trim('/').isNotEmpty() && path != "/"
                hasWatchId || hasPlaylistId || hasPathTarget
            }
        }
    }

    private val tiktokNonVideoPaths = setOf(
        "login",
        "signup",
        "explore",
        "about",
        "privacy",
        "terms",
        "settings",
        "search",
        "tag",
        "discover"
    )

    fun isTikTokUrl(raw: String): Boolean {
        val uri = parseHttpUri(raw) ?: return false
        val host = uri.host?.lowercase() ?: return false
        if (host !in tiktokHosts) return false
        val segments = uri.path.orEmpty().split('/').filter { it.isNotBlank() }
        if (segments.isEmpty()) return false
        return when (host) {
            "vm.tiktok.com", "vt.tiktok.com" -> segments[0].isNotBlank()
            else -> {
                val first = segments[0].lowercase()
                if (first in tiktokNonVideoPaths) {
                    false
                } else if (first == "t" || first == "v" || first == "embed") {
                    segments.size >= 2
                } else {
                    true
                }
            }
        }
    }

    fun isDailymotionUrl(raw: String): Boolean {
        val uri = parseHttpUri(raw) ?: return false
        val host = uri.host?.lowercase() ?: return false
        if (host !in dailymotionHosts) return false
        val segments = uri.path.orEmpty().split('/').filter { it.isNotBlank() }
        if (segments.isEmpty()) return false
        return when {
            host == "dai.ly" -> segments[0].isNotBlank()
            segments[0] == "video" -> segments.size >= 2
            segments[0] == "embed" -> segments.size >= 3 && segments[1] == "video"
            segments[0] == "playlist" -> segments.size >= 2
            else -> segments.size >= 2
        }
    }

    fun isFacebookUrl(raw: String): Boolean {
        val uri = parseHttpUri(raw) ?: return false
        val host = uri.host?.lowercase() ?: return false
        if (host !in facebookHosts) return false
        val segments = uri.path.orEmpty().split('/').filter { it.isNotBlank() }
        val query = uri.query.orEmpty()

        if (host == "fb.watch" || host == "www.fb.watch") {
            return segments.isNotEmpty()
        }

        val firstSeg = segments.firstOrNull()?.lowercase().orEmpty()
        if (firstSeg in setOf("login", "login.php", "help", "checkpoint", "share.php")) {
            return false
        }

        if (hasNonBlankQueryParam(query, "v") || hasNonBlankQueryParam(query, "story_fbid")) {
            return true
        }

        if (segments.isEmpty()) return false
        return when (firstSeg) {
            "watch", "reel", "reels", "videos" -> segments.size >= 2
            "share" -> {
                if (segments.size < 2) {
                    false
                } else {
                    val sub = segments[1].lowercase()
                    if (sub == "r" || sub == "v" || sub == "p") {
                        segments.size >= 3
                    } else {
                        true
                    }
                }
            }
            else -> {
                val mediaMarkerIdx = segments.indexOfFirst {
                    it.equals("videos", ignoreCase = true) ||
                        it.equals("reel", ignoreCase = true) ||
                        it.equals("posts", ignoreCase = true) ||
                        it.equals("live", ignoreCase = true)
                }
                mediaMarkerIdx >= 0 && mediaMarkerIdx < segments.lastIndex
            }
        }
    }

    private fun parseHttpUri(raw: String): URI? {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return null
        val uri = try {
            URI(trimmed)
        } catch (_: Exception) {
            return null
        }
        val scheme = uri.scheme?.lowercase() ?: return null
        if (scheme != "http" && scheme != "https") return null
        return uri
    }

    private fun hasNonBlankQueryParam(query: String, key: String): Boolean {
        if (query.isBlank()) return false
        val prefix = "$key="
        return query.split("&").any { part ->
            part.startsWith(prefix) && part.length > prefix.length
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

    var namedPlaylists: List<NamedPlaylist>
        get() {
            val raw = prefs.getString(KEY_NAMED_PLAYLISTS, null)
            if (raw != null) {
                val decoded = NamedPlaylistSerializer.decode(raw)
                if (decoded.isNotEmpty()) return decoded
            }
            val legacyTracks = loadLegacyPlaylistTracks()
            val migrated = listOf(
                NamedPlaylist(
                    id = DEFAULT_PLAYLIST_ID,
                    name = DEFAULT_PLAYLIST_NAME,
                    tracks = legacyTracks
                )
            )
            prefs.edit()
                .putString(KEY_NAMED_PLAYLISTS, NamedPlaylistSerializer.encode(migrated))
                .putString(KEY_ACTIVE_PLAYLIST_ID, DEFAULT_PLAYLIST_ID)
                .apply()
            return migrated
        }
        set(value) {
            val safe = value.ifEmpty {
                listOf(NamedPlaylist(DEFAULT_PLAYLIST_ID, DEFAULT_PLAYLIST_NAME, emptyList()))
            }
            val active = safe.firstOrNull { it.id == activePlaylistId } ?: safe.first()
            prefs.edit()
                .putString(KEY_NAMED_PLAYLISTS, NamedPlaylistSerializer.encode(safe))
                .putString(KEY_ACTIVE_PLAYLIST_ID, active.id)
                .putString(KEY_LOCAL_PLAYLIST, PlaylistSerializer.encode(active.tracks))
                .apply()
        }

    var activePlaylistId: String
        get() = prefs.getString(KEY_ACTIVE_PLAYLIST_ID, DEFAULT_PLAYLIST_ID)
            ?.takeIf { it.isNotBlank() } ?: DEFAULT_PLAYLIST_ID
        set(value) {
            val id = value.trim().ifEmpty { DEFAULT_PLAYLIST_ID }
            val active = namedPlaylists.firstOrNull { it.id == id } ?: namedPlaylists.first()
            prefs.edit()
                .putString(KEY_ACTIVE_PLAYLIST_ID, active.id)
                .putString(KEY_LOCAL_PLAYLIST, PlaylistSerializer.encode(active.tracks))
                .apply()
        }

    fun getActivePlaylist(): NamedPlaylist {
        val all = namedPlaylists
        return all.firstOrNull { it.id == activePlaylistId } ?: all.first()
    }

    fun createPlaylist(name: String): NamedPlaylist {
        val clean = name.trim().ifEmpty { "Playlist ${namedPlaylists.size + 1}" }
        val id = "pl_${System.currentTimeMillis()}_${namedPlaylists.size}"
        val created = NamedPlaylist(id = id, name = clean, tracks = emptyList())
        val updated = namedPlaylists + created
        prefs.edit()
            .putString(KEY_NAMED_PLAYLISTS, NamedPlaylistSerializer.encode(updated))
            .putString(KEY_ACTIVE_PLAYLIST_ID, created.id)
            .putString(KEY_LOCAL_PLAYLIST, "")
            .apply()
        return created
    }

    fun renamePlaylist(id: String, newName: String) {
        val clean = newName.trim()
        if (clean.isEmpty()) return
        val updated = namedPlaylists.map { pl ->
            if (pl.id == id) pl.copy(name = clean) else pl
        }
        namedPlaylists = updated
    }

    fun deletePlaylist(id: String): List<AudioTrack> {
        val all = namedPlaylists
        val target = all.firstOrNull { it.id == id } ?: return emptyList()
        val remaining = all.filterNot { it.id == id }
        val finalLists = remaining.ifEmpty {
            listOf(NamedPlaylist(DEFAULT_PLAYLIST_ID, DEFAULT_PLAYLIST_NAME, emptyList()))
        }
        val remainingUris = finalLists.flatMap { it.tracks }.map { it.uri }.toSet()
        val orphanTracks = target.tracks.filter { it.uri !in remainingUris }
        val nextActive = if (activePlaylistId == id) finalLists.first().id else activePlaylistId
        prefs.edit()
            .putString(KEY_NAMED_PLAYLISTS, NamedPlaylistSerializer.encode(finalLists))
            .putString(KEY_ACTIVE_PLAYLIST_ID, nextActive)
            .putString(
                KEY_LOCAL_PLAYLIST,
                PlaylistSerializer.encode(finalLists.firstOrNull { it.id == nextActive }?.tracks.orEmpty())
            )
            .apply()
        return orphanTracks
    }

    fun isTrackReferencedInOtherPlaylist(uri: String, excludePlaylistId: String): Boolean {
        return namedPlaylists.any { pl ->
            pl.id != excludePlaylistId && pl.tracks.any { it.uri == uri }
        }
    }

    fun moveTrackInActivePlaylist(fromIndex: Int, toIndex: Int): Boolean {
        val tracks = localPlaylist.toMutableList()
        if (fromIndex !in tracks.indices || toIndex !in tracks.indices || fromIndex == toIndex) {
            return false
        }
        val moved = tracks.removeAt(fromIndex)
        tracks.add(toIndex, moved)
        localPlaylist = tracks
        return true
    }

    private fun loadLegacyPlaylistTracks(): List<AudioTrack> {
        val raw = prefs.getString(KEY_LOCAL_PLAYLIST, null)
        if (raw != null) {
            return PlaylistSerializer.decode(raw)
        }
        val legacyUri = localAudioUri
        if (legacyUri.isNotBlank()) {
            return listOf(
                AudioTrack(
                    uri = legacyUri,
                    name = localAudioName.ifBlank { "Local Audio" },
                    source = PlaylistSource.LOCAL.name
                )
            )
        }
        return emptyList()
    }

    var localPlaylist: List<AudioTrack>
        get() = getActivePlaylist().tracks
        set(value) {
            val all = namedPlaylists
            val activeId = getActivePlaylist().id
            val updated = all.map { pl ->
                if (pl.id == activeId) pl.copy(tracks = value) else pl
            }
            prefs.edit()
                .putString(KEY_NAMED_PLAYLISTS, NamedPlaylistSerializer.encode(updated))
                .putString(KEY_ACTIVE_PLAYLIST_ID, activeId)
                .putString(KEY_LOCAL_PLAYLIST, PlaylistSerializer.encode(value))
                .apply()
        }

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
        const val DEFAULT_PLAYLIST_ID = "default"
        const val DEFAULT_PLAYLIST_NAME = "Default"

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
        private const val KEY_NAMED_PLAYLISTS = "named_playlists"
        private const val KEY_ACTIVE_PLAYLIST_ID = "active_playlist_id"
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
