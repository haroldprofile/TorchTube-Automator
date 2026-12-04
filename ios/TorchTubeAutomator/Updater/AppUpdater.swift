import Foundation

#if canImport(UIKit)
import UIKit
#endif

public struct ReleaseInfo: Equatable, Sendable {
    public let tagName: String
    public let versionName: String
    public let releaseNotes: String
    public let htmlUrl: String
    public let ipaDownloadUrl: String?

    public init(
        tagName: String,
        versionName: String,
        releaseNotes: String,
        htmlUrl: String,
        ipaDownloadUrl: String?
    ) {
        self.tagName = tagName
        self.versionName = versionName
        self.releaseNotes = releaseNotes
        self.htmlUrl = htmlUrl
        self.ipaDownloadUrl = ipaDownloadUrl
    }
}

public enum UpdateCheckResult: Equatable, Sendable {
    case updateAvailable(ReleaseInfo)
    case upToDate(currentVersion: String)
    case error(message: String)
}

public enum AppUpdaterError: LocalizedError, Sendable {
    case invalidUrl
    case httpError(Int)
    case emptyResponse
    case fileMoveFailed

    public var errorDescription: String? {
        switch self {
        case .invalidUrl:
            return "Invalid update download URL."
        case .httpError(let code):
            return "Download failed with HTTP \(code)."
        case .emptyResponse:
            return "Empty IPA download response."
        case .fileMoveFailed:
            return "Unable to save downloaded IPA file."
        }
    }
}

public enum AppUpdater {
    public static let githubOwner = "haroldprofile"
    public static let githubRepo = "TorchTube-Automator"
    public static let latestReleaseUrl =
        "https://api.github.com/repos/\(githubOwner)/\(githubRepo)/releases/latest"
    public static let directIpaDownloadUrl =
        "https://github.com/\(githubOwner)/\(githubRepo)/releases/latest/download/TorchTubeAutomator-latest.ipa"
    public static let autoCheckIntervalMs: Int64 = 12 * 60 * 60 * 1000

    public static func isNewerVersion(latestTag: String, currentVersion: String) -> Bool {
        let latest = parseVersionTuple(latestTag)
        let current = parseVersionTuple(currentVersion)
        if latest.isEmpty || current.isEmpty { return false }
        let len = max(latest.count, current.count)
        for i in 0..<len {
            let l = i < latest.count ? latest[i] : 0
            let c = i < current.count ? current[i] : 0
            if l != c { return l > c }
        }
        return false
    }

