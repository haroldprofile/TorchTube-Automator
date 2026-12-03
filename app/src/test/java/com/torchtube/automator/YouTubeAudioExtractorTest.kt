package com.torchtube.automator

import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.schabi.newpipe.extractor.MediaFormat
import org.schabi.newpipe.extractor.ServiceList
import org.schabi.newpipe.extractor.downloader.Downloader
import org.schabi.newpipe.extractor.downloader.Request
import org.schabi.newpipe.extractor.downloader.Response
import org.schabi.newpipe.extractor.exceptions.ContentNotAvailableException
import org.schabi.newpipe.extractor.exceptions.ExtractionException
import org.schabi.newpipe.extractor.exceptions.ReCaptchaException
import org.schabi.newpipe.extractor.localization.Localization
import org.schabi.newpipe.extractor.stream.AudioStream
import org.schabi.newpipe.extractor.stream.DeliveryMethod
import org.schabi.newpipe.extractor.stream.StreamInfo
import org.schabi.newpipe.extractor.stream.StreamType
import org.schabi.newpipe.extractor.stream.VideoStream
import java.io.File
import java.io.IOException
import java.util.concurrent.CancellationException
import java.util.concurrent.atomic.AtomicInteger

class YouTubeAudioExtractorTest {

    @Rule
    @JvmField
    val tempFolder = TemporaryFolder()

    @After
    fun tearDown() {
        YouTubeAudioExtractor.resetForTesting()
    }

    @Test
    fun pickBestAudioStreamPrefersM4aOverWebmAndHighestBitrate() {
        val candidates = listOf(
            AudioStreamCandidate("https://example.com/160.webm", "webm", 160),
            AudioStreamCandidate("https://example.com/64.m4a", "m4a", 64),
            AudioStreamCandidate("https://example.com/128.m4a", "m4a", 128)
        )
        val best = YouTubeAudioExtractor.pickBestAudioStream(candidates)
        assertEquals("https://example.com/128.m4a", best?.url)
    }

    @Test
    fun pickBestAudioStreamFallsBackToWebmAndNullOnEmpty() {
        val webmOnly = listOf(
            AudioStreamCandidate("https://example.com/96.webm", "webm", 96),
            AudioStreamCandidate("https://example.com/160.opus", "opus", 160)
        )
        assertEquals("https://example.com/160.opus", YouTubeAudioExtractor.pickBestAudioStream(webmOnly)?.url)
        assertNull(YouTubeAudioExtractor.pickBestAudioStream(emptyList()))
    }

    @Test
    fun sanitizeFileNameCleansAndCapsLength() {
        assertEquals("yt_audio", YouTubeAudioExtractor.sanitizeFileName("   !!!   "))
        assertEquals("abc_123-XYZ", YouTubeAudioExtractor.sanitizeFileName("abc:123-XYZ/.."))
        assertEquals(48, YouTubeAudioExtractor.sanitizeFileName("a".repeat(80)).length)
    }

    @Test
    fun capPlaylistUrlsDeduplicatesAndCapsAtLimit() {
        val raw = (1..30).map { "https://www.youtube.com/watch?v=id_$it" } +
            listOf("https://www.youtube.com/watch?v=id_1", "")
        val capped = YouTubeAudioExtractor.capPlaylistUrls(raw)
        assertEquals(YouTubeAudioExtractor.MAX_PLAYLIST_CACHE_ITEMS, capped.size)
        assertEquals("https://www.youtube.com/watch?v=id_1", capped.first())
    }

