import XCTest
@testable import TorchTubeAutomator

final class MediaPlaybackRouterTests: XCTestCase {

    func testDecidesPlaybackRouteAcrossPlatformsAndModes() {
        XCTAssertEqual(
            .youtubeAudio,
            MediaPlaybackRouter.decidePlaybackRoute(
                platform: .youtube,
                audioOnlyMode: true,
                hasSessionCookie: false,
                hasInstalledApp: true
            )
        )
        XCTAssertEqual(
            .externalApp,
            MediaPlaybackRouter.decidePlaybackRoute(
                platform: .youtube,
                audioOnlyMode: false,
                hasSessionCookie: false,
                hasInstalledApp: false
            )
        )
        XCTAssertEqual(
            .externalApp,
            MediaPlaybackRouter.decidePlaybackRoute(
                platform: .spotify,
                audioOnlyMode: true,
                hasSessionCookie: true,
                hasInstalledApp: false
            )
        )
        XCTAssertEqual(
            .externalApp,
            MediaPlaybackRouter.decidePlaybackRoute(
                platform: .tiktok,
                audioOnlyMode: false,
                hasSessionCookie: false,
                hasInstalledApp: true
            )
        )
        XCTAssertEqual(
            .inAppWeb,
            MediaPlaybackRouter.decidePlaybackRoute(
                platform: .tiktok,
                audioOnlyMode: false,
                hasSessionCookie: true,
                hasInstalledApp: true
            )
        )
        XCTAssertEqual(
            .inAppWeb,
            MediaPlaybackRouter.decidePlaybackRoute(
                platform: .dailymotion,
                audioOnlyMode: false,
                hasSessionCookie: false,
                hasInstalledApp: false
            )
        )
        XCTAssertEqual(
            .socialAudio,
            MediaPlaybackRouter.decidePlaybackRoute(
                platform: .facebook,
                audioOnlyMode: true,
                hasSessionCookie: true,
                hasInstalledApp: false
            )
        )
    }

    func testPlansRouteWithNormalizedUrlAndAppSchemes() {
        let fbRoute = MediaPlaybackRouter.planRoute(
            rawUrl: "https://www.facebook.com/watch/?v=998877&fbclid=tracking123",
            audioOnlyMode: false,
            hasSessionCookie: false,
            isAppInstalled: { $0.scheme == "fb" }
        )
        XCTAssertNotNil(fbRoute)
        XCTAssertEqual(.facebook, fbRoute?.platform)
        XCTAssertEqual(.externalApp, fbRoute?.type)
        XCTAssertEqual("https://www.facebook.com/watch/?v=998877", fbRoute?.normalizedUrl)
        XCTAssertTrue(fbRoute?.appSchemeUrls.contains(where: { $0.absoluteString == "fb://video/998877" }) == true)

        let localRoute = MediaPlaybackRouter.planRoute(
            rawUrl: "https://vimeo.com/123456",
            preferLocalPlaylist: true,
            hasLocalPlaylist: true
        )
        XCTAssertEqual(.localPlaylist, localRoute?.type)

        XCTAssertNil(MediaPlaybackRouter.planRoute(rawUrl: "https://vimeo.com/123456"))
    }

    func testAppSchemeUrlsAndWebFallbacksForAllPlatforms() {
        let ytSchemes = MediaPlaybackRouter.appSchemeUrls(for: .youtube, normalizedUrl: "https://youtu.be/jfKfPfyJRdk")
        XCTAssertTrue(ytSchemes.contains(where: { $0.absoluteString == "youtube://watch?v=jfKfPfyJRdk" }))

        let spSchemes = MediaPlaybackRouter.appSchemeUrls(for: .spotify, normalizedUrl: "spotify:playlist:37i9dQZF1DXcBWIGoYBM5M")
        XCTAssertTrue(spSchemes.contains(where: { $0.absoluteString == "spotify:playlist:37i9dQZF1DXcBWIGoYBM5M" }))
        XCTAssertEqual(
            URL(string: "https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M"),
            MediaPlaybackRouter.webFallbackUrl(for: .spotify, normalizedUrl: "spotify:playlist:37i9dQZF1DXcBWIGoYBM5M")
        )

        let ttSchemes = MediaPlaybackRouter.appSchemeUrls(for: .tiktok, normalizedUrl: "https://www.tiktok.com/@creator/video/71234567890")
        XCTAssertTrue(ttSchemes.contains(where: { $0.absoluteString == "snssdk1233://aweme/detail/71234567890" }))
        XCTAssertTrue(ttSchemes.contains(where: { $0.absoluteString == "tiktok://video/71234567890" }))

        let dmSchemes = MediaPlaybackRouter.appSchemeUrls(for: .dailymotion, normalizedUrl: "https://www.dailymotion.com/video/x8abcde_demo")
        XCTAssertTrue(dmSchemes.contains(where: { $0.absoluteString == "dailymotion://video/x8abcde" }))
    }

    func testCapabilityHelpersMatchPlatformSupport() {
        XCTAssertTrue(MediaPlaybackRouter.supportsOfflineCache(platform: .youtube))
        XCTAssertTrue(MediaPlaybackRouter.supportsOfflineCache(platform: .tiktok))
        XCTAssertTrue(MediaPlaybackRouter.supportsOfflineCache(platform: .dailymotion))
        XCTAssertTrue(MediaPlaybackRouter.supportsOfflineCache(platform: .facebook))
        XCTAssertFalse(MediaPlaybackRouter.supportsOfflineCache(platform: .spotify))

        XCTAssertTrue(MediaPlaybackRouter.supportsInAppSignIn(platform: .tiktok))
        XCTAssertTrue(MediaPlaybackRouter.supportsInAppSignIn(platform: .dailymotion))
        XCTAssertTrue(MediaPlaybackRouter.supportsInAppSignIn(platform: .facebook))
        XCTAssertFalse(MediaPlaybackRouter.supportsInAppSignIn(platform: .youtube))
        XCTAssertFalse(MediaPlaybackRouter.supportsInAppSignIn(platform: .spotify))

        XCTAssertTrue(MediaPlaybackRouter.signInUrlFor(platform: .facebook).contains("facebook.com"))
        XCTAssertTrue(MediaPlaybackRouter.signInUrlFor(platform: .tiktok).contains("tiktok.com"))
        XCTAssertTrue(MediaPlaybackRouter.signInUrlFor(platform: .dailymotion).contains("dailymotion.com"))
    }
}
