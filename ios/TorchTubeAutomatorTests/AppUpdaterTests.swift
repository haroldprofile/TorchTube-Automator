import XCTest
@testable import TorchTubeAutomator

final class AppUpdaterTests: XCTestCase {

    func testIsNewerVersionHandlesSemverAndPreReleaseTags() {
        XCTAssertTrue(AppUpdater.isNewerVersion(latestTag: "v2.3.0", currentVersion: "2.2.0"))
        XCTAssertTrue(AppUpdater.isNewerVersion(latestTag: "2.10.0", currentVersion: "2.2.0"))
        XCTAssertTrue(AppUpdater.isNewerVersion(latestTag: "v3.0.0", currentVersion: "2.9.9"))
        XCTAssertTrue(AppUpdater.isNewerVersion(latestTag: "v2.3.0-beta.1", currentVersion: "2.2.0"))
        XCTAssertTrue(AppUpdater.isNewerVersion(latestTag: "V2.5.1", currentVersion: "2.5.0"))

        XCTAssertFalse(AppUpdater.isNewerVersion(latestTag: "v2.3.0", currentVersion: "2.3.0"))
        XCTAssertFalse(AppUpdater.isNewerVersion(latestTag: "v2.2.0", currentVersion: "2.3.0"))
        XCTAssertFalse(AppUpdater.isNewerVersion(latestTag: "", currentVersion: "2.3.0"))
        XCTAssertFalse(AppUpdater.isNewerVersion(latestTag: "v2.5.0", currentVersion: ""))
    }

    func testParseReleaseJsonExtractsTagNotesAndIpaUrl() {
        let json = """
        {
          "html_url": "https://github.com/haroldprofile/TorchTube-Automator/releases/tag/v2.5.0",
          "tag_name": "v2.5.0",
          "body": "Added iOS support\\n- Auto-check on launch\\n- \\"One-tap\\" IPA install",
          "assets": [
            {
              "name": "notes.txt",
              "browser_download_url": "https://github.com/haroldprofile/TorchTube-Automator/releases/download/v2.5.0/notes.txt"
            },
            {
              "name": "TorchTubeAutomator-v2.5.0.apk",
              "browser_download_url": "https://github.com/haroldprofile/TorchTube-Automator/releases/download/v2.5.0/TorchTubeAutomator-v2.5.0.apk"
            },
            {
              "name": "TorchTubeAutomator-v2.5.0.ipa",
              "browser_download_url": "https://github.com/haroldprofile/TorchTube-Automator/releases/download/v2.5.0/TorchTubeAutomator-v2.5.0.ipa?download=1"
            }
          ]
        }
        """

        let info = AppUpdater.parseReleaseJson(json)
        XCTAssertNotNil(info)
        XCTAssertEqual("v2.5.0", info?.tagName)
        XCTAssertEqual("2.5.0", info?.versionName)
        XCTAssertEqual(
            "https://github.com/haroldprofile/TorchTube-Automator/releases/download/v2.5.0/TorchTubeAutomator-v2.5.0.ipa?download=1",
            info?.ipaDownloadUrl
        )
        XCTAssertTrue(info?.releaseNotes.contains("\"One-tap\" IPA install") == true)
    }

    func testParseReleaseJsonHandlesMissingIpaOrInvalidJson() {
        let noIpaJson = """
        {
          "tag_name": "V2.5.0",
          "html_url": "",
          "body": "Source release only",
          "assets": [
            {
              "name": "app.apk",
              "browser_download_url": "https://github.com/haroldprofile/TorchTube-Automator/releases/download/v2.5.0/app.apk"
            }
          ]
        }
        """

        let parsed = AppUpdater.parseReleaseJson(noIpaJson)
        XCTAssertNotNil(parsed)
        XCTAssertEqual("2.5.0", parsed?.versionName)
        XCTAssertEqual("https://github.com/haroldprofile/TorchTube-Automator/releases", parsed?.htmlUrl)
        XCTAssertNil(parsed?.ipaDownloadUrl)
        XCTAssertNil(AppUpdater.parseReleaseJson("{}"))
        XCTAssertNil(AppUpdater.parseReleaseJson("not json"))
    }