    @Test
    fun isYouTubePlaylistUrlDetectsPlaylistsAccurately() {
        assertTrue(YouTubeAudioExtractor.isYouTubePlaylistUrl("https://www.youtube.com/playlist?list=PL1234567890"))
        assertTrue(YouTubeAudioExtractor.isYouTubePlaylistUrl("https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=PL1234567890"))
        assertTrue(YouTubeAudioExtractor.isYouTubePlaylistUrl("https://music.youtube.com/playlist?list=OLAK5uy_1234567890"))

        assertFalse(YouTubeAudioExtractor.isYouTubePlaylistUrl("https://www.youtube.com/watch?v=jfKfPfyJRdk"))
        assertFalse(YouTubeAudioExtractor.isYouTubePlaylistUrl("https://www.youtube.com/watch?v=abc&list=PL123456"))
        assertFalse(YouTubeAudioExtractor.isYouTubePlaylistUrl("https://www.youtube.com/playlist"))
        assertFalse(YouTubeAudioExtractor.isYouTubePlaylistUrl("https://youtu.be/dQw4w9WgXcQ?list=PL1234567890"))
        assertFalse(YouTubeAudioExtractor.isYouTubePlaylistUrl("https://open.spotify.com/playlist/123"))
    }

    @Test
    fun selectResolvedAudioFromInfoPrefersProgressiveHttpAudioAndSkipsDashHls() {
        val info = StreamInfo(
            ServiceList.YouTube.serviceId,
            "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
            "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
            StreamType.VIDEO_STREAM,
            "dQw4w9WgXcQ",
            "Sample Song",
            0
        )
        info.audioStreams = listOf(
            AudioStream.Builder()
                .setId("dash-320")
                .setContent("https://example.com/dash.mpd", false)
                .setMediaFormat(MediaFormat.M4A)
                .setDeliveryMethod(DeliveryMethod.DASH)
                .setAverageBitrate(320)
                .build(),
            AudioStream.Builder()
                .setId("hls-256")
                .setContent("https://example.com/hls.m3u8", true)
                .setMediaFormat(MediaFormat.M4A)
                .setDeliveryMethod(DeliveryMethod.HLS)
                .setAverageBitrate(256)
                .build(),
            AudioStream.Builder()
                .setId("prog-128")
                .setContent("https://example.com/audio128.m4a", true)
                .setMediaFormat(MediaFormat.M4A)
                .setDeliveryMethod(DeliveryMethod.PROGRESSIVE_HTTP)
                .setAverageBitrate(128)
                .build()
        )

        val resolved = YouTubeAudioExtractor.selectResolvedAudioFromInfo(info)
        assertEquals("dQw4w9WgXcQ", resolved.id)
        assertEquals("Sample Song", resolved.title)
        assertEquals("https://example.com/audio128.m4a", resolved.streamUrl)
        assertEquals("m4a", resolved.extension)
    }

    @Test
    fun selectResolvedAudioFromInfoFallsBackToProgressiveMuxedVideoStream() {
        val info = StreamInfo(
            ServiceList.YouTube.serviceId,
            "https://www.youtube.com/watch?v=muxed123456",
            "https://www.youtube.com/watch?v=muxed123456",
            StreamType.VIDEO_STREAM,
            "muxed123456",
            "Muxed Video",
            0
        )
        info.audioStreams = listOf(
            AudioStream.Builder()
                .setId("dash-only")
                .setContent("https://example.com/dash.mpd", false)
                .setMediaFormat(MediaFormat.M4A)
                .setDeliveryMethod(DeliveryMethod.DASH)
                .setAverageBitrate(128)
                .build()
        )
        info.videoStreams = listOf(
            VideoStream.Builder()
                .setId("video-only")
                .setContent("https://example.com/video-only.mp4", true)
                .setMediaFormat(MediaFormat.MPEG_4)
                .setDeliveryMethod(DeliveryMethod.PROGRESSIVE_HTTP)
                .setIsVideoOnly(true)
                .setResolution("720p")
                .build(),
            VideoStream.Builder()
                .setId("muxed-360p")
                .setContent("https://example.com/muxed360.mp4", true)
                .setMediaFormat(MediaFormat.MPEG_4)
                .setDeliveryMethod(DeliveryMethod.PROGRESSIVE_HTTP)
                .setIsVideoOnly(false)
                .setResolution("360p")
                .build()
        )

        val resolved = YouTubeAudioExtractor.selectResolvedAudioFromInfo(info)
        assertEquals("https://example.com/muxed360.mp4", resolved.streamUrl)
        assertEquals("mp4", resolved.extension)
    }

