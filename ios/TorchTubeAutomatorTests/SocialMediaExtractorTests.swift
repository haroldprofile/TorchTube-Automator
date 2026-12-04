import XCTest
@testable import TorchTubeAutomator

final class SocialMediaExtractorTests: XCTestCase {

    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SocialMediaTests_\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        MockSocialURLProtocol.handler = nil
    }

    override func tearDown() {
        MockSocialURLProtocol.handler = nil
        if let tempDir = tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        tempDir = nil
        super.tearDown()
    }

    private func makeMockNoRedirectSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockSocialURLProtocol.self]
        return SocialMediaExtractor.makeNoRedirectSession(configuration: config)
    }

    func testResolvesDailymotionShortLinkAndPublicMetadataMp4() async throws {
        let session = makeMockNoRedirectSession()
        MockSocialURLProtocol.handler = { req in
            let url = req.url!.absoluteString
            switch url {
            case "https://dai.ly/x8abcde":
                return (
                    HTTPURLResponse(
                        url: req.url!,
                        statusCode: 302,
                        httpVersion: "HTTP/1.1",
                        headerFields: ["Location": "https://www.dailymotion.com/video/x8abcde_demo"]
                    )!,
                    Data()
                )
            case "https://www.dailymotion.com/video/x8abcde_demo":
                return (
                    HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!,
                    Data("<html><title>Demo</title></html>".utf8)
                )
            case "https://www.dailymotion.com/player/metadata/video/x8abcde":
                let json = #"""
                {
                  "title": "Dailymotion Demo",
                  "qualities": {
                    "720": [
                      {"type": "video/mp4", "url": "https:\/\/cdn.dailymotion.com\/vod\/x8abcde_720.mp4?token=abc"}
                    ]
                  }
                }
                """#
                return (
                    HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!,
                    Data(json.utf8)
                )
            default:
                XCTFail("Unexpected URL: \(url)")
                throw URLError(.badURL)
            }
        }

        let resolved = try await SocialMediaExtractor.resolveMedia(
            rawUrl: "https://dai.ly/x8abcde",
            platform: .dailymotion,
            session: session,
            cookieProvider: { _ in nil }
        )

        XCTAssertEqual("dm_x8abcde", resolved.id)
        XCTAssertEqual("Dailymotion Demo", resolved.title)
        XCTAssertEqual("https://cdn.dailymotion.com/vod/x8abcde_720.mp4?token=abc", resolved.streamUrl)
        XCTAssertEqual("mp4", resolved.fileExtension)
        XCTAssertEqual("DAILYMOTION", resolved.sourceTag)
        XCTAssertEqual("https://www.dailymotion.com/", resolved.headers["Referer"])
    }

    func testDailymotionHlsOnlyThrowsPlatformBlocked() async {
        let session = makeMockNoRedirectSession()
        MockSocialURLProtocol.handler = { req in
            let json = #"{"title":"HLS Video","qualities":{"auto":[{"type":"application/x-mpegURL","url":"https:\/\/cdn.dailymotion.com\/hls\/master.m3u8"}]}}"#
            return (
                HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!,
                Data(json.utf8)
            )
        }

        do {
            _ = try await SocialMediaExtractor.resolveMedia(
                rawUrl: "https://www.dailymotion.com/video/x9hls12",
                platform: .dailymotion,
                session: session,
                cookieProvider: { _ in nil }
            )
            XCTFail("Expected platformBlocked for HLS-only Dailymotion video")
        } catch let err as SocialMediaExtractorError {
            guard case .platformBlocked(let platform, let message) = err else {
                return XCTFail("Unexpected error: \(err)")
            }
            XCTAssertEqual(.dailymotion, platform)
            XCTAssertTrue(message.localizedCaseInsensitiveContains("HLS"))
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func testResolvesTikTokRedirectWithResponseCookiesAndAuthenticatedFallback() async throws {
        let session = makeMockNoRedirectSession()
        MockSocialURLProtocol.handler = { req in
            let url = req.url!.absoluteString
            let cookie = req.value(forHTTPHeaderField: "Cookie") ?? ""
            if url == "https://vm.tiktok.com/ZM8test/" {
                return (
                    HTTPURLResponse(
                        url: req.url!,
                        statusCode: 302,
                        httpVersion: "HTTP/1.1",
                        headerFields: [
                            "Location": "https://www.tiktok.com/@tester/video/7300112233",
                            "Set-Cookie": "tt_chain_token=chain123; Path=/; HttpOnly"
                        ]
                    )!,
                    Data()
                )
            } else if url == "https://www.tiktok.com/@tester/video/7300112233" && !cookie.contains("sessionid=secret") {
                let loginHtml = #"<html><body><div>Log in to TikTok</div><div class="login-modal">Sign in</div></body></html>"#
                return (
                    HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!,
                    Data(loginHtml.utf8)
                )
            } else if url == "https://www.tiktok.com/@tester/video/7300112233" {
                let html = #"""
                <html><head><meta property="og:title" content="TikTok Dance" /></head>
                <body><script>{"video":{"playAddr":"https:\/\/v16.tiktokcdn.com\/video.mp4?a=1\u0026b=2"}}</script></body></html>
                """#
                return (
                    HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!,
                    Data(html.utf8)
                )
            }
            throw URLError(.badURL)
        }

        do {
            _ = try await SocialMediaExtractor.resolveMedia(
                rawUrl: "https://vm.tiktok.com/ZM8test/",
                platform: .tiktok,
                session: session,
                cookieProvider: { _ in nil }
            )
            XCTFail("Expected signInRequired when unauthenticated")
        } catch let err as SocialMediaExtractorError {
            XCTAssertEqual(.tiktok, err.platform)
            if case .signInRequired = err {} else { XCTFail("Expected signInRequired, got \(err)") }
        }

        let resolved = try await SocialMediaExtractor.resolveMedia(
            rawUrl: "https://vm.tiktok.com/ZM8test/",
            platform: .tiktok,
            session: session,
            cookieProvider: { _ in "sessionid=secret" }
        )
        XCTAssertEqual("tt_7300112233", resolved.id)
        XCTAssertEqual("TikTok Dance", resolved.title)
        XCTAssertEqual("https://v16.tiktokcdn.com/video.mp4?a=1&b=2", resolved.streamUrl)
        XCTAssertEqual("TIKTOK", resolved.sourceTag)
        let forwardedCookie = resolved.headers["Cookie"] ?? ""
        XCTAssertTrue(forwardedCookie.contains("sessionid=secret"))
        XCTAssertTrue(forwardedCookie.contains("tt_chain_token=chain123"))
    }

    func testResolvesFacebookPublicAndLoginGatedVideosAndCachesWithHeaders() async throws {
        let session = makeMockNoRedirectSession()
        var observedDownloadCookie = ""
        var observedDownloadReferer = ""

        MockSocialURLProtocol.handler = { req in
            let url = req.url!.absoluteString
            let cookie = req.value(forHTTPHeaderField: "Cookie") ?? ""
            if url == "https://fb.watch/pub123/" {
                return (
                    HTTPURLResponse(
                        url: req.url!,
                        statusCode: 302,
                        httpVersion: "HTTP/1.1",
                        headerFields: ["Location": "https://www.facebook.com/watch/?v=445566"]
                    )!,
                    Data()
                )
            } else if url == "https://www.facebook.com/watch/?v=445566" && !cookie.contains("c_user=42") {
                let wall = #"<html><body><form id="login_form">Log in to Facebook</form></body></html>"#
                return (
                    HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!,
                    Data(wall.utf8)
                )
            } else if url == "https://www.facebook.com/watch/?v=445566" {
                let html = #"""
                <html>
                  <head><meta property="og:title" content="FB Reel Clip" /></head>
                  <body><script>{"playable_url_quality_hd":"https:\/\/video.fbcdn.net\/v\/hd.mp4?efg=1\u0026oh=2"}</script></body>
                </html>
                """#
                return (
                    HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!,
                    Data(html.utf8)
                )
            } else if url == "https://video.fbcdn.net/v/hd.mp4?efg=1&oh=2" {
                observedDownloadCookie = cookie
                observedDownloadReferer = req.value(forHTTPHeaderField: "Referer") ?? ""
                return (
                    HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!,
                    Data([1, 2, 3, 4, 5])
                )
            }
            throw URLError(.badURL)
        }

        do {
            _ = try await SocialMediaExtractor.resolveMedia(
                rawUrl: "https://fb.watch/pub123/",
                platform: .facebook,
                session: session,
                cookieProvider: { _ in nil }
            )
            XCTFail("Expected signInRequired for login-walled Facebook video")
        } catch let err as SocialMediaExtractorError {
            XCTAssertEqual(.facebook, err.platform)
            if case .signInRequired = err {} else { XCTFail("Expected signInRequired, got \(err)") }
        }

        let resolved = try await SocialMediaExtractor.resolveMedia(
            rawUrl: "https://fb.watch/pub123/",
            platform: .facebook,
            session: session,
            cookieProvider: { target in target.contains("facebook.com") ? "c_user=42; xs=abc" : nil }
        )
        XCTAssertEqual("fb_445566", resolved.id)
        XCTAssertEqual("FB Reel Clip", resolved.title)
        XCTAssertEqual("FACEBOOK", resolved.sourceTag)

        let cachedTrack = try await SocialMediaExtractor.cacheSocialMediaOffline(
            extracted: resolved,
            in: tempDir,
            session: session
        )
        XCTAssertEqual("FACEBOOK", cachedTrack.source)
        XCTAssertTrue(observedDownloadCookie.contains("c_user=42"))
        XCTAssertEqual("https://www.facebook.com/", observedDownloadReferer)
    }

    func testDefaultNoRedirectSessionDisablesSystemCookies() {
        let config = SocialMediaExtractor.defaultNoRedirectSession.configuration
        XCTAssertFalse(config.httpShouldSetCookies)
        XCTAssertEqual(.never, config.httpCookieAcceptPolicy)
        XCTAssertTrue(SocialMediaExtractor.defaultNoRedirectSession.delegate is NoRedirectSessionDelegate)
    }

    func testDailymotionNullErrorSucceedsAndDeletedMessageThrowsUnavailable() async throws {
        let session = makeMockNoRedirectSession()
        MockSocialURLProtocol.handler = { req in
            let json = #"""
            {
              "error": null,
              "language": "en",
              "author": "creator",
              "title": "Public Clip",
              "qualities": {
                "480": [{"type": "video/mp4", "url": "https:\/\/cdn.dailymotion.com\/vod\/pub_480.mp4"}]
              }
            }
            """#
            return (
                HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!,
                Data(json.utf8)
            )
        }

        let resolved = try await SocialMediaExtractor.resolveMedia(
            rawUrl: "https://www.dailymotion.com/video/x8pub12",
            platform: .dailymotion,
            session: session,
            cookieProvider: { _ in nil }
        )
        XCTAssertEqual("Public Clip", resolved.title)
        XCTAssertEqual("https://cdn.dailymotion.com/vod/pub_480.mp4", resolved.streamUrl)

        MockSocialURLProtocol.handler = { req in
            let json = #"""
            {
              "error": {
                "type": "not_found",
                "message": "This video has been deleted."
              }
            }
            """#
            return (
                HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!,
                Data(json.utf8)
            )
        }

        do {
            _ = try await SocialMediaExtractor.resolveMedia(
                rawUrl: "https://www.dailymotion.com/video/x8del12",
                platform: .dailymotion,
                session: session,
                cookieProvider: { _ in nil }
            )
            XCTFail("Expected mediaUnavailable for deleted Dailymotion video")
        } catch let err as SocialMediaExtractorError {
            guard case .mediaUnavailable(let platform, let message) = err else {
                return XCTFail("Unexpected error: \(err)")
            }
            XCTAssertEqual(.dailymotion, platform)
            XCTAssertTrue(message.localizedCaseInsensitiveContains("deleted"))
        }
    }

    func testRedirectLoopExceedingMaxThrowsRedirectLimitExceeded() async {
        let session = makeMockNoRedirectSession()
        var hopCount = 0
        MockSocialURLProtocol.handler = { req in
            hopCount += 1
            return (
                HTTPURLResponse(
                    url: req.url!,
                    statusCode: 302,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Location": "https://vm.tiktok.com/hop/\(hopCount)"]
                )!,
                Data()
            )
        }

        do {
            _ = try await SocialMediaExtractor.resolveMedia(
                rawUrl: "https://vm.tiktok.com/ZM8loop/",
                platform: .tiktok,
                session: session,
                cookieProvider: { _ in nil }
            )
            XCTFail("Expected redirectLimitExceeded")
        } catch let err as SocialMediaExtractorError {
            guard case .redirectLimitExceeded(let msg) = err else {
                return XCTFail("Unexpected error: \(err)")
            }
            XCTAssertTrue(msg.contains("Too many redirects"))
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func testSkipsCoverJpegAndEmbedPagesAndPreservesApostropheInOgTitle() async {
        let tikTokHtml = """
        <html>
          <head>
            <meta property="og:title" content="John's TikTok Video" />
          </head>
          <body>
            <script>
              {
                "OriginCover": {"UrlList": ["https://p16-sign.tiktokcdn.com/cover.jpeg"]},
                "PlayAddr": {"UrlList": ["https://v16.tiktokcdn.com/stream.mp4?token=ok"]}
              }
            </script>
          </body>
        </html>
        """
        XCTAssertEqual(
            "https://v16.tiktokcdn.com/stream.mp4?token=ok",
            SocialMediaExtractor.extractTikTokStreamUrl(tikTokHtml)
        )
        XCTAssertEqual("John's TikTok Video", SocialMediaExtractor.extractTitleFromHtml(tikTokHtml))

        let singleQuotedMetaHtml = #"<html><head><meta content='Live "Concert" Clip' property='og:title' /></head></html>"#
        XCTAssertEqual("Live \"Concert\" Clip", SocialMediaExtractor.extractTitleFromHtml(singleQuotedMetaHtml))

        let session = makeMockNoRedirectSession()
        MockSocialURLProtocol.handler = { req in
            let url = req.url!.absoluteString
            if url.contains("/player/metadata/") {
                return (
                    HTTPURLResponse(url: req.url!, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil)!,
                    Data()
                )
            }
            let embedHtml = """
            <html>
              <head>
                <meta property="og:title" content="Embed Page" />
                <meta property="og:video" content="https://www.dailymotion.com/embed/video/x8abcde" />
              </head>
              <body><div>Unavailable</div></body>
            </html>
            """
            return (
                HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!,
                Data(embedHtml.utf8)
            )
        }

        do {
            _ = try await SocialMediaExtractor.resolveMedia(
                rawUrl: "https://www.dailymotion.com/video/x8abcde",
                platform: .dailymotion,
                session: session,
                cookieProvider: { _ in nil }
            )
            XCTFail("Expected mediaUnavailable when only /embed/video/ exists")
        } catch let err as SocialMediaExtractorError {
            XCTAssertEqual(.dailymotion, err.platform)
            if case .mediaUnavailable = err {} else { XCTFail("Expected mediaUnavailable, got \(err)") }
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func testResolveMediaHonorsCancellationAndBlocksSpotify() async {
        do {
            _ = try await SocialMediaExtractor.resolveMedia(
                rawUrl: "https://www.tiktok.com/@creator/video/12345",
                platform: .tiktok,
                isCancelled: { true }
            )
            XCTFail("Expected cancelled error")
        } catch let err as SocialMediaExtractorError {
            XCTAssertEqual(.cancelled, err)
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }

        do {
            _ = try await SocialMediaExtractor.resolveMedia(
                rawUrl: "https://open.spotify.com/track/123",
                platform: .spotify
            )
            XCTFail("Expected platformBlocked for Spotify")
        } catch let err as SocialMediaExtractorError {
            guard case .platformBlocked(let platform, _) = err else {
                return XCTFail("Unexpected error: \(err)")
            }
            XCTAssertEqual(.spotify, platform)
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func testCookieSnapshotStoreDomainMatchingOriginHeadersAndClear() {
        let store = CookieSnapshotStore()
        let activeCookie = HTTPCookie(properties: [
            .domain: ".facebook.com",
            .path: "/",
            .name: "c_user",
            .value: "42",
            .secure: "TRUE",
            .expires: Date().addingTimeInterval(3600)
        ])!
        let expiredCookie = HTTPCookie(properties: [
            .domain: ".facebook.com",
            .path: "/",
            .name: "expired_key",
            .value: "old",
            .expires: Date().addingTimeInterval(-3600)
        ])!

        store.update(cookies: [activeCookie, expiredCookie])
        store.setCookieHeader("datr=xyz; locale=en_US", forOrigin: "https://m.facebook.com/")

        XCTAssertTrue(store.hasSessionCookie(for: "https://m.facebook.com/watch/?v=123"))
        XCTAssertTrue(store.hasPlatformSessionCookie(for: .facebook))
        XCTAssertFalse(store.hasPlatformSessionCookie(for: .tiktok))

        let httpsHeader = store.cookieHeader(for: "https://m.facebook.com/watch/?v=123") ?? ""
        XCTAssertTrue(httpsHeader.contains("c_user=42"))
        XCTAssertTrue(httpsHeader.contains("datr=xyz"))
        XCTAssertFalse(httpsHeader.contains("expired_key"))

        // Secure cookie must not be sent over plain HTTP
        let httpHeader = store.cookieHeader(for: "http://m.facebook.com/watch/?v=123") ?? ""
        XCTAssertFalse(httpHeader.contains("c_user=42"))

        store.clear()
        XCTAssertFalse(store.hasPlatformSessionCookie(for: .facebook))
        XCTAssertNil(store.cookieHeader(for: "https://m.facebook.com/watch/?v=123"))
    }
}

private final class MockSocialURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
