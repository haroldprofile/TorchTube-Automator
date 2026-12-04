import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

public struct MediaScheduleTabView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.themePalette) private var palette

    @State private var urlDraft: String = ""
    @State private var showFileImporter: Bool = false
    @State private var showSignInChooser: Bool = false

    private let weekdayOrder: [(label: String, weekday: Int)] = [
        ("Mon", 2),
        ("Tue", 3),
        ("Wed", 4),
        ("Thu", 5),
        ("Fri", 6),
        ("Sat", 7),
        ("Sun", 1)
    ]

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                mediaTargetCard
                localPlaylistCard
                scheduleCard
                aboutUpdatesCard
            }
            .padding(16)
        }
        .background(palette.background)
        .onAppear {
            if urlDraft.isEmpty {
                urlDraft = appState.prefs.youtubeUrl
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                appState.importLocalAudioFiles(urls: urls)
            case .failure(let error):
                appState.showToast("File import error: \(error.localizedDescription)")
            }
        }
        .confirmationDialog("In-App Sign In", isPresented: $showSignInChooser, titleVisibility: .visible) {
            Button("TikTok") {
                appState.openSignInSheet(for: .tiktok, retryCache: false)
            }
            Button("Dailymotion") {
                appState.openSignInSheet(for: .dailymotion, retryCache: false)
            }
            Button("Facebook") {
                appState.openSignInSheet(for: .facebook, retryCache: false)
            }
            Button("Close", role: .cancel) {}
        }
    }

    // MARK: - Media Target Card

    private var detectedPlatform: MediaPlatform? {
        UrlValidator.detectPlatform(urlDraft)
    }

    private var isUrlValidOrEmpty: Bool {
        let trimmed = urlDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || UrlValidator.isValidMediaUrl(trimmed)
    }

    private var mediaTargetCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Media Target (YouTube / Spotify / Social)")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(palette.textPrimary)

                Spacer()

                if let platform = detectedPlatform {
                    PlatformSourceBadge(platform: platform, size: 22)
                }
            }

            HStack(spacing: 8) {
                TextField(
                    "YouTube, Spotify, TikTok, Dailymotion, or Facebook URL",
                    text: $urlDraft
                )
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(size: 13))
                .foregroundColor(palette.textPrimary)
                .onChange(of: urlDraft) { newValue in
                    appState.prefs.youtubeUrl = newValue
                }

                if !urlDraft.isEmpty {
                    Button {
                        urlDraft = ""
                        appState.prefs.youtubeUrl = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(palette.textSecondary)
                    }
                }

                Button("Paste") {
                    #if canImport(UIKit)
                    if let pasted = UIPasteboard.general.string {
                        urlDraft = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                        appState.prefs.youtubeUrl = urlDraft
                    }
                    #endif
                }
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(palette.primary)
            }
            .padding(10)
            .background(palette.surfaceElevated)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(isUrlValidOrEmpty ? palette.outline : palette.secondary, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            if !isUrlValidOrEmpty {
                Text("Enter a valid YouTube, Spotify, TikTok, Dailymotion, or Facebook URL")
                    .font(.system(size: 11))
                    .foregroundColor(palette.secondary)
            }

            Toggle(isOn: Binding(
                get: { appState.prefs.youtubeAudioOnlyMode },
                set: { appState.prefs.youtubeAudioOnlyMode = $0 }
            )) {
                Text("Play media as background audio (works while locked)")
                    .font(.system(size: 13))
                    .foregroundColor(palette.textPrimary)
            }
            .tint(palette.primary)

            HStack(spacing: 8) {
                Button {
                    appState.prefs.youtubeUrl = urlDraft
                    appState.startOfflineCache()
                } label: {
                    Text("Cache Offline")
                        .font(.system(size: 13, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.primary)
                .foregroundColor(palette.onPrimary)
                .disabled(!appState.cacheUiState.isStartButtonEnabled)

                Button {
                    appState.prefs.youtubeUrl = urlDraft
                    appState.testMediaLink()
                } label: {
                    Text("Test Link")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.bordered)
                .tint(palette.primary)
            }

            HStack(spacing: 8) {
                Button {
                    if let platform = detectedPlatform,
                       MediaPlaybackRouter.supportsInAppSignIn(platform: platform) {
                        appState.openSignInSheet(for: platform, retryCache: false)
                    } else {
                        showSignInChooser = true
                    }
                } label: {
                    Text("In-App Sign In")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.bordered)
                .tint(palette.accentCyan)

                Button {
                    appState.prefs.youtubeUrl = urlDraft
                    appState.playMediaInApp()
                } label: {
                    Text("Play In-App")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.bordered)
                .tint(palette.accentCyan)
            }

            if appState.cacheUiState.showRow {
                cacheProgressRow
            }
        }
        .themedCard(palette)
    }

    private var cacheProgressRow: some View {
        HStack(spacing: 8) {
            if appState.cacheUiState.isAnimating {
                ProgressView()
                    .tint(palette.accentCyan)
                    .scaleEffect(0.85)
            }

            Text(appState.cacheUiState.statusText)
                .font(.system(size: 12))
                .foregroundColor(palette.accentCyan)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            if appState.cacheUiState.requiresSignIn, appState.cacheUiState.signInPlatform != nil {
                Button("Sign In") {
                    appState.openCacheSignIn()
                }
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(palette.primary)
            }

            if appState.cacheUiState.showCancelButton {
                Button("Cancel") {
                    appState.cancelOfflineCache()
                }
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(palette.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(palette.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Local Music Playlist Card

    private var localPlaylistCard: some View {
        let tracks = appState.prefs.localPlaylist

        return VStack(alignment: .leading, spacing: 10) {
            Text("Local Music Playlist")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(palette.textPrimary)

            HStack(spacing: 8) {
                Button {
                    showFileImporter = true
                } label: {
                    Text("Add Tracks")
                        .font(.system(size: 13, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.primary)
                .foregroundColor(palette.onPrimary)

                Button {
                    appState.clearPlaylist()
                } label: {
                    Text("Clear")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.bordered)
                .tint(palette.secondary)
                .disabled(tracks.isEmpty)
            }

            if tracks.isEmpty {
                Text("No tracks in playlist yet. Tap Add Tracks to build one.")
                    .font(.system(size: 12))
                    .foregroundColor(palette.textSecondary)
            } else {
                VStack(spacing: 6) {
                    ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
                        HStack(spacing: 10) {
                            PlatformSourceBadge(
                                source: PlaylistSourceResolver.resolve(track),
                                size: 20
                            )

                            Text("\(index + 1). \(track.name)")
                                .font(.system(size: 13))
                                .foregroundColor(palette.textPrimary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            Button {
                                appState.removePlaylistTrack(at: index)
                            } label: {
                                Text("✕")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(palette.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(palette.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }

            Toggle(isOn: Binding(
                get: { appState.prefs.loopPlaylist },
                set: {
                    appState.prefs.loopPlaylist = $0
                    appState.routineExecutor.invalidatePlaylist()
                }
            )) {
                Text("Loop Playlist")
                    .font(.system(size: 13))
                    .foregroundColor(palette.textPrimary)
            }
            .tint(palette.primary)

            Toggle(isOn: Binding(
                get: { appState.prefs.shufflePlaylist },
                set: {
                    appState.prefs.shufflePlaylist = $0
                    appState.routineExecutor.invalidatePlaylist()
                }
            )) {
                Text("Shuffle")
                    .font(.system(size: 13))
                    .foregroundColor(palette.textPrimary)
            }
            .tint(palette.primary)

            Toggle(isOn: Binding(
                get: { appState.prefs.alwaysUseLocalMusic },
                set: { appState.prefs.alwaysUseLocalMusic = $0 }
            )) {
                Text("Always use local playlist (skip URL)")
                    .font(.system(size: 13))
                    .foregroundColor(palette.textPrimary)
            }
            .tint(palette.primary)

            Text("Built-in Background Player (plays while locked). Auto-plays your playlist when offline, media is unavailable, or the phone is locked.")
                .font(.system(size: 12))
                .foregroundColor(palette.textSecondary)
        }
        .themedCard(palette)
    }

    // MARK: - Exact Schedule Card

    private var scheduleCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Exact Schedule")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(palette.textPrimary)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("START Routine")
                        .font(.system(size: 12))
                        .foregroundColor(palette.textSecondary)
                    DatePicker(
                        "Start Time",
                        selection: Binding(
                            get: { dateFrom(hour: appState.prefs.startHour, minute: appState.prefs.startMinute) },
                            set: { newDate in
                                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                                appState.prefs.startHour = comps.hour ?? 7
                                appState.prefs.startMinute = comps.minute ?? 0
                                appState.syncSchedule()
                            }
                        ),
                        displayedComponents: .hourAndMinute
                    )
                    .labelsHidden()
                    .tint(palette.primary)
                }

                Spacer()

                Toggle("", isOn: Binding(
                    get: { appState.prefs.startEnabled },
                    set: { appState.setStartScheduleEnabled($0) }
                ))
                .labelsHidden()
                .tint(palette.primary)
            }

            Divider().background(palette.outline)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("STOP Routine")
                        .font(.system(size: 12))
                        .foregroundColor(palette.textSecondary)
                    DatePicker(
                        "Stop Time",
                        selection: Binding(
                            get: { dateFrom(hour: appState.prefs.stopHour, minute: appState.prefs.stopMinute) },
                            set: { newDate in
                                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                                appState.prefs.stopHour = comps.hour ?? 7
                                appState.prefs.stopMinute = comps.minute ?? 30
                                appState.syncSchedule()
                            }
                        ),
                        displayedComponents: .hourAndMinute
                    )
                    .labelsHidden()
                    .tint(palette.secondary)
                }

                Spacer()

                Toggle("", isOn: Binding(
                    get: { appState.prefs.stopEnabled },
                    set: { appState.setStopScheduleEnabled($0) }
                ))
                .labelsHidden()
                .tint(palette.secondary)
            }

            Text("Repeat Days (leave all off for one-time)")
                .font(.system(size: 12))
                .foregroundColor(palette.textSecondary)
                .padding(.top, 4)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                ForEach(weekdayOrder, id: \.weekday) { item in
                    let isSelected = appState.prefs.repeatDays.contains(item.weekday)
                    Button {
                        var days = appState.prefs.repeatDays
                        if isSelected {
                            days.remove(item.weekday)
                        } else {
                            days.insert(item.weekday)
                        }
                        appState.prefs.repeatDays = days
                        appState.syncSchedule()
                    } label: {
                        Text(item.label)
                            .font(.system(size: 11, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .foregroundColor(isSelected ? palette.onPrimary : palette.textPrimary)
                            .background(isSelected ? palette.primary : palette.surfaceElevated)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(isSelected ? palette.primary : palette.outline, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            Text(appState.scheduleSummaryText())
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(palette.accentCyan)

            Text("iOS schedules local notifications (Run START / Run STOP actions) when closed and triggers automatically at the exact minute while active or listening.")
                .font(.system(size: 11))
                .foregroundColor(palette.textSecondary)
        }
        .themedCard(palette)
    }

    // MARK: - About & Updates Card

    private var aboutUpdatesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("About")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(palette.textPrimary)

            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(ThemeTokens.icLauncherBg)
                    .frame(width: 44, height: 44)
                    .overlay(
                        Image("BrandLogo")
                            .resizable()
                            .scaledToFit()
                            .padding(6)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text("TorchTube Automator")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(palette.primary)
                    Text("Version \(AppState.appVersion)")
                        .font(.system(size: 12))
                        .foregroundColor(palette.textSecondary)
                }
            }

            Text("Developed by Harold Trinidad")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(palette.textPrimary)

            Text("Automates synchronized flashlight and YouTube or local playlist playback via exact schedules, voice commands, 3-clap detection, and Wi-Fi/Bluetooth remote control.")
                .font(.system(size: 12))
                .foregroundColor(palette.textSecondary)

            HStack(spacing: 10) {
                Button {
                    appState.checkForUpdates(manual: true)
                } label: {
                    Text(appState.isCheckingUpdates ? "Checking..." : "Check Updates")
                        .font(.system(size: 13, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.primary)
                .foregroundColor(palette.onPrimary)
                .disabled(appState.isCheckingUpdates)

                Button {
                    appState.showShareAppDialog = true
                } label: {
                    Text("Share App")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.bordered)
                .tint(palette.primary)
            }

            if !appState.updateStatusText.isEmpty {
                Text(appState.updateStatusText)
                    .font(.system(size: 12))
                    .foregroundColor(palette.accentCyan)
            }
        }
        .themedCard(palette)
    }

    private func dateFrom(hour: Int, minute: Int) -> Date {
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = min(max(hour, 0), 23)
        comps.minute = min(max(minute, 0), 59)
        return Calendar.current.date(from: comps) ?? Date()
    }
}
