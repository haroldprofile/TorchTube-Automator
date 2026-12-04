package com.torchtube.automator

enum class CacheDownloadPhase {
    IDLE,
    RESOLVING,
    DOWNLOADING,
    CANCELLING,
    COMPLETED,
    CANCELLED,
    FAILED
}

data class CacheDownloadUiState(
    val phase: CacheDownloadPhase = CacheDownloadPhase.IDLE,
    val statusText: String = "",
    val isAnimating: Boolean = false,
    val showRow: Boolean = false,
    val showCancelButton: Boolean = false,
    val isStartButtonEnabled: Boolean = true,
    val requiresSignIn: Boolean = false,
    val signInPlatform: MediaPlatform? = null
)

object CacheDownloadReducer {
    fun initial(): CacheDownloadUiState = CacheDownloadUiState()

    fun onStart(platform: MediaPlatform? = null): CacheDownloadUiState {
        val label = platform?.displayName ?: "media"
        return CacheDownloadUiState(
            phase = CacheDownloadPhase.RESOLVING,
            statusText = "Resolving $label...",
            isAnimating = true,
            showRow = true,
            showCancelButton = true,
            isStartButtonEnabled = false,
            requiresSignIn = false,
            signInPlatform = null
        )
    }

    fun onResolvingItem(
        currentIndex: Int,
        totalCount: Int,
        platform: MediaPlatform? = null
    ): CacheDownloadUiState {
        val text = if (totalCount > 1) {
            "Caching ${currentIndex + 1} / $totalCount..."
        } else {
            "Resolving ${platform?.displayName ?: "media"}..."
        }
        return CacheDownloadUiState(
            phase = CacheDownloadPhase.RESOLVING,
            statusText = text,
            isAnimating = true,
            showRow = true,
            showCancelButton = true,
            isStartButtonEnabled = false,
            requiresSignIn = false,
            signInPlatform = null
        )
    }

    fun onDownloading(
        title: String,
        currentIndex: Int = 0,
        totalCount: Int = 1
    ): CacheDownloadUiState {
        val safeTitle = title.ifBlank { "Track" }
        val text = if (totalCount > 1) {
            "Downloading ${currentIndex + 1}/$totalCount: $safeTitle"
        } else {
            "Downloading: $safeTitle"
        }
        return CacheDownloadUiState(
            phase = CacheDownloadPhase.DOWNLOADING,
            statusText = text,
            isAnimating = true,
            showRow = true,
            showCancelButton = true,
            isStartButtonEnabled = false,
            requiresSignIn = false,
            signInPlatform = null
        )
    }

    fun onCancelling(): CacheDownloadUiState {
        return CacheDownloadUiState(
            phase = CacheDownloadPhase.CANCELLING,
            statusText = "Cancelling download...",
            isAnimating = true,
            showRow = true,
            showCancelButton = false,
            isStartButtonEnabled = false,
            requiresSignIn = false,
            signInPlatform = null
        )
    }

    fun onCompleted(
        addedCount: Int,
        existingCount: Int = 0,
        failedCount: Int = 0,
        firstErrorMessage: String? = null
    ): CacheDownloadUiState {
        val status = when {
            failedCount > 0 ->
                "Cached $addedCount track(s) ($failedCount failed: ${firstErrorMessage ?: "error"})."
            addedCount == 0 && existingCount > 0 ->
                "Already cached in Local Playlist ($existingCount track(s))."
            else ->
                "Cached $addedCount track(s) to Local Playlist."
        }
        return CacheDownloadUiState(
            phase = CacheDownloadPhase.COMPLETED,
            statusText = status,
            isAnimating = false,
            showRow = true,
            showCancelButton = false,
            isStartButtonEnabled = true,
            requiresSignIn = false,
            signInPlatform = null
        )
    }

    fun onCancelled(addedCount: Int): CacheDownloadUiState {
        return CacheDownloadUiState(
            phase = CacheDownloadPhase.CANCELLED,
            statusText = "Cancelled ($addedCount cached).",
            isAnimating = false,
            showRow = true,
            showCancelButton = false,
            isStartButtonEnabled = true,
            requiresSignIn = false,
            signInPlatform = null
        )
    }

    fun onFailed(
        message: String,
        requiresSignIn: Boolean = false,
        signInPlatform: MediaPlatform? = null
    ): CacheDownloadUiState {
        val cleanMessage = message.trim().ifEmpty { "error" }
        val status = if (requiresSignIn) {
            cleanMessage
        } else {
            "Cache failed: $cleanMessage"
        }
        return CacheDownloadUiState(
            phase = CacheDownloadPhase.FAILED,
            statusText = status,
            isAnimating = false,
            showRow = true,
            showCancelButton = false,
            isStartButtonEnabled = true,
            requiresSignIn = requiresSignIn,
            signInPlatform = signInPlatform
        )
    }
}
