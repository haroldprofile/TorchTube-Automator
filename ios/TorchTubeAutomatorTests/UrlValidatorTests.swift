import XCTest
@testable import TorchTubeAutomator

final class UrlValidatorTests: XCTestCase {

    func testAcceptsValidYouTubeAndMusicLinks() {
        XCTAssertTrue(UrlValidator.isValidYouTubeUrl("https://www.youtube.com/watch?v=jfKfPfyJRdk"))
        XCTAssertTrue(UrlValidator.isValidYouTubeUrl("https://youtu.be/jfKfPfyJRdk"))
        XCTAssertTrue(UrlValidator.isValidYouTubeUrl("https://m.youtube.com/watch?v=dQw4w9WgXcQ&t=12s"))
        XCTAssertTrue(UrlValidator.isValidYouTubeUrl("https://www.youtube.com/playlist?list=PL123456789"))
        XCTAssertTrue(UrlValidator.isValidYouTubeUrl("https://www.youtube.com/shorts/abcDEF123"))
        XCTAssertTrue(UrlValidator.isValidYouTubeUrl("https://music.youtube.com/watch?v=jfKfPfyJRdk"))
        XCTAssertTrue(UrlValidator.isValid("https://www.youtube.com/watch?v=jfKfPfyJRdk"))
    }

    func testAcceptsValidSpotifyLinksAndPlaylists() {
        XCTAssertTrue(UrlValidator.isSpotifyUrl("https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC"))
        XCTAssertTrue(UrlValidator.isSpotifyUrl("https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=1234"))
        XCTAssertTrue(UrlValidator.isSpotifyUrl("https://open.spotify.com/album/1DFixLWuPkv3KT3TnV35m3"))
        XCTAssertTrue(UrlValidator.isSpotifyUrl("https://spotify.link/AbCdEfGhIj"))
        XCTAssertTrue(UrlValidator.isSpotifyUrl("spotify:playlist:37i9dQZF1DXcBWIGoYBM5M"))
        XCTAssertTrue(UrlValidator.isValidMediaUrl("https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M"))
    }

    func testAcceptsValidTikTokDailymotionAndFacebookLinks() {
        XCTAssertTrue(UrlValidator.isTikTokUrl("https://www.tiktok.com/@creator/video/7123456789012345678"))
        XCTAssertTrue(UrlValidator.isTikTokUrl("https://m.tiktok.com/v/7123456789012345678.html"))
        XCTAssertTrue(UrlValidator.isTikTokUrl("https://vm.tiktok.com/ZM8abc123/"))
        XCTAssertTrue(UrlValidator.isTikTokUrl("https://vt.tiktok.com/ZS8xyz789/"))
        XCTAssertTrue(UrlValidator.isTikTokUrl("https://www.tiktok.com/t/ZT8abc123/"))
        XCTAssertTrue(UrlValidator.isTikTokUrl("https://www.tiktok.com/embed/7123456789012345678"))

        XCTAssertTrue(UrlValidator.isDailymotionUrl("https://www.dailymotion.com/video/x8abcde"))
        XCTAssertTrue(UrlValidator.isDailymotionUrl("https://m.dailymotion.com/video/x8abcde_sample-title"))
        XCTAssertTrue(UrlValidator.isDailymotionUrl("https://geo.dailymotion.com/embed/video/x8abcde"))
        XCTAssertTrue(UrlValidator.isDailymotionUrl("https://www.dailymotion.com/playlist/x7abc"))
        XCTAssertTrue(UrlValidator.isDailymotionUrl("https://dai.ly/x8abcde"))

        XCTAssertTrue(UrlValidator.isFacebookUrl("https://www.facebook.com/watch/?v=1234567890"))
        XCTAssertTrue(UrlValidator.isFacebookUrl("https://www.facebook.com/reel/9876543210"))
        XCTAssertTrue(UrlValidator.isFacebookUrl("https://www.facebook.com/reels/9876543210"))
        XCTAssertTrue(UrlValidator.isFacebookUrl("https://www.facebook.com/share/v/abc123XYZ/"))
        XCTAssertTrue(UrlValidator.isFacebookUrl("https://www.facebook.com/SomePage/videos/555666777"))
        XCTAssertTrue(UrlValidator.isFacebookUrl("https://www.facebook.com/SomePage/posts/555666777"))
        XCTAssertTrue(UrlValidator.isFacebookUrl("https://www.facebook.com/SomePage/live/555666777"))
        XCTAssertTrue(UrlValidator.isFacebookUrl("https://m.facebook.com/story.php?story_fbid=111&id=222"))
        XCTAssertTrue(UrlValidator.isFacebookUrl("https://fb.watch/abcDEF123/"))

        XCTAssertEqual(.youtube, UrlValidator.detectPlatform("https://youtu.be/jfKfPfyJRdk"))
        XCTAssertEqual(.spotify, UrlValidator.detectPlatform("spotify:track:4uLU6hMCjMI75M1A2tKUQC"))
        XCTAssertEqual(.tiktok, UrlValidator.detectPlatform("https://vm.tiktok.com/ZM8abc123/"))
        XCTAssertEqual(.dailymotion, UrlValidator.detectPlatform("https://dai.ly/x8abcde"))
        XCTAssertEqual(.facebook, UrlValidator.detectPlatform("https://fb.watch/abcDEF123/"))
    }

