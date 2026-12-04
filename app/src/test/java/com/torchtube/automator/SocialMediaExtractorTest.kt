package com.torchtube.automator

import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException
import java.util.concurrent.CancellationException

class SocialMediaExtractorTest {

    @Rule
    @JvmField
    val tempFolder = TemporaryFolder()

    @After
    fun tearDown() {
        SocialMediaExtractor.resetForTesting()
        YouTubeAudioExtractor.resetForTesting()
    }

    @Test
    fun resolvesDailymotionShortLinkAndPublicMetadataMp4() {
        val client = OkHttpClient.Builder()
            .addInterceptor(Interceptor { chain ->
                val req = chain.request()
                val url = req.url.toString()
                when {
                    url == "https://dai.ly/x8abcde" -> {
                        Response.Builder()
                            .request(req)
                            .protocol(Protocol.HTTP_1_1)
                            .code(302)
                            .message("Found")
                            .header("Location", "https://www.dailymotion.com/video/x8abcde_demo")
                            .body("".toResponseBody("text/html".toMediaType()))
                            .build()
                    }
                    url == "https://www.dailymotion.com/video/x8abcde_demo" -> {
                        Response.Builder()
                            .request(req)
                            .protocol(Protocol.HTTP_1_1)
                            .code(200)
                            .message("OK")
                            .body("<html><title>Demo</title></html>".toResponseBody("text/html".toMediaType()))
                            .build()
                    }
                    url == "https://www.dailymotion.com/player/metadata/video/x8abcde" -> {
                        val json = """
                            {
                              "title": "Dailymotion Demo",
                              "qualities": {
                                "720": [
                                  {"type": "video/mp4", "url": "https:\/\/cdn.dailymotion.com\/vod\/x8abcde_720.mp4?token=abc"}
                                ]
                              }
                            }
                        """.trimIndent()
                        Response.Builder()
                            .request(req)
                            .protocol(Protocol.HTTP_1_1)
                            .code(200)
                            .message("OK")
                            .body(json.toResponseBody("application/json".toMediaType()))
                            .build()
                    }
                    else -> throw AssertionError("Unexpected URL: $url")
                }
            })
            .build()

        val resolved = SocialMediaExtractor.resolveMedia(
            rawUrl = "https://dai.ly/x8abcde",
            platform = MediaPlatform.DAILYMOTION,
            httpClient = client,
            cookieProvider = { null }
        )

        assertEquals("dm_x8abcde", resolved.id)
        assertEquals("Dailymotion Demo", resolved.title)
        assertEquals("https://cdn.dailymotion.com/vod/x8abcde_720.mp4?token=abc", resolved.streamUrl)
        assertEquals("mp4", resolved.extension)
        assertEquals("DAILYMOTION", resolved.sourceTag)
        assertEquals("https://www.dailymotion.com/", resolved.requestHeaders["Referer"])
    }

    @Test
    fun dailymotionHlsOnlyThrowsPlatformBlockedException() {
        val client = OkHttpClient.Builder()
            .addInterceptor(Interceptor { chain ->
                val req = chain.request()
                val json = """{"title":"HLS Video","qualities":{"auto":[{"type":"application/x-mpegURL","url":"https:\/\/cdn.dailymotion.com\/hls\/master.m3u8"}]}}"""
                Response.Builder()
                    .request(req)
                    .protocol(Protocol.HTTP_1_1)
                    .code(200)
                    .message("OK")
                    .body(json.toResponseBody("application/json".toMediaType()))
                    .build()
            })
            .build()

        try {
            SocialMediaExtractor.resolveMedia(
                rawUrl = "https://www.dailymotion.com/video/x9hls12",
                platform = MediaPlatform.DAILYMOTION,
                httpClient = client,
                cookieProvider = { null }
            )
            fail("Expected PlatformBlockedException for HLS-only Dailymotion video")
        } catch (e: PlatformBlockedException) {
            assertEquals(MediaPlatform.DAILYMOTION, e.platform)
            assertTrue(e.message.contains("HLS", ignoreCase = true))
        }
    }

