import XCTest
@testable import TorchTubeAutomator

final class CacheDownloadStateTests: XCTestCase {

    func testIdleStateIsHiddenAndStopped() {
        let idle = CacheDownloadReducer.initial()
        XCTAssertEqual(.idle, idle.phase)
        XCTAssertFalse(idle.isAnimating)
        XCTAssertFalse(idle.showRow)
        XCTAssertFalse(idle.showCancelButton)
        XCTAssertTrue(idle.isStartButtonEnabled)
        XCTAssertFalse(idle.requiresSignIn)
        XCTAssertNil(idle.signInPlatform)
    }

    func testActiveStatesAnimateAndEnableCancel() {
        let resolving = CacheDownloadReducer.onStart(platform: .tiktok)
        XCTAssertEqual(.resolving, resolving.phase)
        XCTAssertTrue(resolving.isAnimating)
        XCTAssertTrue(resolving.showRow)
        XCTAssertTrue(resolving.showCancelButton)
        XCTAssertFalse(resolving.isStartButtonEnabled)
        XCTAssertTrue(resolving.statusText.contains("TikTok"))

        let resolvingGeneric = CacheDownloadReducer.onStart(platform: nil)
        XCTAssertEqual("Resolving media...", resolvingGeneric.statusText)

        let itemResolving = CacheDownloadReducer.onResolvingItem(currentIndex: 1, totalCount: 5, platform: .youtube)
        XCTAssertTrue(itemResolving.isAnimating)
        XCTAssertEqual("Caching 2 / 5...", itemResolving.statusText)

        let singleItemResolving = CacheDownloadReducer.onResolvingItem(currentIndex: 0, totalCount: 1, platform: .facebook)
        XCTAssertEqual("Resolving Facebook...", singleItemResolving.statusText)

        let downloading = CacheDownloadReducer.onDownloading(title: "My Video", currentIndex: 0, totalCount: 1)
        XCTAssertEqual(.downloading, downloading.phase)
        XCTAssertTrue(downloading.isAnimating)
        XCTAssertTrue(downloading.showCancelButton)
        XCTAssertFalse(downloading.isStartButtonEnabled)
        XCTAssertEqual("Downloading: My Video", downloading.statusText)

        let multiDownloading = CacheDownloadReducer.onDownloading(title: "  ", currentIndex: 2, totalCount: 4)
        XCTAssertEqual("Downloading 3/4: Track", multiDownloading.statusText)
    }

    func testTerminalStatesStopAnimationAndHideCancelButton() {
        let cancelling = CacheDownloadReducer.onCancelling()
        XCTAssertEqual(.cancelling, cancelling.phase)
        XCTAssertTrue(cancelling.isAnimating)
        XCTAssertFalse(cancelling.showCancelButton)
        XCTAssertFalse(cancelling.isStartButtonEnabled)

        let cancelled = CacheDownloadReducer.onCancelled(addedCount: 2)
        XCTAssertEqual(.cancelled, cancelled.phase)
        XCTAssertFalse(cancelled.isAnimating)
        XCTAssertTrue(cancelled.showRow)
        XCTAssertFalse(cancelled.showCancelButton)
        XCTAssertTrue(cancelled.isStartButtonEnabled)
        XCTAssertEqual("Cancelled (2 cached).", cancelled.statusText)

        let completed = CacheDownloadReducer.onCompleted(addedCount: 1)
        XCTAssertEqual(.completed, completed.phase)
        XCTAssertFalse(completed.isAnimating)
        XCTAssertFalse(completed.showCancelButton)
        XCTAssertTrue(completed.isStartButtonEnabled)
        XCTAssertEqual("Cached 1 track(s) to Local Playlist.", completed.statusText)

        let alreadyCached = CacheDownloadReducer.onCompleted(addedCount: 0, existingCount: 3)
        XCTAssertEqual(.completed, alreadyCached.phase)
        XCTAssertEqual("Already cached in Local Playlist (3 track(s)).", alreadyCached.statusText)

        let partialFailure = CacheDownloadReducer.onCompleted(
            addedCount: 2,
            existingCount: 0,
            failedCount: 1,
            firstErrorMessage: "HTTP 403"
        )
        XCTAssertEqual(.completed, partialFailure.phase)
        XCTAssertEqual("Cached 2 track(s) (1 failed: HTTP 403).", partialFailure.statusText)

        let failed = CacheDownloadReducer.onFailed(message: "Network timeout")
        XCTAssertEqual(.failed, failed.phase)
        XCTAssertFalse(failed.isAnimating)
        XCTAssertFalse(failed.showCancelButton)
        XCTAssertTrue(failed.isStartButtonEnabled)
        XCTAssertFalse(failed.requiresSignIn)
        XCTAssertNil(failed.signInPlatform)
        XCTAssertEqual("Cache failed: Network timeout", failed.statusText)

        let blankFailed = CacheDownloadReducer.onFailed(message: "   ")
        XCTAssertEqual("Cache failed: error", blankFailed.statusText)

        let signInFailed = CacheDownloadReducer.onFailed(
            message: "Sign in to Facebook first.",
            requiresSignIn: true,
            signInPlatform: .facebook
        )
        XCTAssertEqual(.failed, signInFailed.phase)
        XCTAssertFalse(signInFailed.isAnimating)
        XCTAssertTrue(signInFailed.requiresSignIn)
        XCTAssertEqual(.facebook, signInFailed.signInPlatform)
        XCTAssertEqual("Sign in to Facebook first.", signInFailed.statusText)
    }
}