    @Test
    fun selectResolvedAudioFromInfoThrowsExtractionExceptionWhenOnlyHlsOrDashExist() {
        val info = StreamInfo(
            ServiceList.YouTube.serviceId,
            "https://www.youtube.com/watch?v=jfKfPfyJRdk",
            "https://www.youtube.com/watch?v=jfKfPfyJRdk",
            StreamType.LIVE_STREAM,
            "jfKfPfyJRdk",
            "Live Stream",
            0
        )
        info.audioStreams = listOf(
            AudioStream.Builder()
                .setId("hls-live")
                .setContent("https://example.com/live.m3u8", true)
                .setMediaFormat(MediaFormat.M4A)
                .setDeliveryMethod(DeliveryMethod.HLS)
                .setAverageBitrate(128)
                .build()
        )
        info.videoStreams = emptyList()

        try {
            YouTubeAudioExtractor.selectResolvedAudioFromInfo(info)
            fail("Expected ExtractionException when no progressive HTTP streams exist")
        } catch (e: ExtractionException) {
            assertTrue(e.message.orEmpty().contains("Live Stream"))
        }
    }

    @Test
    fun okHttpNewPipeDownloaderSetsDefaultsPreservesExplicitHeadersAndThrows429() {
        val capturedHeaders = mutableListOf<Pair<String, String?>>()
        val capturedMediaTypes = mutableListOf<String?>()
        val responseCode = AtomicInteger(200)

        val client = OkHttpClient.Builder()
            .addInterceptor(Interceptor { chain ->
                val req = chain.request()
                capturedHeaders.add(req.header("User-Agent").orEmpty() to req.header("Accept-Language"))
                capturedMediaTypes.add(req.body?.contentType()?.toString())
                okhttp3.Response.Builder()
                    .request(req)
                    .protocol(Protocol.HTTP_1_1)
                    .code(responseCode.get())
                    .message(if (responseCode.get() == 429) "Too Many Requests" else "OK")
                    .body("{}".toResponseBody("application/json".toMediaType()))
                    .build()
            })
            .build()

        val downloader = OkHttpNewPipeDownloader(client)

        val defaultReq = Request(
            "POST",
            "https://www.youtube.com/youtubei/v1/player",
            mapOf("Content-Type" to listOf("application/json")),
            "{}".toByteArray(),
            Localization("en", "US"),
            false
        )
        val defaultResp = downloader.execute(defaultReq)
        assertEquals(200, defaultResp.responseCode())
        assertEquals(YouTubeAudioExtractor.DEFAULT_USER_AGENT, capturedHeaders[0].first)
        assertTrue(capturedHeaders[0].second.orEmpty().contains("en-US"))
        assertTrue(capturedMediaTypes[0].orEmpty().contains("application/json"))

        val explicitReq = Request(
            "GET",
            "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
            mapOf(
                "User-Agent" to listOf("CustomClient/2.0"),
                "Accept-Language" to listOf("ja-JP")
            ),
            null,
            Localization("en", "US"),
            false
        )
        downloader.execute(explicitReq)
        assertEquals("CustomClient/2.0", capturedHeaders[1].first)
        assertEquals("ja-JP", capturedHeaders[1].second)

        responseCode.set(429)
        try {
            downloader.execute(explicitReq)
            fail("Expected ReCaptchaException on HTTP 429")
        } catch (e: ReCaptchaException) {
            assertEquals("https://www.youtube.com/watch?v=dQw4w9WgXcQ", e.url)
        }
    }

