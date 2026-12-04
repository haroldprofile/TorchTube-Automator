import Foundation

public enum CacheDownloadPhase: String, Equatable, Sendable {
    case idle = "IDLE"
    case resolving = "RESOLVING"
    case downloading = "DOWNLOADING"
    case cancelling = "CANCELLING"
    case completed = "COMPLETED"
    case cancelled = "CANCELLED"
    case failed = "FAILED"
}

public struct CacheDownloadUiState: Equatable, Sendable {
    public let phase: CacheDownloadPhase
    public let statusText: String
    public let isAnimating: Bool
    public let showRow: Bool
    public let showCancelButton: Bool
    public let isStartButtonEnabled: Bool
    public let requiresSignIn: Bool
    public let signInPlatform: MediaPlatform?

    public init(
        phase: CacheDownloadPhase = .idle,
        statusText: String = "",
        isAnimating: Bool = false,
        showRow: Bool = false,
        showCancelButton: Bool = false,
        isStartButtonEnabled: Bool = true,
        requiresSignIn: Bool = false,
        signInPlatform: MediaPlatform? = nil
    ) {
        self.phase = phase
        self.statusText = statusText
        self.isAnimating = isAnimating
        self.showRow = showRow
        self.showCancelButton = showCancelButton
        self.isStartButtonEnabled = isStartButtonEnabled
        self.requiresSignIn = requiresSignIn
        self.signInPlatform = signInPlatform
    }
}

public enum CacheDownloadReducer {
    public static func initial() -> CacheDownloadUiState {
        CacheDownloadUiState()
    }

    public static func onStart(platform: MediaPlatform? = nil) -> CacheDownloadUiState {
        let label = platform?.displayName ?? "media"
        return CacheDownloadUiState(
            phase: .resolving,
            statusText: "Resolving \(label)...",
            isAnimating: true,
            showRow: true,
            showCancelButton: true,
            isStartButtonEnabled: false,
            requiresSignIn: false,
            signInPlatform: nil
        )
    }

    public static func onResolvingItem(
        currentIndex: Int,
        totalCount: Int,
        platform: MediaPlatform? = nil
    ) -> CacheDownloadUiState {
        let text: String
        if totalCount > 1 {
            text = "Caching \(currentIndex + 1) / \(totalCount)..."
        } else {
            text = "Resolving \(platform?.displayName ?? "media")..."
        }
        return CacheDownloadUiState(
            phase: .resolving,
            statusText: text,
            isAnimating: true,
            showRow: true,
            showCancelButton: true,
            isStartButtonEnabled: false,
            requiresSignIn: false,
            signInPlatform: nil
        )
    }

    public static func onDownloading(
        title: String,
        currentIndex: Int = 0,
        totalCount: Int = 1
    ) -> CacheDownloadUiState {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeTitle = trimmed.isEmpty ? "Track" : title
        let text: String
        if totalCount > 1 {
            text = "Downloading \(currentIndex + 1)/\(totalCount): \(safeTitle)"
        } else {
            text = "Downloading: \(safeTitle)"
        }
        return CacheDownloadUiState(
            phase: .downloading,
            statusText: text,
            isAnimating: true,
            showRow: true,
            showCancelButton: true,
            isStartButtonEnabled: false,
            requiresSignIn: false,
            signInPlatform: nil
        )
    }

    public static func onCancelling() -> CacheDownloadUiState {
        CacheDownloadUiState(
            phase: .cancelling,
            statusText: "Cancelling download...",
            isAnimating: true,
            showRow: true,
            showCancelButton: false,
            isStartButtonEnabled: false,
            requiresSignIn: false,
            signInPlatform: nil
        )
    }

    public static func onCompleted(
        addedCount: Int,
        existingCount: Int = 0,
        failedCount: Int = 0,
        firstErrorMessage: String? = nil
    ) -> CacheDownloadUiState {
        let status: String
        if failedCount > 0 {
            status = "Cached \(addedCount) track(s) (\(failedCount) failed: \(firstErrorMessage ?? "error"))."
        } else if addedCount == 0 && existingCount > 0 {
            status = "Already cached in Local Playlist (\(existingCount) track(s))."
        } else {
            status = "Cached \(addedCount) track(s) to Local Playlist."
        }
        return CacheDownloadUiState(
            phase: .completed,
            statusText: status,
            isAnimating: false,
            showRow: true,
            showCancelButton: false,
            isStartButtonEnabled: true,
            requiresSignIn: false,
            signInPlatform: nil
        )
    }

    public static func onCancelled(addedCount: Int) -> CacheDownloadUiState {
        CacheDownloadUiState(
            phase: .cancelled,
            statusText: "Cancelled (\(addedCount) cached).",
            isAnimating: false,
            showRow: true,
            showCancelButton: false,
            isStartButtonEnabled: true,
            requiresSignIn: false,
            signInPlatform: nil
        )
    }

    public static func onFailed(
        message: String,
        requiresSignIn: Bool = false,
        signInPlatform: MediaPlatform? = nil
    ) -> CacheDownloadUiState {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanMessage = trimmed.isEmpty ? "error" : trimmed
        let status = requiresSignIn ? cleanMessage : "Cache failed: \(cleanMessage)"
        return CacheDownloadUiState(
            phase: .failed,
            statusText: status,
            isAnimating: false,
            showRow: true,
            showCancelButton: false,
            isStartButtonEnabled: true,
            requiresSignIn: requiresSignIn,
            signInPlatform: signInPlatform
        )
    }
}
