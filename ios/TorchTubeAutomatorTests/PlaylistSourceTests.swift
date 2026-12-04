import XCTest
@testable import TorchTubeAutomator

final class PlaylistSourceTests: XCTestCase {

    private var tempOfflineDir: URL!
    private var suiteName: String!
    private var testDefaults: UserDefaults!

    override func setUp() {
        super.setUp()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("TorchTubeTests_\(UUID().uuidString)", isDirectory: true)
        tempOfflineDir = base.appendingPathComponent("offline_audio", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: tempOfflineDir.appendingPathComponent("imported", isDirectory: true),
            withIntermediateDirectories: true
        )

        suiteName = "com.torchtube.automator.tests.\(UUID().uuidString)"
        testDefaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        if let tempOfflineDir = tempOfflineDir {
            try? FileManager.default.removeItem(at: tempOfflineDir.deletingLastPathComponent())
        }
        if let suiteName = suiteName {
            testDefaults?.removePersistentDomain(forName: suiteName)
        }
        testDefaults = nil
        suiteName = nil
        tempOfflineDir = nil
        super.tearDown()
    }

    func testResolvesExplicitPlatformTagsAndLocalFallback() {
        XCTAssertEqual(
            .youtube,
            PlaylistSourceResolver.resolve(AudioTrack(uri: "file:///offline/yt.m4a", name: "YT", source: "YOUTUBE"))
        )
        XCTAssertEqual(
            .spotify,
            PlaylistSourceResolver.resolve(AudioTrack(uri: "https://open.spotify.com/track/123", name: "SP", source: "spotify"))
        )
        XCTAssertEqual(
            .tiktok,
            PlaylistSourceResolver.resolve(AudioTrack(uri: "file:///offline/tt.mp4", name: "TT", source: "TIKTOK"))
        )
        XCTAssertEqual(
            .dailymotion,
            PlaylistSourceResolver.resolve(AudioTrack(uri: "file:///offline/dm.mp4", name: "DM", source: "DAILYMOTION"))
        )
        XCTAssertEqual(
            .facebook,
            PlaylistSourceResolver.resolve(AudioTrack(uri: "file:///offline/fb.mp4", name: "FB", source: "FACEBOOK"))
        )
        XCTAssertEqual(
            .local,
            PlaylistSourceResolver.resolve(AudioTrack(uri: "file:///media/external/audio/1", name: "Local", source: "LOCAL"))
        )
    }

    func testFallsBackToUriPlatformDetectionAndLocalForLegacyOrUnknownTracks() {
        XCTAssertEqual(
            .youtube,
            PlaylistSourceResolver.resolve(AudioTrack(uri: "https://youtu.be/dQw4w9WgXcQ", name: "YT Link"))
        )
        XCTAssertEqual(
            .tiktok,
            PlaylistSourceResolver.resolve(AudioTrack(uri: "https://vm.tiktok.com/ZM8abc/", name: "TT Link"))
        )
        XCTAssertEqual(
            .dailymotion,
            PlaylistSourceResolver.resolve(AudioTrack(uri: "https://dai.ly/x8abcde", name: "DM Link"))
        )
        XCTAssertEqual(
            .facebook,
            PlaylistSourceResolver.resolve(AudioTrack(uri: "https://fb.watch/abc123/", name: "FB Link"))
        )
        XCTAssertEqual(
            .local,
            PlaylistSourceResolver.resolve(AudioTrack(uri: "file:///data/user/0/app/files/offline_audio/legacy.m4a", name: "Legacy Cached"))
        )
        XCTAssertEqual(
            .local,
            PlaylistSourceResolver.resolve(AudioTrack(uri: "file:///docs/1.mp3", name: "Picked Audio", source: "UNKNOWN_SOURCE"))
        )
    }

    func testSerializerRoundTripsTaggedTracksAndDecodesLegacyTwoColumnEntries() {
        let tracks = [
            AudioTrack(uri: "file:///offline/yt1.m4a", name: "YouTube Song", source: "YOUTUBE"),
            AudioTrack(uri: "file:///offline/tt1.mp4", name: "TikTok Clip", source: "TIKTOK"),
            AudioTrack(uri: "file:///offline/dm1.mp4", name: "Dailymotion Clip", source: "DAILYMOTION"),
            AudioTrack(uri: "file:///offline/fb1.mp4", name: "Facebook Clip", source: "FACEBOOK"),
            AudioTrack(uri: "file:///media/1.mp3", name: "Local Song", source: "LOCAL")
        ]
        let encoded = PlaylistSerializer.encode(tracks)
        let decoded = PlaylistSerializer.decode(encoded)
        XCTAssertEqual(tracks, decoded)

        let legacyRaw = "file%3A%2F%2F%2Fmedia%2F99.mp3\tLegacy+Track\nfile%3A%2F%2F%2Foffline%2Fold.m4a\tOld+Cached"
        let legacyDecoded = PlaylistSerializer.decode(legacyRaw)
        XCTAssertEqual(2, legacyDecoded.count)
        XCTAssertEqual("", legacyDecoded[0].source)
        XCTAssertEqual(.local, PlaylistSourceResolver.resolve(legacyDecoded[0]))
        XCTAssertEqual(.local, PlaylistSourceResolver.resolve(legacyDecoded[1]))
    }