    @Test
    fun resolveAudioTrackPropagatesPageNeedsReloadedErrorWithoutMasking() {
        val reloadPlayerJson = """
            {
              "playabilityStatus": {
                "status": "UNPLAYABLE",
                "reason": "The page needs to be reloaded."
              },
              "videoDetails": {
                "videoId": "jfKfPfyJRdk",
                "title": "Lofi Radio"
              }
            }
        """.trimIndent()

        YouTubeAudioExtractor.resetForTesting(
            downloaderFactory = {
                object : Downloader() {
                    override fun execute(request: Request): Response {
                        val url = request.url()
                        val body = when {
                            url.contains("/youtubei/v1/visitor_id") -> visitorIdJson()
                            url.contains("/sw.js_data") -> swJsDataJson()
                            url.contains("/youtubei/v1/player") -> reloadPlayerJson
                            url.contains("/youtubei/v1/next") -> minimalNextJson("Lofi Radio")
                            else -> "<html></html>"
                        }
                        return Response(200, "OK", emptyMap(), body, url)
                    }
                }
            }
        )

        try {
            YouTubeAudioExtractor.resolveAudioTrack("https://www.youtube.com/watch?v=jfKfPfyJRdk")
            fail("Expected ContentNotAvailableException for unplayable reload response")
        } catch (e: ContentNotAvailableException) {
            assertTrue(
                "Expected error message to mention 'The page needs to be reloaded.', got: ${e.message}",
                e.message.orEmpty().contains("The page needs to be reloaded.")
            )
        }
    }