    private static func parseVersionTuple(_ raw: String) -> [Int] {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("v") || cleaned.hasPrefix("V") {
            cleaned.removeFirst()
        }
        if let dashIdx = cleaned.firstIndex(of: "-") {
            cleaned = String(cleaned[..<dashIdx])
        }
        if cleaned.isEmpty { return [] }
        return cleaned.split(separator: ".").map { part in
            Int(String(part).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        }
    }

    public static func parseReleaseJson(_ json: String) -> ReleaseInfo? {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let tagName = (root["tag_name"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if tagName.isEmpty { return nil }

        let fallbackReleasesUrl = "https://github.com/\(githubOwner)/\(githubRepo)/releases"
        let rootHtmlUrl = (root["html_url"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var htmlUrl = fallbackReleasesUrl
        if let rootHtmlUrl = rootHtmlUrl, !rootHtmlUrl.isEmpty {
            htmlUrl = rootHtmlUrl
        }

        let body = (root["body"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        var ipaDownloadUrl: String?
        if let assets = root["assets"] as? [[String: Any]] {
            for asset in assets {
                guard let url = asset["browser_download_url"] as? String else { continue }
                let clean = url.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
                    .first?
                    .lowercased() ?? ""
                if clean.hasSuffix(".ipa") {
                    ipaDownloadUrl = url
                    break
                }
            }
        }

        var versionName = tagName
        if versionName.hasPrefix("v") || versionName.hasPrefix("V") {
            versionName.removeFirst()
        }

        return ReleaseInfo(
            tagName: tagName,
            versionName: versionName,
            releaseNotes: body,
            htmlUrl: htmlUrl,
            ipaDownloadUrl: ipaDownloadUrl
        )
    }

    public static func fetchLatestRelease(
        currentVersion: String,
        session: URLSession = .shared
    ) async -> UpdateCheckResult {
        guard let url = URL(string: latestReleaseUrl) else {
            return .error(message: "Invalid release API URL.")
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("TorchTubeAutomator/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .error(message: "Invalid response from GitHub.")
            }
            if http.statusCode == 404 {
                return .error(message: "No GitHub releases published yet.")
            }
            guard (200..<300).contains(http.statusCode) else {
                return .error(message: "Update check failed (HTTP \(http.statusCode)).")
            }
            let json = String(data: data, encoding: .utf8) ?? ""
            guard let release = parseReleaseJson(json) else {
                return .error(message: "Invalid release response from GitHub.")
            }
            if isNewerVersion(latestTag: release.versionName, currentVersion: currentVersion) {
                return .updateAvailable(release)
            } else {
                return .upToDate(currentVersion: currentVersion)
            }
        } catch {
            return .error(message: error.localizedDescription.isEmpty ? "Unable to reach GitHub." : error.localizedDescription)
        }
    }

    public static func sanitizeVersionFileName(_ versionName: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
        let mapped = versionName.unicodeScalars.map { scalar -> Character in
            allowed.contains(scalar) ? Character(scalar) : "_"
        }
        let result = String(mapped).trimmingCharacters(in: CharacterSet(charactersIn: "._-"))
        return result.isEmpty ? "latest" : String(result.prefix(64))
    }

    public static func downloadIpa(
        from downloadUrl: String,
        versionName: String,
        onProgress: @escaping @Sendable (Int) -> Void
    ) async throws -> URL {
        guard let url = URL(string: downloadUrl) else {
            throw AppUpdaterError.invalidUrl
        }

        let fm = FileManager.default
        let cachesDir = fm.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let updatesDir = cachesDir.appendingPathComponent("updates", isDirectory: true)
        if !fm.fileExists(atPath: updatesDir.path) {
            try fm.createDirectory(at: updatesDir, withIntermediateDirectories: true)
        }
        let safeVersion = sanitizeVersionFileName(versionName)
        let finalFile = updatesDir.appendingPathComponent("TorchTubeAutomator-v\(safeVersion).ipa")

        let coordinator = IpaDownloadCoordinator(destinationUrl: finalFile, onProgress: onProgress)
        return try await coordinator.start(url: url)
    }

    public static func altStoreInstallURL(for ipaUrlString: String) -> URL? {
        guard let encoded = ipaUrlString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return nil
        }
        return URL(string: "altstore://install?url=\(encoded)")
    }

    #if canImport(UIKit)
    @MainActor
    public static func canOpenAltStore() -> Bool {
        guard let probe = URL(string: "altstore://") else { return false }
        return UIApplication.shared.canOpenURL(probe)
    }
    #endif
}

private final class IpaDownloadCoordinator: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destinationUrl: URL
    private let onProgress: @Sendable (Int) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private var lastReportedPercent = -2
    private var session: URLSession?
    private var downloadTask: URLSessionDownloadTask?
    private var isCancelled = false
    private let lock = NSLock()

    init(destinationUrl: URL, onProgress: @escaping @Sendable (Int) -> Void) {
        self.destinationUrl = destinationUrl
        self.onProgress = onProgress
        super.init()
    }

    func start(url: URL) async throws -> URL {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                lock.lock()
                if isCancelled || Task.isCancelled {
                    isCancelled = true
                    lock.unlock()
                    cont.resume(throwing: CancellationError())
                    return
                }
                self.continuation = cont
                let config = URLSessionConfiguration.default
                config.timeoutIntervalForRequest = 30
                config.timeoutIntervalForResource = 300
                let urlSession = URLSession(configuration: config, delegate: self, delegateQueue: nil)
                self.session = urlSession
                var request = URLRequest(url: url)
                request.setValue("TorchTubeAutomator", forHTTPHeaderField: "User-Agent")
                let task = urlSession.downloadTask(with: request)
                self.downloadTask = task
                lock.unlock()

                task.resume()
            }
        } onCancel: {
            self.cancel()
        }
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let task = downloadTask
        downloadTask = nil
        let cont = continuation
        continuation = nil
        let urlSession = session
        session = nil
        lock.unlock()

        task?.cancel()
        urlSession?.invalidateAndCancel()
        cont?.resume(throwing: CancellationError())
    }

    private func finish(with result: Result<URL, Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        downloadTask = nil
        let urlSession = session
        session = nil
        lock.unlock()

        urlSession?.finishTasksAndInvalidate()
        switch result {
        case .success(let url):
            cont?.resume(returning: url)
        case .failure(let error):
            cont?.resume(throwing: error)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let shouldReportPercent: Int?
        lock.lock()
        if isCancelled {
            shouldReportPercent = nil
        } else if totalBytesExpectedToWrite > 0 {
            let pct = Int(min(max((totalBytesWritten * 100) / totalBytesExpectedToWrite, 0), 100))
            if pct != lastReportedPercent {
                lastReportedPercent = pct
                shouldReportPercent = pct
            } else {
                shouldReportPercent = nil
            }
        } else if lastReportedPercent != -1 {
            lastReportedPercent = -1
            shouldReportPercent = -1
        } else {
            shouldReportPercent = nil
        }
        lock.unlock()

        if let pct = shouldReportPercent {
            onProgress(pct)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        lock.lock()
        let cancelled = isCancelled
        lock.unlock()
        if cancelled {
            finish(with: .failure(CancellationError()))
            return
        }

        if let http = downloadTask.response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            finish(with: .failure(AppUpdaterError.httpError(http.statusCode)))
            return
        }

        let fm = FileManager.default
        do {
            if fm.fileExists(atPath: destinationUrl.path) {
                try fm.removeItem(at: destinationUrl)
            }
            try fm.moveItem(at: location, to: destinationUrl)
            onProgress(100)
            finish(with: .success(destinationUrl))
        } catch {
            finish(with: .failure(AppUpdaterError.fileMoveFailed))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                finish(with: .failure(CancellationError()))
            } else {
                finish(with: .failure(error))
            }
        }
    }
}
