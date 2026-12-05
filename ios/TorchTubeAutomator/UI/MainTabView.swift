import SwiftUI

public struct MainTabView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.themePalette) private var palette

    public init() {}

    public var body: some View {
        ZStack {
            VStack(spacing: 0) {
                heroHeader

                Divider().background(palette.outline)

                Group {
                    switch appState.selectedTab {
                    case .home:
                        HomeTabView()
                    case .control:
                        ControlTabView()
                    case .media:
                        MediaScheduleTabView()
                    case .remote:
                        RemoteTabView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider().background(palette.outline)

                bottomTabBar
            }
            .background(palette.background.ignoresSafeArea())

            if let toast = appState.toastMessage {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.85))
                        .clipShape(Capsule())
                        .padding(.horizontal, 20)
                        .padding(.bottom, 74)
                }
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.2), value: appState.toastMessage)
            }

            if appState.showUpdatingDialog {
                UpdatingDialog(
                    title: appState.updateDialogTitle,
                    versionName: appState.availableRelease?.versionName ?? AppState.appVersion,
                    percent: appState.updateDownloadPercent,
                    statusText: appState.updateDialogStatus,
                    palette: palette,
                    onCancel: {
                        appState.cancelIpaDownload()
                    }
                )
            }

            // Separate zero-size hosts avoid iOS 16 multi-.sheet conflicts on a single view node
            Color.clear
                .frame(width: 0, height: 0)
                .sheet(item: $appState.inAppWebRequest) { request in
                    InAppWebViewSheet(
                        request: request,
                        palette: palette,
                        onCancel: {
                            appState.inAppWebRequest = nil
                        },
                        onDone: {
                            appState.handleInAppWebDone(request: request)
                        }
                    )
                }

            Color.clear
                .frame(width: 0, height: 0)
                .sheet(isPresented: $appState.showQrScanner) {
                    QrScannerSheet(
                        palette: palette,
                        onScanned: { raw in
                            appState.showQrScanner = false
                            if let payload = RemoteProtocol.parsePairingQr(raw) {
                                appState.applyQrPairing(payload)
                            } else {
                                appState.remoteStatusText = "Invalid TorchTube QR code."
                                appState.showToast("Invalid TorchTube QR code.")
                            }
                        },
                        onCancel: {
                            appState.showQrScanner = false
                        }
                    )
                }

            Color.clear
                .frame(width: 0, height: 0)
                .sheet(isPresented: $appState.showShareAppDialog) {
                    ShareAppDialog(
                        palette: palette,
                        onClose: {
                            appState.showShareAppDialog = false
                        }
                    )
                }

            Color.clear
                .frame(width: 0, height: 0)
                .sheet(
                    isPresented: Binding(
                        get: { appState.downloadedIpaShareUrl != nil },
                        set: { shown in
                            if !shown {
                                appState.downloadedIpaShareUrl = nil
                            }
                        }
                    )
                ) {
                    if let url = appState.downloadedIpaShareUrl {
                        ActivityShareSheet(items: [url])
                    }
                }
        }
        .alert(
            "Update Available (\(appState.availableRelease?.tagName ?? ""))",
            isPresented: $appState.showUpdatePrompt
        ) {
            if let release = appState.availableRelease {
                if appState.canOpenAltStore {
                    Button("Open in AltStore") {
                        appState.openUpdateInAltStore(release)
                    }
                }
                Button(release.ipaDownloadUrl != nil ? "Download .ipa" : "Open Release") {
                    appState.startIpaDownload(release)
                }
            }
            Button("Later", role: .cancel) {}
        } message: {
            let notes = appState.availableRelease?.releaseNotes.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            Text(notes.isEmpty ? "A newer version of TorchTube Automator is ready." : String(notes.prefix(800)))
        }
    }

    // MARK: - Hero Header

    private var heroHeader: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ThemeTokens.icLauncherBg)
                .frame(width: 46, height: 46)
                .overlay(
                    Image("BrandLogo")
                        .resizable()
                        .scaledToFit()
                        .padding(6)
                )
                .shadow(color: Color.black.opacity(0.25), radius: 3, y: 1)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("TorchTube Automator")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(palette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    Text("v\(AppState.appVersion)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(palette.onPrimaryContainer)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(palette.primaryContainer)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }

                Text(appState.heroStatusText)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(palette.accentCyan)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(palette.surfaceElevated)
                    .clipShape(Capsule())
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                appState.showShareAppDialog = true
            } label: {
                Image(systemName: "qrcode")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(palette.textPrimary)
                    .frame(width: 36, height: 36)
                    .background(palette.surfaceElevated)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(palette.outline, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .accessibilityLabel("Share App QR")

            Tactile3DButton(
                variant: appState.isRoutineRunning ? .danger : .primary,
                palette: palette,
                cornerRadius: 12,
                height: 38
            ) {
                appState.toggleRoutine()
            } label: {
                Text(appState.isRoutineRunning ? "Stop" : "Start")
                    .font(.system(size: 12, weight: .bold))
            }
            .frame(width: 66)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(palette.surface)
    }

    // MARK: - Bottom Tab Bar

    private var bottomTabBar: some View {
        HStack(spacing: 0) {
            tabItem(tab: .home, title: "Home", systemImage: "power.circle.fill")
            tabItem(tab: .control, title: "Control", systemImage: "flashlight.on.fill")
            tabItem(tab: .media, title: "Media", systemImage: "music.note.list")
            tabItem(tab: .remote, title: "Remote", systemImage: "dot.radiowaves.left.and.right")
        }
        .padding(.top, 6)
        .padding(.bottom, 6)
        .background(palette.surface)
    }

    private func tabItem(tab: MainTab, title: String, systemImage: String) -> some View {
        let selected = appState.selectedTab == tab
        return Button {
            appState.selectedTab = tab
        } label: {
            VStack(spacing: 3) {
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: selected ? .bold : .medium))
            }
            .foregroundColor(selected ? palette.primary : palette.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(
                Group {
                    if selected {
                        Capsule()
                            .fill(palette.primaryContainer.opacity(0.6))
                            .padding(.horizontal, 12)
                    }
                }
            )
        }
        .buttonStyle(.plain)
    }
}
