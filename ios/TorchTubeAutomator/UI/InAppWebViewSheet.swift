import SwiftUI
import WebKit

public struct InAppWebViewSheet: View {
    public let request: InAppWebSessionRequest
    public let palette: ThemePalette
    public let onCancel: () -> Void
    public let onDone: () -> Void

    @State private var currentUrlText: String
    @State private var progress: Double = 0.0
    @State private var isLoading: Bool = true
    @State private var reloadTrigger: UUID = UUID()
    @State private var sessionClearedNotice: String?

    public init(
        request: InAppWebSessionRequest,
        palette: ThemePalette,
        onCancel: @escaping () -> Void,
        onDone: @escaping () -> Void
    ) {
        self.request = request
        self.palette = palette
        self.onCancel = onCancel
        self.onDone = onDone
        _currentUrlText = State(initialValue: request.url.absoluteString)
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("Close") {
                    Task {
                        await CookieSnapshotStore.shared.syncFromWKCookieStore()
                        onCancel()
                    }
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(palette.textSecondary)

                VStack(alignment: .leading, spacing: 2) {
                    Text(headerTitle)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(palette.textPrimary)
                        .lineLimit(1)

                    Text(currentUrlText)
                        .font(.system(size: 11))
                        .foregroundColor(palette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button("Clear Session") {
                    Task {
                        await CookieSnapshotStore.shared.clearWKSession()
                        sessionClearedNotice = "In-app session cookies cleared."
                        reloadTrigger = UUID()
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(palette.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(palette.outline, lineWidth: 1)
                )

                Button("Done") {
                    Task {
                        await CookieSnapshotStore.shared.syncFromWKCookieStore()
                        onDone()
                    }
                }
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(palette.onPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(palette.primary)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(palette.surface)

            if isLoading && progress < 1.0 {
                ProgressView(value: max(0.05, min(progress, 1.0)))
                    .progressViewStyle(.linear)
                    .tint(palette.primary)
            }

            if request.mode == .signIn {
                Text("Sign in to your account, then tap Done to return and retry playback or caching.")
                    .font(.system(size: 12))
                    .foregroundColor(palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(palette.surfaceElevated)
            }

            if let notice = sessionClearedNotice {
                Text(notice)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(palette.accentCyan)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(palette.accentCyanContainer)
            }

            Divider().background(palette.outline)

            InAppWKWebViewRepresentable(
                initialUrl: request.url,
                reloadTrigger: reloadTrigger,
                onUrlChange: { newUrl in
                    currentUrlText = newUrl
                },
                onProgressChange: { newProgress, loading in
                    progress = newProgress
                    isLoading = loading
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(palette.background.ignoresSafeArea())
    }

    private var headerTitle: String {
        switch request.mode {
        case .signIn:
            return "\(request.platform.displayName) Sign In"
        case .playback:
            return "\(request.platform.displayName) In-App Player"
        }
    }
}

private struct InAppWKWebViewRepresentable: UIViewRepresentable {
    let initialUrl: URL
    let reloadTrigger: UUID
    let onUrlChange: (String) -> Void
    let onProgressChange: (Double, Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            initialUrl: initialUrl,
            onUrlChange: onUrlChange,
            onProgressChange: onProgressChange
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = SocialMediaExtractor.browserUserAgent
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = context.coordinator

        context.coordinator.observe(webView: webView)
        webView.load(URLRequest(url: initialUrl))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.lastReloadTrigger != reloadTrigger {
            context.coordinator.lastReloadTrigger = reloadTrigger
            uiView.load(URLRequest(url: initialUrl))
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.invalidateObservation()
        uiView.stopLoading()
        uiView.navigationDelegate = nil
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let initialUrl: URL
        let onUrlChange: (String) -> Void
        let onProgressChange: (Double, Bool) -> Void
        var lastReloadTrigger: UUID?
        private var progressObserver: NSKeyValueObservation?

        init(
            initialUrl: URL,
            onUrlChange: @escaping (String) -> Void,
            onProgressChange: @escaping (Double, Bool) -> Void
        ) {
            self.initialUrl = initialUrl
            self.onUrlChange = onUrlChange
            self.onProgressChange = onProgressChange
        }

        deinit {
            invalidateObservation()
        }

        func observe(webView: WKWebView) {
            invalidateObservation()
            progressObserver = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                let pct = view.estimatedProgress
                let loading = view.isLoading
                DispatchQueue.main.async {
                    self?.onProgressChange(pct, loading)
                }
            }
        }

        func invalidateObservation() {
            progressObserver?.invalidate()
            progressObserver = nil
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url,
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            if let urlStr = webView.url?.absoluteString, !urlStr.isEmpty {
                DispatchQueue.main.async {
                    self.onUrlChange(urlStr)
                    self.onProgressChange(max(webView.estimatedProgress, 0.1), true)
                }
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if let urlStr = webView.url?.absoluteString, !urlStr.isEmpty {
                DispatchQueue.main.async {
                    self.onUrlChange(urlStr)
                    self.onProgressChange(1.0, false)
                }
            }
            Task { @MainActor in
                await CookieSnapshotStore.shared.syncFromWKCookieStore(
                    webView.configuration.websiteDataStore.httpCookieStore
                )
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async {
                self.onProgressChange(1.0, false)
            }
        }
    }
}