    func testDirectIpaDownloadUrlAndAltStoreUrlBuilder() {
        XCTAssertTrue(
            AppUpdater.directIpaDownloadUrl.hasSuffix(
                "/releases/latest/download/TorchTubeAutomator-latest.ipa"
            )
        )
        XCTAssertEqual(12 * 60 * 60 * 1000, AppUpdater.autoCheckIntervalMs)

        let altUrl = AppUpdater.altStoreInstallURL(for: AppUpdater.directIpaDownloadUrl)
        XCTAssertNotNil(altUrl)
        XCTAssertEqual("altstore", altUrl?.scheme)
        XCTAssertEqual("install", altUrl?.host)
        XCTAssertTrue(altUrl?.absoluteString.hasPrefix("altstore://install?url=") == true)
        XCTAssertTrue(altUrl?.absoluteString.contains("TorchTubeAutomator-latest.ipa") == true)

        XCTAssertEqual("2.5.0_beta", AppUpdater.sanitizeVersionFileName("..2.5.0 beta.."))
        XCTAssertEqual("latest", AppUpdater.sanitizeVersionFileName("...---___"))
    }

    func testFetchLatestReleaseHandlesUpdateUpToDateAndErrors() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockUpdaterURLProtocol.self]
        let session = URLSession(configuration: config)

        MockUpdaterURLProtocol.handler = { _ in
            let body = """
            {
              "tag_name": "v2.6.0",
              "html_url": "https://github.com/haroldprofile/TorchTube-Automator/releases/tag/v2.6.0",
              "body": "Bug fixes",
              "assets": [
                {
                  "browser_download_url": "https://github.com/haroldprofile/TorchTube-Automator/releases/download/v2.6.0/TorchTubeAutomator-v2.6.0.ipa"
                }
              ]
            }
            """
            let response = HTTPURLResponse(
                url: URL(string: AppUpdater.latestReleaseUrl)!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, Data(body.utf8))
        }

        let available = await AppUpdater.fetchLatestRelease(currentVersion: "2.5.0", session: session)
        guard case .updateAvailable(let info) = available else {
            return XCTFail("Expected .updateAvailable, got \(available)")
        }
        XCTAssertEqual("2.6.0", info.versionName)

        let upToDate = await AppUpdater.fetchLatestRelease(currentVersion: "2.6.0", session: session)
        XCTAssertEqual(.upToDate(currentVersion: "2.6.0"), upToDate)

        MockUpdaterURLProtocol.handler = { _ in
            let response = HTTPURLResponse(
                url: URL(string: AppUpdater.latestReleaseUrl)!,
                statusCode: 404,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, Data())
        }
        let notFound = await AppUpdater.fetchLatestRelease(currentVersion: "2.5.0", session: session)
        XCTAssertEqual(.error(message: "No GitHub releases published yet."), notFound)

        MockUpdaterURLProtocol.handler = { _ in
            let response = HTTPURLResponse(
                url: URL(string: AppUpdater.latestReleaseUrl)!,
                statusCode: 503,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, Data())
        }
        let serverError = await AppUpdater.fetchLatestRelease(currentVersion: "2.5.0", session: session)
        XCTAssertEqual(.error(message: "Update check failed (HTTP 503)."), serverError)

        MockUpdaterURLProtocol.handler = nil
    }

    func testPrefsLastUpdateCheckMsRoundTrip() {
        let suiteName = "com.torchtube.automator.updater.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefs = Prefs(userDefaults: defaults)
        XCTAssertEqual(0, prefs.lastUpdateCheckMs)
        let nowMs: Int64 = 1_765_000_000_123
        prefs.lastUpdateCheckMs = nowMs
        XCTAssertEqual(nowMs, Prefs(userDefaults: defaults).lastUpdateCheckMs)
    }
}

private final class MockUpdaterURLProtocol: URLProtocol {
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
