import XCTest
@testable import TorchTubeAutomator

final class YouTubeAudioExtractorTests: XCTestCase {

    private var tempDir: URL!
    private var otherDir: URL!

    override func setUp() {
        super.setUp()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("YouTubeTests_\(UUID().uuidString)", isDirectory: true)
        tempDir = base.appendingPathComponent("offline_audio", isDirectory: true)
        otherDir = base.appendingPathComponent("offline_audio_other", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: otherDir, withIntermediateDirectories: true)
        MockYouTubeURLProtocol.handler = nil
    }

    override func tearDown() {
        MockYouTubeURLProtocol.handler = nil
        if let tempDir = tempDir {
            try? FileManager.default.removeItem(at: tempDir.deletingLastPathComponent())
        }
        tempDir = nil
        otherDir = nil
        super.tearDown()
    }

    private func makeMockSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockYouTubeURLProtocol.self]
        return URLSession(configuration: config)
    }

    func testPickBestAudioStreamPrefersM4aOverWebmAndHighestBitrate() {
        let candidates = [
            AudioStreamCandidate(url: "https://example.com/160.webm", mimeType: "webm", bitrate: 160),
            AudioStreamCandidate(url: "https://example.com/64.m4a", mimeType: "m4a", bitrate: 64),
            AudioStreamCandidate(url: "https://example.com/128.m4a", mimeType: "m4a", bitrate: 128)
        ]
        let best = YouTubeAudioExtractor.pickBestAudioStream(candidates)
        XCTAssertEqual("https://example.com/128.m4a", best?.url)

        let webmOnly = [
            AudioStreamCandidate(url: "https://example.com/96.webm", mimeType: "webm", bitrate: 96),
            AudioStreamCandidate(url: "https://example.com/160.opus", mimeType: "opus", bitrate: 160)
        ]
        XCTAssertEqual("https://example.com/160.opus", YouTubeAudioExtractor.pickBestAudioStream(webmOnly)?.url)
        XCTAssertNil(YouTubeAudioExtractor.pickBestAudioStream([]))
    }

    func testPickPlayableProgressiveStreamExcludesWebmAndOpus() {
        let webmAndOpusOnly = [
            AudioStreamCandidate(url: "https://example.com/96.webm", mimeType: "audio/webm; codecs=\"opus\"", bitrate: 96),
            AudioStreamCandidate(url: "https://example.com/160.opus", mimeType: "opus", bitrate: 160)
        ]
        XCTAssertNil(YouTubeAudioExtractor.pickPlayableProgressiveStream(webmAndOpusOnly))

        let mixed = [
            AudioStreamCandidate(url: "https://example.com/256.webm", mimeType: "audio/webm", bitrate: 256),
            AudioStreamCandidate(url: "https://example.com/360p.mp4", mimeType: "video/mp4", bitrate: 500_000),
            AudioStreamCandidate(url: "https://example.com/128.m4a", mimeType: "audio/mp4; codecs=\"mp4a.40.2\"", bitrate: 128_000),
            AudioStreamCandidate(url: "https://example.com/dash.m4a", mimeType: "audio/mp4", bitrate: 320_000, isProgressive: false)
        ]
        // Prefers progressive audio-only m4a over higher-bitrate muxed mp4 and excludes non-progressive/webm
        XCTAssertEqual("https://example.com/128.m4a", YouTubeAudioExtractor.pickPlayableProgressiveStream(mixed)?.url)
    }

    func testSanitizeFileNameAndCapPlaylistUrls() {
        XCTAssertEqual("yt_audio", YouTubeAudioExtractor.sanitizeFileName("   !!!   "))
        XCTAssertEqual("abc_123-XYZ", YouTubeAudioExtractor.sanitizeFileName("abc:123-XYZ/.."))
        XCTAssertEqual(48, YouTubeAudioExtractor.sanitizeFileName(String(repeating: "a", count: 80)).count)

        let raw = (1...30).map { "https://www.youtube.com/watch?v=id_\($0)" } + [
            "https://www.youtube.com/watch?v=id_1",
            ""
        ]
        let capped = YouTubeAudioExtractor.capPlaylistUrls(raw)
        XCTAssertEqual(YouTubeAudioExtractor.maxPlaylistCacheItems, capped.count)
        XCTAssertEqual("https://www.youtube.com/watch?v=id_1", capped.first)
    }

    func testIsYouTubePlaylistUrlAndIdExtraction() {
        XCTAssertTrue(YouTubeAudioExtractor.isYouTubePlaylistUrl("https://www.youtube.com/playlist?list=PL1234567890"))
        XCTAssertTrue(YouTubeAudioExtractor.isYouTubePlaylistUrl("https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=PL1234567890"))
        XCTAssertTrue(YouTubeAudioExtractor.isYouTubePlaylistUrl("https://music.youtube.com/playlist?list=OLAK5uy_1234567890"))

        XCTAssertFalse(YouTubeAudioExtractor.isYouTubePlaylistUrl("https://www.youtube.com/watch?v=jfKfPfyJRdk"))
        XCTAssertFalse(YouTubeAudioExtractor.isYouTubePlaylistUrl("https://www.youtube.com/watch?v=abc&list=PL123456"))
        XCTAssertFalse(YouTubeAudioExtractor.isYouTubePlaylistUrl("https://www.youtube.com/playlist"))
        XCTAssertFalse(YouTubeAudioExtractor.isYouTubePlaylistUrl("https://youtu.be/dQw4w9WgXcQ?list=PL1234567890"))
        XCTAssertFalse(YouTubeAudioExtractor.isYouTubePlaylistUrl("https://open.spotify.com/playlist/123"))

        XCTAssertEqual("dQw4w9WgXcQ", YouTubeAudioExtractor.extractWatchVideoId("https://youtu.be/dQw4w9WgXcQ"))
        XCTAssertEqual("abcDEF123", YouTubeAudioExtractor.extractWatchVideoId("https://www.youtube.com/shorts/abcDEF123"))
        XCTAssertTrue(YouTubeAudioExtractor.hasWatchVideoId("https://www.youtube.com/watch?v=jfKfPfyJRdk"))
        XCTAssertFalse(YouTubeAudioExtractor.hasWatchVideoId("https://www.youtube.com/playlist?list=PL1234567890"))
    }

    func testParsePlayerResponsePrefersM4aSkipsWebmAndFallsBackToMuxedOrHls() throws {
        let validJson = #"""
        {
          "playabilityStatus": { "status": "OK" },
          "streamingData": {
            "formats": [
              {
                "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=18",
                "mimeType": "video/mp4; codecs=\"avc1.42001E, mp4a.40.2\"",
                "bitrate": 500000
              }
            ],
            "adaptiveFormats": [
              {
                "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=251",
                "mimeType": "audio/webm; codecs=\"opus\"",
                "bitrate": 160000
              },
              {
                "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=140",
                "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                "averageBitrate": 128000
              }
            ]
          },
          "videoDetails": {
            "videoId": "dQw4w9WgXcQ",
            "title": "Test Audio Track",
            "lengthSeconds": "212",
            "author": "Test Artist"
          }
        }
        """#

        let extracted = try YouTubeAudioExtractor.parsePlayerResponse(
            data: Data(validJson.utf8),
            fallbackVideoId: "fallback"
        )
        XCTAssertEqual("dQw4w9WgXcQ", extracted.videoId)
        XCTAssertEqual("Test Audio Track", extracted.title)
        XCTAssertEqual("Test Artist", extracted.author)
        XCTAssertEqual(212, extracted.durationSeconds)
        XCTAssertEqual("https://rr1---sn.googlevideo.com/videoplayback?itag=140", extracted.audioUrl)
        XCTAssertEqual("m4a", extracted.fileExtension)
        XCTAssertFalse(extracted.isHLS)

        let hlsJson = #"""
        {
          "playabilityStatus": { "status": "OK" },
          "streamingData": {
            "adaptiveFormats": [
              { "url": "https://example.com/only.webm", "mimeType": "audio/webm", "bitrate": 160000 }
            ],
            "hlsManifestUrl": "https://example.com/live/master.m3u8"
          },
          "videoDetails": { "videoId": "jfKfPfyJRdk", "title": "Live Stream" }
        }
        """#

        let hlsResolved = try YouTubeAudioExtractor.parsePlayerResponse(
            data: Data(hlsJson.utf8),
            fallbackVideoId: "jfKfPfyJRdk",
            allowHLS: true
        )
        XCTAssertTrue(hlsResolved.isHLS)
        XCTAssertEqual("m3u8", hlsResolved.fileExtension)

        XCTAssertThrowsError(
            try YouTubeAudioExtractor.parsePlayerResponse(
                data: Data(hlsJson.utf8),
                fallbackVideoId: "jfKfPfyJRdk",
                allowHLS: false
            )
        ) { error in
            XCTAssertEqual(.noCompatibleStream("Live Stream"), error as? YouTubeExtractorError)
        }
    }

    func testParsePlayerResponsePropagatesUnplayableErrorWithoutMasking() {
        let reloadJson = #"""
        {
          "playabilityStatus": {
            "status": "UNPLAYABLE",
            "reason": "The page needs to be reloaded."
          },
          "videoDetails": { "videoId": "jfKfPfyJRdk", "title": "Lofi Radio" }
        }
        """#

        XCTAssertThrowsError(
            try YouTubeAudioExtractor.parsePlayerResponse(
                data: Data(reloadJson.utf8),
                fallbackVideoId: "jfKfPfyJRdk"
            )
        ) { error in
            guard case .videoUnavailable(let reason) = error as? YouTubeExtractorError else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertTrue(reason.contains("The page needs to be reloaded."))
        }
    }

    func testExtractAudioAndPlaylistItemsEndToEndWithMockSession() async throws {
        let session = makeMockSession()
        MockYouTubeURLProtocol.handler = { req in
            let url = req.url!.absoluteString
            if url.contains("/youtubei/v1/player") {
                let json = #"""
                {
                  "playabilityStatus": { "status": "OK" },
                  "streamingData": {
                    "adaptiveFormats": [
                      {
                        "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=140",
                        "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                        "averageBitrate": 128000
                      }
                    ]
                  },
                  "videoDetails": { "videoId": "dQw4w9WgXcQ", "title": "Mocked Track", "lengthSeconds": "180" }
                }
                """#
                return (
                    HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!,
                    Data(json.utf8)
                )
            }

            let items = (1...25).map { idx -> String in
                let vid = idx == 2 ? "vid00000001" : String(format: "vid%08d", idx)
                return """
                {
                  "playlistVideoRenderer": {
                    "videoId": "\(vid)",
                    "title": { "runs": [ { "text": "Track \(idx)" } ] }
                  }
                }
                """
            }.joined(separator: ",")
            let browseJson = """
            {
              "contents": {
                "twoColumnBrowseResultsRenderer": {
                  "items": [ \(items) ]
                }
              }
            }
            """
            return (
                HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!,
                Data(browseJson.utf8)
            )
        }

        let extracted = try await YouTubeAudioExtractor.extractAudio(
            for: "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
            session: session
        )
        XCTAssertEqual("dQw4w9WgXcQ", extracted.videoId)
        XCTAssertEqual("Mocked Track", extracted.title)

        let playlistItems = try await YouTubeAudioExtractor.extractPlaylistItems(
            for: "https://www.youtube.com/playlist?list=PL1234567890",
            session: session
        )
        XCTAssertEqual(YouTubeAudioExtractor.maxPlaylistCacheItems, playlistItems.count)
        XCTAssertEqual("vid00000001", playlistItems.first?.videoId)
        XCTAssertEqual(Set(playlistItems.map(\.videoId)).count, playlistItems.count)
    }

    func testDownloadToOfflineCacheReusesExistingAndCleansUpOnCancelOrHttpError() async throws {
        let session = makeMockSession()
        var callCount = 0
        var observedUa: String?
        var statusCode = 200
        let payload = Data((0..<1024).map { UInt8($0 % 127) })

        MockYouTubeURLProtocol.handler = { req in
            callCount += 1
            observedUa = req.value(forHTTPHeaderField: "User-Agent")
            let body = statusCode == 200 ? payload : Data()
            return (
                HTTPURLResponse(url: req.url!, statusCode: statusCode, httpVersion: "HTTP/1.1", headerFields: nil)!,
                body
            )
        }

        let extracted = ExtractedYouTubeAudio(
            videoId: "track01",
            title: "Track One",
            audioUrl: "https://example.com/audio.m4a",
            mimeType: "audio/mp4"
        )

        let first = try await YouTubeAudioExtractor.cacheTrackOffline(
            extracted: extracted,
            in: tempDir,
            session: session
        )
        XCTAssertEqual(1, callCount)
        XCTAssertEqual(YouTubeAudioExtractor.defaultUserAgent, observedUa)
        XCTAssertEqual("Track One", first.name)
        XCTAssertEqual("YOUTUBE", first.source)

        let cachedFile = tempDir.appendingPathComponent("track01.m4a")
        XCTAssertTrue(FileManager.default.fileExists(atPath: cachedFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("track01.m4a.tmp").path))

        // Second call reuses existing non-empty file without hitting network
        let second = try await YouTubeAudioExtractor.cacheTrackOffline(
            extracted: extracted,
            in: tempDir,
            session: session
        )
        XCTAssertEqual(1, callCount)
        XCTAssertEqual(first.uri, second.uri)

        // Cancelled download cleans up temp file
        do {
            _ = try await YouTubeAudioExtractor.downloadToOfflineCache(
                id: "cancel01",
                title: "Cancel",
                streamUrl: "https://example.com/cancel.m4a",
                fileExtension: "m4a",
                sourceTag: "YOUTUBE",
                directory: tempDir,
                session: session,
                isCancelled: { true }
            )
            XCTFail("Expected cancelled error")
        } catch let err as YouTubeExtractorError {
            XCTAssertEqual(.cancelled, err)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("cancel01.m4a").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("cancel01.m4a.tmp").path))

        // HTTP 403 throws httpError(403)
        statusCode = 403
        do {
            _ = try await YouTubeAudioExtractor.downloadToOfflineCache(
                id: "http403",
                title: "Forbidden",
                streamUrl: "https://example.com/403.m4a",
                fileExtension: "m4a",
                sourceTag: "YOUTUBE",
                directory: tempDir,
                session: session
            )
            XCTFail("Expected httpError(403)")
        } catch let err as YouTubeExtractorError {
            XCTAssertEqual(.httpError(403), err)
        }

        // HLS stream cannot be cached offline
        let hlsExtracted = ExtractedYouTubeAudio(
            videoId: "hls01",
            title: "HLS",
            audioUrl: "https://example.com/master.m3u8",
            mimeType: "application/x-mpegURL",
            isHLS: true
        )
        do {
            _ = try await YouTubeAudioExtractor.cacheTrackOffline(extracted: hlsExtracted, in: tempDir, session: session)
            XCTFail("Expected noCompatibleStream for HLS")
        } catch let err as YouTubeExtractorError {
            XCTAssertEqual(.noCompatibleStream("HLS"), err)
        }
    }

    func testFindCachedTrackFileAndDeleteIfPrivateCacheFileBehaveSafely() throws {
        let emptyFile = tempDir.appendingPathComponent("vid1.m4a")
        FileManager.default.createFile(atPath: emptyFile.path, contents: Data())
        XCTAssertNil(YouTubeAudioExtractor.findCachedTrackFile(videoId: "vid1", in: tempDir))
        try? FileManager.default.removeItem(at: emptyFile)

        let validMp3 = tempDir.appendingPathComponent("vid1.mp3")
        try Data([1, 2, 3]).write(to: validMp3)
        let outsideFile = otherDir.appendingPathComponent("vid1.mp3")
        try Data([1, 2, 3]).write(to: outsideFile)

        XCTAssertEqual(
            validMp3.standardizedFileURL,
            YouTubeAudioExtractor.findCachedTrackFile(videoId: "vid1", in: tempDir)?.standardizedFileURL
        )

        // Must never delete files outside offline_audio directory or remote URLs
        YouTubeAudioExtractor.deleteIfPrivateCacheFile(uriString: outsideFile.absoluteString, in: tempDir)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outsideFile.path))

        YouTubeAudioExtractor.deleteIfPrivateCacheFile(uriString: "https://example.com/vid1.mp3", in: tempDir)
        XCTAssertTrue(FileManager.default.fileExists(atPath: validMp3.path))

        // Deletes valid private cache file
        YouTubeAudioExtractor.deleteIfPrivateCacheFile(uriString: validMp3.absoluteString, in: tempDir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: validMp3.path))
    }
}

private final class MockYouTubeURLProtocol: URLProtocol {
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