    @Test
    fun resolvesTikTokRedirectWithResponseCookiesAndAuthenticatedFallback() {
        val client = OkHttpClient.Builder()
            .addInterceptor(Interceptor { chain ->
                val req = chain.request()
                val url = req.url.toString()
                val cookie = req.header("Cookie").orEmpty()
                when {
                    url == "https://vm.tiktok.com/ZM8test/" -> {
                        Response.Builder()
                            .request(req)
                            .protocol(Protocol.HTTP_1_1)
                            .code(302)
                            .message("Found")
                            .header("Location", "https://www.tiktok.com/@tester/video/7300112233")
                            .header("Set-Cookie", "tt_chain_token=chain123; Path=/; HttpOnly")
                            .body("".toResponseBody("text/html".toMediaType()))
                            .build()
                    }
                    url == "https://www.tiktok.com/@tester/video/7300112233" && !cookie.contains("sessionid=secret") -> {
                        val loginHtml = """<html><body><div>Log in to TikTok</div><div class="login-modal">Sign in</div></body></html>"""
                        Response.Builder()
                            .request(req)
                            .protocol(Protocol.HTTP_1_1)
                            .code(200)
                            .message("OK")
                            .body(loginHtml.toResponseBody("text/html".toMediaType()))
                            .build()
                    }
                    url == "https://www.tiktok.com/@tester/video/7300112233" -> {
                        val html = """
                            <html><head><meta property="og:title" content="TikTok Dance" /></head>
                            <body><script>{"video":{"playAddr":"https:\/\/v16.tiktokcdn.com\/video.mp4?a=1\u0026b=2"}}</script></body></html>
                        """.trimIndent()
                        Response.Builder()
                            .request(req)
                            .protocol(Protocol.HTTP_1_1)
                            .code(200)
                            .message("OK")
                            .body(html.toResponseBody("text/html".toMediaType()))
                            .build()
                    }
                    else -> throw AssertionError("Unexpected URL: $url")
                }
            })
            .build()

        try {
            SocialMediaExtractor.resolveMedia(
                rawUrl = "https://vm.tiktok.com/ZM8test/",
                platform = MediaPlatform.TIKTOK,
                httpClient = client,
                cookieProvider = { null }
            )
            fail("Expected SignInRequiredException when unauthenticated")
        } catch (e: SignInRequiredException) {
            assertEquals(MediaPlatform.TIKTOK, e.platform)
        }

        val resolved = SocialMediaExtractor.resolveMedia(
            rawUrl = "https://vm.tiktok.com/ZM8test/",
            platform = MediaPlatform.TIKTOK,
            httpClient = client,
            cookieProvider = { "sessionid=secret" }
        )
        assertEquals("tt_7300112233", resolved.id)
        assertEquals("TikTok Dance", resolved.title)
        assertEquals("https://v16.tiktokcdn.com/video.mp4?a=1&b=2", resolved.streamUrl)
        assertEquals("TIKTOK", resolved.sourceTag)
        val forwardedCookie = resolved.requestHeaders["Cookie"].orEmpty()
        assertTrue(forwardedCookie.contains("sessionid=secret"))
        assertTrue(forwardedCookie.contains("tt_chain_token=chain123"))
    }