    func testOfflineAudioPathResolverHandlesContainerUuidRotationFallback() throws {
        let cachedFile = tempOfflineDir.appendingPathComponent("yt_12345.m4a")
        try Data("audio".utf8).write(to: cachedFile)

        let importedFile = tempOfflineDir
            .appendingPathComponent("imported", isDirectory: true)
            .appendingPathComponent("morning_mix.mp3")
        try Data("mp3".utf8).write(to: importedFile)

        // Simulate a stale path saved under an old iOS sandbox container UUID
        let staleCachedUri = "file:///var/mobile/Containers/Data/Application/OLD-UUID-1111/Library/Application%20Support/offline_audio/yt_12345.m4a"
        let resolvedCached = OfflineAudioPathResolver.resolvePlayableURL(
            for: staleCachedUri,
            offlineDir: tempOfflineDir
        )
        XCTAssertEqual(cachedFile.standardizedFileURL, resolvedCached?.standardizedFileURL)

        let staleImportedUri = "file:///var/mobile/Containers/Data/Application/OLD-UUID-2222/Library/Application%20Support/offline_audio/imported/morning_mix.mp3"
        let resolvedImported = OfflineAudioPathResolver.resolvePlayableURL(
            for: staleImportedUri,
            offlineDir: tempOfflineDir
        )
        XCTAssertEqual(importedFile.standardizedFileURL, resolvedImported?.standardizedFileURL)

        // Fallback by filename when path has no /offline_audio/ marker
        let fallbackByName = OfflineAudioPathResolver.resolvePlayableURL(
            for: "file:///some/other/dir/morning_mix.mp3",
            offlineDir: tempOfflineDir
        )
        XCTAssertEqual(importedFile.standardizedFileURL, fallbackByName?.standardizedFileURL)

        // Remote URLs pass through unchanged; missing or empty paths return nil
        XCTAssertEqual(
            URL(string: "https://example.com/stream.m4a"),
            OfflineAudioPathResolver.resolvePlayableURL(for: "https://example.com/stream.m4a", offlineDir: tempOfflineDir)
        )
        XCTAssertNil(OfflineAudioPathResolver.resolvePlayableURL(for: "   ", offlineDir: tempOfflineDir))
        XCTAssertNil(OfflineAudioPathResolver.resolvePlayableURL(for: "file:///nonexistent/missing.m4a", offlineDir: tempOfflineDir))
    }

    func testPrefsRoundTripAndLegacyLocalAudioMigration() {
        let prefs = Prefs(userDefaults: testDefaults)
        XCTAssertEqual(Prefs.defaultUrl, prefs.youtubeUrl)
        XCTAssertEqual(Prefs.defaultVoicePhrase, prefs.voicePhrase)
        XCTAssertEqual(Prefs.defaultRemotePin, prefs.remotePin)
        XCTAssertEqual(.dark, prefs.themeMode)
        XCTAssertEqual(.both, prefs.routineActionMode)
        XCTAssertEqual(.clap, prefs.listenerMode)
        XCTAssertEqual(60, prefs.clapSensitivity)
        XCTAssertEqual(70, prefs.targetVolumePercent)
        XCTAssertTrue(prefs.loopPlaylist)
        XCTAssertFalse(prefs.shufflePlaylist)

        // Legacy single-track migration to localPlaylist
        prefs.localAudioUri = "file:///offline_audio/legacy.m4a"
        prefs.localAudioName = "Legacy Song"
        XCTAssertEqual(
            [AudioTrack(uri: "file:///offline_audio/legacy.m4a", name: "Legacy Song", source: "LOCAL")],
            prefs.localPlaylist
        )

        // Round-trip clamping and custom settings
        prefs.startEnabled = true
        prefs.startHour = 25
        prefs.startMinute = -5
        prefs.repeatDays = [0, 1, 4, 8]
        prefs.clapSensitivity = 150
        prefs.targetVolumePercent = -10
        prefs.voicePhrase = "   "
        prefs.remotePin = ""
        prefs.themeMode = .pink
        prefs.routineActionMode = .flashlightOnly
        prefs.listenerMode = .voice

        let reloaded = Prefs(userDefaults: testDefaults)
        XCTAssertTrue(reloaded.startEnabled)
        XCTAssertEqual(23, reloaded.startHour)
        XCTAssertEqual(0, reloaded.startMinute)
        XCTAssertEqual([1, 4], reloaded.repeatDays)
        XCTAssertEqual(100, reloaded.clapSensitivity)
        XCTAssertEqual(0, reloaded.targetVolumePercent)
        XCTAssertEqual(Prefs.defaultVoicePhrase, reloaded.voicePhrase)
        XCTAssertEqual(Prefs.defaultRemotePin, reloaded.remotePin)
        XCTAssertEqual(.pink, reloaded.themeMode)
        XCTAssertEqual(.flashlightOnly, reloaded.routineActionMode)
        XCTAssertEqual(.voice, reloaded.listenerMode)
    }
}
