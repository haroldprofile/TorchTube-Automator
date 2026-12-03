package com.torchtube.automator

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AppUpdaterTest {

    @Test
    fun isNewerVersionHandlesSemverAndPreReleaseTags() {
        assertTrue(AppUpdater.isNewerVersion("v2.3.0", "2.2.0"))
        assertTrue(AppUpdater.isNewerVersion("2.10.0", "2.2.0"))
        assertTrue(AppUpdater.isNewerVersion("v3.0.0", "2.9.9"))
        assertTrue(AppUpdater.isNewerVersion("v2.3.0-beta.1", "2.2.0"))

        assertFalse(AppUpdater.isNewerVersion("v2.3.0", "2.3.0"))
        assertFalse(AppUpdater.isNewerVersion("v2.2.0", "2.3.0"))
        assertFalse(AppUpdater.isNewerVersion("", "2.3.0"))
    }

    @Test
    fun parseReleaseJsonExtractsTagNotesAndApkUrl() {
        val json = """
            {
              "html_url": "https://github.com/haroldprofile/TorchTube-Automator/releases/tag/v2.3.0",
              "tag_name": "v2.3.0",
              "body": "Added in-app updater\n- Auto-check on launch\n- \"One-tap\" APK install",
              "assets": [
                {
                  "name": "notes.txt",
                  "browser_download_url": "https://github.com/haroldprofile/TorchTube-Automator/releases/download/v2.3.0/notes.txt"
                },
                {
                  "name": "TorchTubeAutomator-v2.3.0.apk",
                  "browser_download_url": "https://github.com/haroldprofile/TorchTube-Automator/releases/download/v2.3.0/TorchTubeAutomator-v2.3.0.apk"
                }
              ]
            }
        """.trimIndent()

        val info = AppUpdater.parseReleaseJson(json)
        assertNotNull(info)
        assertEquals("v2.3.0", info?.tagName)
        assertEquals("2.3.0", info?.versionName)
        assertEquals(
            "https://github.com/haroldprofile/TorchTube-Automator/releases/download/v2.3.0/TorchTubeAutomator-v2.3.0.apk",
            info?.apkDownloadUrl
        )
        assertTrue(info?.releaseNotes?.contains("\"One-tap\" APK install") == true)
    }

    @Test
    fun parseReleaseJsonHandlesMissingApkOrInvalidJson() {
        val noApkJson = """
            {
              "tag_name": "v2.3.0",
              "html_url": "https://github.com/haroldprofile/TorchTube-Automator/releases/tag/v2.3.0",
              "body": "Source release only",
              "assets": []
            }
        """.trimIndent()

        val parsed = AppUpdater.parseReleaseJson(noApkJson)
        assertNotNull(parsed)
        assertNull(parsed?.apkDownloadUrl)
        assertNull(AppUpdater.parseReleaseJson("{}"))
    }

    @Test
    fun directApkDownloadUrlPointsToStableLatestReleaseAsset() {
        assertTrue(
            AppUpdater.DIRECT_APK_DOWNLOAD_URL.endsWith(
                "/releases/latest/download/TorchTubeAutomator-latest.apk"
            )
        )
    }
}