    func testNormalizesShareUrlsWithoutDroppingContentParams() {
        XCTAssertEqual(
            "https://www.youtube.com/watch?v=jfKfPfyJRdk",
            UrlValidator.normalizeShareUrl("  https://www.youtube.com/watch?v=jfKfPfyJRdk&si=track123&utm_source=share  ")
        )
        XCTAssertEqual(
            "https://www.facebook.com/story.php?story_fbid=111&id=222",
            UrlValidator.normalizeShareUrl("https://www.facebook.com/story.php?story_fbid=111&id=222&fbclid=IwAR123")
        )
        XCTAssertEqual(
            "spotify:playlist:37i9dQZF1DXcBWIGoYBM5M",
            UrlValidator.normalizeShareUrl("  spotify:playlist:37i9dQZF1DXcBWIGoYBM5M  ")
        )
        XCTAssertEqual(
            "https://www.tiktok.com/%40user%20name/video/123",
            UrlValidator.normalizeShareUrl("https://www.tiktok.com/%40user%20name/video/123?tt_from=copy&is_from_webapp=1")
        )
        XCTAssertEqual(
            "https://www.facebook.com/story.php?story_fbid=111&next=https%3A%2F%2Ffb.com%2Fa%20b#frag%201",
            UrlValidator.normalizeShareUrl("https://www.facebook.com/story.php?story_fbid=111&next=https%3A%2F%2Ffb.com%2Fa%20b&fbclid=IwAR#frag%201")
        )
    }

    func testNormalizesCaseInsensitiveAndRemainingTrackingParams() {
        let dirty = "https://www.tiktok.com/@user/video/999?UTM_SOURCE=ios&utm_medium=social&utm_campaign=c1&utm_term=t1&utm_content=c2&sender_device=pc&is_copy_url=1&_R=1&Si=xyz&MIBEXTID=abc&keep=yes"
        XCTAssertEqual(
            "https://www.tiktok.com/@user/video/999?keep=yes",
            UrlValidator.normalizeShareUrl(dirty)
        )
    }

    func testRejectsInvalidOrUnsupportedUrls() {
        XCTAssertFalse(UrlValidator.isValidMediaUrl(""))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("   "))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("not a url"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("ftp://www.youtube.com/watch?v=123"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.youtube.com/"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://youtu.be/"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://open.spotify.com/"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("spotify:track:"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://vimeo.com/123456"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.tiktok.com/"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.tiktok.com/login"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.tiktok.com/signup"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.tiktok.com/explore"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.tiktok.com/about"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.tiktok.com/privacy"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.tiktok.com/terms"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.tiktok.com/settings"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.tiktok.com/tag/music"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.tiktok.com/discover"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.tiktok.com/search?q=music"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.tiktok.com/t/"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.tiktok.com/v/"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.tiktok.com/embed/"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://vm.tiktok.com/"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.dailymotion.com/"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.dailymotion.com/video/"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.dailymotion.com/embed/other/x8abcde"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://dai.ly/"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.facebook.com/"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.facebook.com/watch/"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.facebook.com/login"))
        XCTAssertFalse(UrlValidator.isFacebookUrl("https://www.facebook.com/login?v=123"))
        XCTAssertFalse(UrlValidator.isFacebookUrl("https://www.facebook.com/login.php?v=123"))
        XCTAssertFalse(UrlValidator.isFacebookUrl("https://www.facebook.com/checkpoint?story_fbid=123"))
        XCTAssertFalse(UrlValidator.isFacebookUrl("https://www.facebook.com/help?v=123"))
        XCTAssertFalse(UrlValidator.isFacebookUrl("https://www.facebook.com/share.php?v=123"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.facebook.com/share/"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.facebook.com/share/r/"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.facebook.com/share/v/"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.facebook.com/share/p/"))
        XCTAssertTrue(UrlValidator.isValidMediaUrl("https://www.facebook.com/share/r/abc123/"))
        XCTAssertTrue(UrlValidator.isValidMediaUrl("https://www.facebook.com/share/p/xyz789/"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://www.facebook.com/SomePage/videos"))
        XCTAssertFalse(UrlValidator.isValidMediaUrl("https://fb.watch/"))
        XCTAssertNull(UrlValidator.detectPlatform("https://evil-tiktok.com/@user/video/123"))
    }
}