    @Test
    fun resolveAudioTrackEndToEndThroughNewPipeResolvesProgressiveAudio() {
        val validPlayerJson = """
            {
              "playabilityStatus": {
                "status": "OK"
              },
              "streamingData": {
                "expiresInSeconds": "21540",
                "formats": [
                  {
                    "itag": 18,
                    "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=18",
                    "mimeType": "video/mp4; codecs=\"avc1.42001E, mp4a.40.2\"",
                    "bitrate": 500000,
                    "width": 640,
                    "height": 360,
                    "qualityLabel": "360p"
                  }
                ],
                "adaptiveFormats": [
                  {
                    "itag": 140,
                    "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=140",
                    "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                    "bitrate": 130000,
                    "averageBitrate": 128000,
                    "audioQuality": "AUDIO_QUALITY_MEDIUM",
                    "audioSampleRate": "44100",
                    "audioChannels": 2
                  }
                ]
              },
              "videoDetails": {
                "videoId": "dQw4w9WgXcQ",
                "title": "Test Audio Track",
                "lengthSeconds": "212",
                "channelId": "UCuAXFkgsw1L7xaCfnd5JJOw",
                "author": "Test Artist",
                "viewCount": "1000",
                "isLiveContent": false,
                "shortDescription": "Track description",
                "thumbnail": {
                  "thumbnails": [
                    { "url": "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg", "width": 480, "height": 360 }
                  ]
                }
              },
              "microformat": {
                "playerMicroformatRenderer": {
                  "publishDate": "2020-01-01",
                  "uploadDate": "2020-01-01",
                  "category": "Music",
                  "ownerChannelName": "Test Artist",
                  "ownerProfileUrl": "https://www.youtube.com/channel/UCuAXFkgsw1L7xaCfnd5JJOw",
                  "lengthSeconds": "212"
                }
              }
            }
        """.trimIndent()

        YouTubeAudioExtractor.resetForTesting(
            downloaderFactory = {
                object : Downloader() {
                    override fun execute(request: Request): Response {
                        val url = request.url()
                        val body = when {
                            url.contains("/youtubei/v1/visitor_id") -> visitorIdJson()
                            url.contains("/sw.js_data") -> swJsDataJson()
                            url.contains("/youtubei/v1/player") -> validPlayerJson
                            url.contains("/youtubei/v1/next") -> minimalNextJson("Test Audio Track")
                            else -> "<html></html>"
                        }
                        return Response(200, "OK", emptyMap(), body, url)
                    }
                }
            }
        )

        val resolved = YouTubeAudioExtractor.resolveAudioTrack("https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        assertEquals("dQw4w9WgXcQ", resolved.id)
        assertEquals("Test Audio Track", resolved.title)
        assertTrue(
            "Expected itag=140 stream URL (with optional cpn query param), got: ${resolved.streamUrl}",
            Regex("^https://rr1---sn\\.googlevideo\\.com/videoplayback\\?itag=140(&cpn=[A-Za-z0-9_-]+)?$")
                .matches(resolved.streamUrl)
        )
        assertEquals("m4a", resolved.extension)
    }

    @Test
    fun resolvePlaylistVideoUrlsExtractsStreamItemsAndCapsAtMax() {
        val itemsJson = (1..25).joinToString(",") { idx ->
            val vid = if (idx == 2) "vid00000001" else "vid%08d".format(idx)
            """
            {
              "playlistVideoRenderer": {
                "videoId": "$vid",
                "title": { "runs": [ { "text": "Track $idx" } ] },
                "shortBylineText": {
                  "runs": [
                    {
                      "text": "Uploader",
                      "navigationEndpoint": {
                        "commandMetadata": {
                          "webCommandMetadata": {
                            "url": "/channel/UC1234567890"
                          }
                        },
                        "browseEndpoint": { "browseId": "UC1234567890" }
                      }
                    }
                  ]
                },
                "lengthSeconds": "180",
                "thumbnail": {
                  "thumbnails": [
                    { "url": "https://i.ytimg.com/vi/$vid/hqdefault.jpg", "width": 480, "height": 360 }
                  ]
                }
              }
            }
            """.trimIndent()
        }

        val browseMetadataJson = """
            {
              "sidebar": {
                "playlistSidebarRenderer": {
                  "items": [
                    {
                      "playlistSidebarPrimaryInfoRenderer": {
                        "title": { "simpleText": "Test Playlist" },
                        "description": { "simpleText": "Test playlist description" },
                        "stats": [ { "simpleText": "25 videos" } ],
                        "thumbnailRenderer": {
                          "playlistVideoThumbnailRenderer": {
                            "thumbnail": {
                              "thumbnails": [
                                { "url": "https://i.ytimg.com/vi/vid00000001/hqdefault.jpg", "width": 480, "height": 360 }
                              ]
                            }
                          }
                        }
                      }
                    },
                    {
                      "playlistSidebarSecondaryInfoRenderer": {
                        "videoOwner": {
                          "videoOwnerRenderer": {
                            "title": { "simpleText": "Playlist Owner" },
                            "thumbnail": {
                              "thumbnails": [
                                { "url": "https://yt3.ggpht.com/avatar.jpg", "width": 88, "height": 88 }
                              ]
                            },
                            "navigationEndpoint": {
                              "commandMetadata": {
                                "webCommandMetadata": {
                                  "url": "/channel/UC1234567890"
                                }
                              },
                              "browseEndpoint": { "browseId": "UC1234567890" }
                            }
                          }
                        }
                      }
                    }
                  ]
                }
              }
            }
        """.trimIndent()

        val browseContinuationJson = """
            {
              "onResponseReceivedActions": [
                {
                  "reloadContinuationItemsCommand": {
                    "continuationItems": [ $itemsJson ]
                  }
                }
              ]
            }
        """.trimIndent()

        YouTubeAudioExtractor.resetForTesting(
            downloaderFactory = {
                object : Downloader() {
                    override fun execute(request: Request): Response {
                        val reqUrl = request.url()
                        val reqBody = request.dataToSend()?.toString(Charsets.UTF_8).orEmpty()
                        val respBody = when {
                            reqUrl.contains("/sw.js_data") -> swJsDataJson()
                            reqUrl.contains("fields=sidebar") || !reqBody.contains("continuation") -> browseMetadataJson
                            else -> browseContinuationJson
                        }
                        return Response(200, "OK", emptyMap(), respBody, reqUrl)
                    }
                }
            }
        )

        val urls = YouTubeAudioExtractor.resolvePlaylistVideoUrls("https://www.youtube.com/playlist?list=PL1234567890")
        assertEquals(YouTubeAudioExtractor.MAX_PLAYLIST_CACHE_ITEMS, urls.size)
        assertEquals("https://www.youtube.com/watch?v=vid00000001", urls.first())
        assertEquals(urls.distinct().size, urls.size)
    }

    @Test
    fun directStreamSourceSelectionUsesCachedFileOnHitAndStreamUrlOnMiss() {
        val dir = tempFolder.newFolder("offline_audio")
        val cachedFile = File(dir, "dQw4w9WgXcQ.m4a").apply { writeBytes(byteArrayOf(1, 2, 3, 4)) }

        val resolved = ResolvedAudio(
            id = "dQw4w9WgXcQ",
            title = "Cached Track",
            streamUrl = "https://example.com/remote.m4a",
            extension = "m4a"
        )

        val (hitSource, hitTitle) = RoutineExecutor.resolveDirectStreamSource(
            videoUrl = "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
            audioResolver = { resolved },
            cachedFileFinder = { id -> YouTubeAudioExtractor.findCachedTrackFileInDir(dir, id) },
            fileUriBuilder = { f -> f.toURI().toString() }
        )
        assertEquals(cachedFile.toURI().toString(), hitSource)
        assertEquals("Cached Track", hitTitle)

        val (missSource, missTitle) = RoutineExecutor.resolveDirectStreamSource(
            videoUrl = "https://www.youtube.com/watch?v=otherVideo11",
            audioResolver = { resolved.copy(id = "otherVideo11", title = "Stream Track") },
            cachedFileFinder = { id -> YouTubeAudioExtractor.findCachedTrackFileInDir(dir, id) },
            fileUriBuilder = { f -> f.toURI().toString() }
        )
        assertEquals("https://example.com/remote.m4a", missSource)
        assertEquals("Stream Track", missTitle)
    }

    @Test
    fun resolvePlaybackQueueUrlsFallsBackToWatchUrlWhenPlaylistFailsWithVideoId() {
        val watchWithList = "https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=RDdQw4w9WgXcQ"
        val fallbackUrls = RoutineExecutor.resolvePlaybackQueueUrls(
            url = watchWithList,
            playlistResolver = { throw ExtractionException("Mix playlist unavailable") }
        )
        assertEquals(listOf(watchWithList), fallbackUrls)

        val playlistOnly = "https://www.youtube.com/playlist?list=PL1234567890"
        try {
            RoutineExecutor.resolvePlaybackQueueUrls(
                url = playlistOnly,
                playlistResolver = { throw ExtractionException("Playlist unavailable") }
            )
            fail("Expected ExtractionException for playlist-only URL")
        } catch (e: ExtractionException) {
            assertEquals("Playlist unavailable", e.message)
        }
    }

    @Test
    fun cacheTrackToOfflineDownloadsWithFirefoxUaAndReusesExistingFile() {
        val dir = tempFolder.newFolder("cache_success")
        val callCount = AtomicInteger(0)
        var observedUa: String? = null
        val payload = ByteArray(1024) { (it % 127).toByte() }

        val client = OkHttpClient.Builder()
            .addInterceptor(Interceptor { chain ->
                callCount.incrementAndGet()
                val req = chain.request()
                observedUa = req.header("User-Agent")
                okhttp3.Response.Builder()
                    .request(req)
                    .protocol(Protocol.HTTP_1_1)
                    .code(200)
                    .message("OK")
                    .body(payload.toResponseBody("audio/mp4".toMediaType()))
                    .build()
            })
            .build()
        YouTubeAudioExtractor.resetForTesting(httpClient = client)

        val resolved = ResolvedAudio(
            id = "track01",
            title = "Track One",
            streamUrl = "https://example.com/audio.m4a",
            extension = "m4a"
        )

        val first = YouTubeAudioExtractor.cacheTrackToOfflineInDir(
            dir = dir,
            resolved = resolved,
            isCancelled = { false },
            fileUriBuilder = { it.toURI().toString() }
        )
        assertEquals(1, callCount.get())
        assertEquals(YouTubeAudioExtractor.DEFAULT_USER_AGENT, observedUa)
        assertEquals("Track One", first.name)
        val cachedFile = File(dir, "track01.m4a")
        assertTrue(cachedFile.exists())
        assertEquals(payload.size.toLong(), cachedFile.length())
        assertFalse(File(dir, "track01.m4a.tmp").exists())

        val second = YouTubeAudioExtractor.cacheTrackToOfflineInDir(
            dir = dir,
            resolved = resolved,
            isCancelled = { false },
            fileUriBuilder = { it.toURI().toString() }
        )
        assertEquals(1, callCount.get())
        assertEquals(first.uri, second.uri)
    }

    @Test
    fun cacheTrackToOfflineCleansUpTempFileOnCancellationAndHttpError() {
        val dir = tempFolder.newFolder("cache_cleanup")
        val statusCode = AtomicInteger(200)
        val client = OkHttpClient.Builder()
            .addInterceptor(Interceptor { chain ->
                val req = chain.request()
                val bodyBytes = if (statusCode.get() == 200) ByteArray(16 * 1024) { 7 } else ByteArray(0)
                okhttp3.Response.Builder()
                    .request(req)
                    .protocol(Protocol.HTTP_1_1)
                    .code(statusCode.get())
                    .message("Status ${statusCode.get()}")
                    .body(bodyBytes.toResponseBody("audio/mp4".toMediaType()))
                    .build()
            })
            .build()
        YouTubeAudioExtractor.resetForTesting(httpClient = client)

        val resolved = ResolvedAudio(
            id = "cancel01",
            title = "Cancel Track",
            streamUrl = "https://example.com/cancel.m4a",
            extension = "m4a"
        )

        try {
            YouTubeAudioExtractor.cacheTrackToOfflineInDir(
                dir = dir,
                resolved = resolved,
                isCancelled = { true },
                fileUriBuilder = { it.toURI().toString() }
            )
            fail("Expected CancellationException")
        } catch (_: CancellationException) {
        }
        assertFalse(File(dir, "cancel01.m4a").exists())
        assertFalse(File(dir, "cancel01.m4a.tmp").exists())

        statusCode.set(403)
        try {
            YouTubeAudioExtractor.cacheTrackToOfflineInDir(
                dir = dir,
                resolved = resolved.copy(id = "http403"),
                isCancelled = { false },
                fileUriBuilder = { it.toURI().toString() }
            )
            fail("Expected IOException on HTTP 403")
        } catch (e: IOException) {
            assertTrue(e.message.orEmpty().contains("403"))
        }
        assertFalse(File(dir, "http403.m4a").exists())
        assertFalse(File(dir, "http403.m4a.tmp").exists())
    }

    @Test
    fun findCachedTrackFileAndDeleteIfPrivateCacheFileBehaveSafely() {
        val dir = tempFolder.newFolder("offline_audio")
        val otherDir = tempFolder.newFolder("offline_audio_other")

        val emptyFile = File(dir, "vid1.m4a").apply { createNewFile() }
        assertNull(YouTubeAudioExtractor.findCachedTrackFileInDir(dir, "vid1"))
        emptyFile.delete()

        val validOpus = File(dir, "vid1.opus").apply { writeBytes(byteArrayOf(1, 2, 3)) }
        val outsideFile = File(otherDir, "vid1.opus").apply { writeBytes(byteArrayOf(1, 2, 3)) }

        assertEquals(validOpus.absolutePath, YouTubeAudioExtractor.findCachedTrackFileInDir(dir, "vid1")?.absolutePath)

        YouTubeAudioExtractor.deleteIfPrivateCacheFileInDir(dir, outsideFile.toURI().toString())
        assertTrue("File outside offline_audio must not be deleted", outsideFile.exists())

        YouTubeAudioExtractor.deleteIfPrivateCacheFileInDir(dir, "https://example.com/vid1.opus")
        assertTrue(validOpus.exists())

        YouTubeAudioExtractor.deleteIfPrivateCacheFileInDir(dir, validOpus.toURI().toString())
        assertFalse(validOpus.exists())

        val validM4a = File(dir, "vid2.m4a").apply { writeBytes(byteArrayOf(4, 5, 6)) }
        val tripleSlashUri = "file:///" + validM4a.absolutePath.replace('\\', '/').trimStart('/')
        YouTubeAudioExtractor.deleteIfPrivateCacheFileInDir(dir, tripleSlashUri)
        assertFalse(validM4a.exists())
    }

    @Test
    fun liveYouTubeResolutionSucceedsWhenEnabled() {
        assumeTrue(
            "Live YouTube test skipped unless -Dtorchtube.liveYoutubeTest=true",
            java.lang.Boolean.getBoolean("torchtube.liveYoutubeTest")
        )
        YouTubeAudioExtractor.resetForTesting()

        val vod = YouTubeAudioExtractor.resolveAudioTrack("https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        assertEquals("dQw4w9WgXcQ", vod.id)
        assertTrue(vod.streamUrl.startsWith("http"))

        val probeClient = OkHttpClient()
        val probeReq = okhttp3.Request.Builder()
            .url(vod.streamUrl)
            .header("User-Agent", YouTubeAudioExtractor.DEFAULT_USER_AGENT)
            .header("Range", "bytes=0-1023")
            .build()
        probeClient.newCall(probeReq).execute().use { resp ->
            assertTrue(
                "Expected HTTP 200/206 for resolved live stream URL, got ${resp.code}",
                resp.code in 200..299
            )
            assertTrue("Expected non-empty audio bytes from stream URL", resp.body?.bytes()?.isNotEmpty() == true)
        }

        try {
            val defaultTrack = YouTubeAudioExtractor.resolveAudioTrack(Prefs.DEFAULT_URL)
            assertNotNull(defaultTrack.streamUrl)
        } catch (e: ExtractionException) {
            assertFalse(
                "Must not fail with 'The page needs to be reloaded.'",
                e.message.orEmpty().contains("The page needs to be reloaded.")
            )
        }

        val playlistUrls = YouTubeAudioExtractor.resolvePlaylistVideoUrls(
            "https://www.youtube.com/playlist?list=PLFgquLnL59alCl_2TQvOiD5Vgm1hCaGSI",
            maxItems = 3
        )
        assertTrue("Expected at least 1 item in live playlist", playlistUrls.isNotEmpty())
        val firstPlaylistItem = YouTubeAudioExtractor.resolveAudioTrack(playlistUrls.first())
        assertTrue(firstPlaylistItem.streamUrl.startsWith("http"))
    }

    private fun visitorIdJson(): String {
        return """{"responseContext":{"visitorData":"testVisitorData123"}}"""
    }

    private fun swJsDataJson(): String {
        return ")]}'\n[[null,null,[[[\"\",\"\",\"\",\"\",\"\",\"\",\"\",\"\",\"\",\"\",\"\",\"\",\"\",\"\",\"\",\"\",\"2.20260805.01.00\"]]]]]"
    }

    private fun minimalNextJson(title: String): String {
        return """
            {
              "contents": {
                "twoColumnWatchNextResults": {
                  "results": {
                    "results": {
                      "contents": [
                        {
                          "videoPrimaryInfoRenderer": {
                            "title": { "runs": [ { "text": "$title" } ] },
                            "viewCount": {
                              "videoViewCountRenderer": {
                                "viewCount": { "simpleText": "1,000 views" }
                              }
                            },
                            "dateText": { "simpleText": "Jan 1, 2020" }
                          }
                        },
                        {
                          "videoSecondaryInfoRenderer": {
                            "owner": {
                              "videoOwnerRenderer": {
                                "title": {
                                  "runs": [
                                    {
                                      "text": "Test Artist",
                                      "navigationEndpoint": {
                                        "browseEndpoint": { "browseId": "UCuAXFkgsw1L7xaCfnd5JJOw" }
                                      }
                                    }
                                  ]
                                }
                              }
                            }
                          }
                        }
                      ]
                    }
                  }
                }
              }
            }
        """.trimIndent()
    }
}