    @Test
    fun resolvesFacebookPublicAndLoginGatedVideosAndCachesWithHeaders() {
        val observedDownloadHeaders = LinkedHashMap<String, String>()
        val client = OkHttpClient.Builder()
            .addInterceptor(Interceptor { chain ->
                val req = chain.request()
                val url = req.url.toString()
                val cookie = req.header("Cookie").orEmpty()
                when {
                    url == "https://fb.watch/pub123/" -> {
                        Response.Builder()
                            .request(req)
                            .protocol(Protocol.HTTP_1_1)
                            .code(302)
                            .message("Found")
                            .header("Location", "https://www.facebook.com/watch/?v=445566")
                            .body("".toResponseBody("text/html".toMediaType()))
                            .build()
                    }
                    url == "https://www.facebook.com/watch/?v=445566" && !cookie.contains("c_user=42") -> {
                        val wall = """<html><body><form id="login_form">Log in to Facebook</form></body></html>"""
                        Response.Builder()
                            .request(req)
                            .protocol(Protocol.HTTP_1_1)
                            .code(200)
                            .message("OK")
                            .body(wall.toResponseBody("text/html".toMediaType()))
                            .build()
                    }
                    url == "https://www.facebook.com/watch/?v=445566" -> {
                        val html = """
                            <html>
                              <head><meta property="og:title" content="FB Reel Clip" /></head>
                              <body><script>{"playable_url_quality_hd":"https:\/\/video.fbcdn.net\/v\/hd.mp4?efg=1\u0026oh=2"}</script></body>
                            </html>
                        """.trimIndent()
                        Response.Builder()
                            .request(req)
                            .protocol(Protocol.HTTP_1_1)
                            .code(200)
                            .message("OK")
                            .body(html.toResponseBody("text/html".toMediaType()))
                            .build()
                    }
                    url == "https://video.fbcdn.net/v/hd.mp4?efg=1&oh=2" -> {
                        observedDownloadHeaders["Cookie"] = req.header("Cookie").orEmpty()
                        observedDownloadHeaders["Referer"] = req.header("Referer").orEmpty()
                        Response.Builder()
                            .request(req)
                            .protocol(Protocol.HTTP_1_1)
                            .code(200)
                            .message("OK")
                            .body(byteArrayOf(1, 2, 3, 4, 5).toResponseBody("video/mp4".toMediaType()))
                            .build()
                    }
                    else -> throw AssertionError("Unexpected URL: $url")
                }
            })
            .build()

        try {
            SocialMediaExtractor.resolveMedia(
                rawUrl = "https://fb.watch/pub123/",
                platform = MediaPlatform.FACEBOOK,
                httpClient = client,
                cookieProvider = { null }
            )
            fail("Expected SignInRequiredException for login-walled Facebook video")
        } catch (e: SignInRequiredException) {
            assertEquals(MediaPlatform.FACEBOOK, e.platform)
        }

        val resolved = SocialMediaExtractor.resolveMedia(
            rawUrl = "https://fb.watch/pub123/",
            platform = MediaPlatform.FACEBOOK,
            httpClient = client,
            cookieProvider = { targetUrl ->
                if (targetUrl.contains("facebook.com")) "c_user=42; xs=abc" else null
            }
        )
        assertEquals("fb_445566", resolved.id)
        assertEquals("FB Reel Clip", resolved.title)
        assertEquals("FACEBOOK", resolved.sourceTag)

        YouTubeAudioExtractor.resetForTesting(httpClient = client)
        val offlineDir = tempFolder.newFolder("offline_audio")
        val cachedTrack = YouTubeAudioExtractor.cacheTrackToOfflineInDir(
            dir = offlineDir,
            resolved = resolved,
            isCancelled = { false },
            fileUriBuilder = { it.toURI().toString() }
        )
        assertEquals("FACEBOOK", cachedTrack.source)
        assertTrue(observedDownloadHeaders["Cookie"].orEmpty().contains("c_user=42"))
        assertEquals("https://www.facebook.com/", observedDownloadHeaders["Referer"])

        val mp3File = File(offlineDir, "sample_mp3.mp3").apply { writeBytes(byteArrayOf(9, 8, 7)) }
        assertNotNull(YouTubeAudioExtractor.findCachedTrackFileInDir(offlineDir, "sample_mp3"))
        assertEquals(mp3File.absolutePath, YouTubeAudioExtractor.findCachedTrackFileInDir(offlineDir, "sample_mp3")?.absolutePath)
    }

    @Test
    fun defaultHttpClientDisablesAutoRedirectsForCookiePropagation() {
        assertFalse(SocialMediaExtractor.defaultHttpClient.followRedirects)
        assertFalse(SocialMediaExtractor.defaultHttpClient.followSslRedirects)
    }

    @Test
    fun dailymotionNullErrorWithLanguageSucceedsAndDeletedMessageThrowsUnavailable() {
        val successClient = OkHttpClient.Builder()
            .addInterceptor(Interceptor { chain ->
                val req = chain.request()
                val json = """
                    {
                      "error": null,
                      "language": "en",
                      "author": "creator",
                      "title": "Public Clip",
                      "qualities": {
                        "480": [{"type": "video/mp4", "url": "https:\/\/cdn.dailymotion.com\/vod\/pub_480.mp4"}]
                      }
                    }
                """.trimIndent()
                Response.Builder()
                    .request(req)
                    .protocol(Protocol.HTTP_1_1)
                    .code(200)
                    .message("OK")
                    .body(json.toResponseBody("application/json".toMediaType()))
                    .build()
            })
            .build()

        val resolved = SocialMediaExtractor.resolveMedia(
            rawUrl = "https://www.dailymotion.com/video/x8pub12",
            platform = MediaPlatform.DAILYMOTION,
            httpClient = successClient,
            cookieProvider = { null }
        )
        assertEquals("Public Clip", resolved.title)
        assertEquals("https://cdn.dailymotion.com/vod/pub_480.mp4", resolved.streamUrl)

        val deletedClient = OkHttpClient.Builder()
            .addInterceptor(Interceptor { chain ->
                val req = chain.request()
                val json = """
                    {
                      "error": {
                        "type": "not_found",
                        "message": "This video has been deleted."
                      }
                    }
                """.trimIndent()
                Response.Builder()
                    .request(req)
                    .protocol(Protocol.HTTP_1_1)
                    .code(200)
                    .message("OK")
                    .body(json.toResponseBody("application/json".toMediaType()))
                    .build()
            })
            .build()

        try {
            SocialMediaExtractor.resolveMedia(
                rawUrl = "https://www.dailymotion.com/video/x8del12",
                platform = MediaPlatform.DAILYMOTION,
                httpClient = deletedClient,
                cookieProvider = { null }
            )
            fail("Expected MediaUnavailableException for deleted Dailymotion video")
        } catch (e: MediaUnavailableException) {
            assertEquals(MediaPlatform.DAILYMOTION, e.platform)
            assertTrue(e.message.contains("deleted", ignoreCase = true))
        }
    }

    @Test
    fun redirectLoopExceedingMaxThrowsIOException() {
        var hopCount = 0
        val loopClient = OkHttpClient.Builder()
            .addInterceptor(Interceptor { chain ->
                val req = chain.request()
                hopCount++
                Response.Builder()
                    .request(req)
                    .protocol(Protocol.HTTP_1_1)
                    .code(302)
                    .message("Found")
                    .header("Location", "https://vm.tiktok.com/hop/$hopCount")
                    .body("".toResponseBody("text/html".toMediaType()))
                    .build()
            })
            .build()

        try {
            SocialMediaExtractor.resolveMedia(
                rawUrl = "https://vm.tiktok.com/ZM8loop/",
                platform = MediaPlatform.TIKTOK,
                httpClient = loopClient,
                cookieProvider = { null }
            )
            fail("Expected IOException when redirect hops exceed MAX_REDIRECTS")
        } catch (e: IOException) {
            assertTrue(e.message.orEmpty().contains("Too many redirects"))
        }
    }

    @Test
    fun skipsCoverJpegAndEmbedPagesAndPreservesApostropheInOgTitle() {
        val tikTokHtml = """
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
        """.trimIndent()
        assertEquals(
            "https://v16.tiktokcdn.com/stream.mp4?token=ok",
            SocialMediaExtractor.extractTikTokStreamUrl(tikTokHtml)
        )
        assertEquals("John's TikTok Video", SocialMediaExtractor.extractTitleFromHtml(tikTokHtml))

        val singleQuotedMetaHtml = """
            <html><head><meta content='Live "Concert" Clip' property='og:title' /></head></html>
        """.trimIndent()
        assertEquals("Live \"Concert\" Clip", SocialMediaExtractor.extractTitleFromHtml(singleQuotedMetaHtml))

        val embedClient = OkHttpClient.Builder()
            .addInterceptor(Interceptor { chain ->
                val req = chain.request()
                val url = req.url.toString()
                if (url.contains("/player/metadata/")) {
                    Response.Builder()
                        .request(req)
                        .protocol(Protocol.HTTP_1_1)
                        .code(404)
                        .message("Not Found")
                        .body("".toResponseBody("application/json".toMediaType()))
                        .build()
                } else {
                    val embedHtml = """
                        <html>
                          <head>
                            <meta property="og:title" content="Embed Page" />
                            <meta property="og:video" content="https://www.dailymotion.com/embed/video/x8abcde" />
                          </head>
                          <body><div>Unavailable</div></body>
                        </html>
                    """.trimIndent()
                    Response.Builder()
                        .request(req)
                        .protocol(Protocol.HTTP_1_1)
                        .code(200)
                        .message("OK")
                        .body(embedHtml.toResponseBody("text/html".toMediaType()))
                        .build()
                }
            })
            .build()

        try {
            SocialMediaExtractor.resolveMedia(
                rawUrl = "https://www.dailymotion.com/video/x8abcde",
                platform = MediaPlatform.DAILYMOTION,
                httpClient = embedClient,
                cookieProvider = { null }
            )
            fail("Expected MediaUnavailableException when only /embed/video/ og:video exists")
        } catch (e: MediaUnavailableException) {
            assertEquals(MediaPlatform.DAILYMOTION, e.platform)
        }
    }

    @Test
    fun resolveMediaHonorsCancellationCallback() {
        try {
            SocialMediaExtractor.resolveMedia(
                rawUrl = "https://www.tiktok.com/@creator/video/12345",
                platform = MediaPlatform.TIKTOK,
                isCancelled = { true }
            )
            fail("Expected CancellationException when isCancelled returns true")
        } catch (_: CancellationException) {
            // Expected
        }
    }
}
