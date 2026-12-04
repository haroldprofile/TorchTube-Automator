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
    @State private var showCreatePlaylistAlert: Bool = false
    @State private var showRenamePlaylistAlert: Bool = false
    @State private var playlistNameDraft: String = ""
    @State private var draggingTrackUri: String? = nil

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
        .alert("Create Playlist", isPresented: $showCreatePlaylistAlert) {
            TextField("Playlist name (e.g. Workout, Chill)", text: $playlistNameDraft)
            Button("Create") {
                let trimmed = playlistNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    appState.createPlaylist(name: trimmed)
                }
                playlistNameDraft = ""
            }
            Button("Cancel", role: .cancel) {
                playlistNameDraft = ""
            }
        }
        .alert("Rename Playlist", isPresented: $showRenamePlaylistAlert) {
            TextField("Playlist name", text: $playlistNameDraft)
            Button("Save") {
                let trimmed = playlistNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    appState.renameActivePlaylist(to: trimmed)
                }
                playlistNameDraft = ""
            }
            Button("Cancel", role: .cancel) {
                playlistNameDraft = ""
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
        let allPlaylists = appState.prefs.namedPlaylists
        let activePlaylist = appState.prefs.activePlaylist()
        let tracks = activePlaylist.tracks
        let playingUri = appState.routineExecutor.currentPlayingUri

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Local Music Playlist")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(palette.textPrimary)

                Spacer()

                Text("\(tracks.count) track\(tracks.count == 1 ? "" : "s")")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(palette.onPrimaryContainer)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(palette.primaryContainer)
                    .clipShape(Capsule())

                Menu {
                    Button {
                        playlistNameDraft = ""
                        showCreatePlaylistAlert = true
                    } label: {
                        Label("New Playlist", systemImage: "plus")
                    }

                    Button {
                        playlistNameDraft = activePlaylist.name
                        showRenamePlaylistAlert = true
                    } label: {
                        Label("Rename \"\(activePlaylist.name)\"", systemImage: "pencil")
                    }

                    if !tracks.isEmpty {
                        Button(role: .destructive) {
                            appState.clearPlaylist()
                        } label: {
                            Label("Clear Tracks", systemImage: "trash")
                        }
                    }

                    if allPlaylists.count > 1 {
                        Button(role: .destructive) {
                            appState.deleteActivePlaylist()
                        } label: {
                            Label("Delete \"\(activePlaylist.name)\"", systemImage: "folder.badge.minus")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(palette.textPrimary)
                        .padding(4)
                }
            }

            // Horizontal Playlist Pill Chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(allPlaylists) { pl in
                        let isSelected = pl.id == activePlaylist.id
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                appState.selectPlaylist(id: pl.id)
                            }
                        } label: {
                            Text("\(pl.name) (\(pl.tracks.count))")
                                .font(.system(size: 12, weight: isSelected ? .bold : .medium))
                                .foregroundColor(isSelected ? palette.onPrimary : palette.textPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(isSelected ? palette.primary : palette.surfaceElevated)
                                .overlay(
                                    Capsule()
                                        .stroke(isSelected ? palette.primary : palette.outline, lineWidth: 1)
                                )
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        playlistNameDraft = ""
                        showCreatePlaylistAlert = true
                    } label: {
                        Text("+ New")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(palette.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(palette.surfaceElevated)
                            .overlay(
                                Capsule()
                                    .stroke(palette.primary.opacity(0.6), lineWidth: 1)
                            )
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 2)
            }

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

            if tracks.count > 1 {
                Text("Drag ≡ to reorder • Tap a track to play")
                    .font(.system(size: 11))
                    .foregroundColor(palette.textSecondary)
            }

            if tracks.isEmpty {
                Text("No tracks in playlist yet. Tap Add Tracks to build one.")
                    .font(.system(size: 12))
                    .foregroundColor(palette.textSecondary)
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(tracks.enumerated()), id: \.element.uri) { index, track in
                        let resolvedSource = PlaylistSourceResolver.resolve(track)
                        let isPlaying = !playingUri.isEmpty && playingUri == track.uri
                        let isDragging = draggingTrackUri == track.uri

                        HStack(spacing: 8) {
                            Image(systemName: "line.3.horizontal")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(palette.textSecondary)
                                .frame(width: 24, height: 28)

                            Text("\(index + 1)")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(palette.textSecondary)
                                .frame(width: 20, alignment: .center)

                            PlatformSourceBadge(
                                source: resolvedSource,
                                size: 22
                            )

                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.name)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(isPlaying ? palette.primary : palette.textPrimary)
                                    .lineLimit(1)

                                Text(isPlaying ? "\(sourceDisplayLabel(resolvedSource)) • Now Playing" : "\(sourceDisplayLabel(resolvedSource)) • Tap to play")
                                    .font(.system(size: 11))
                                    .foregroundColor(isPlaying ? palette.primary : palette.textSecondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            if isPlaying {
                                Text("PLAYING")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(palette.onPrimaryContainer)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(palette.primaryContainer)
                                    .clipShape(Capsule())
                            }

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
                        .padding(.vertical, 10)
                        .background(isPlaying ? palette.primaryContainer.opacity(0.45) : palette.surfaceElevated)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(isPlaying ? palette.primary : palette.outline, lineWidth: isPlaying ? 1.5 : 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .scaleEffect(isDragging ? 1.02 : 1.0)
                        .opacity(isDragging ? 0.85 : 1.0)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            appState.playPlaylistTrack(at: index)
                        }
                        .onDrag {
                            draggingTrackUri = track.uri
                            #if canImport(UIKit)
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            #endif
                            return NSItemProvider(object: track.uri as NSString)
                        }
                        .onDrop(
                            of: [UTType.plainText],
                            delegate: PlaylistTrackDropDelegate(
                                targetTrackUri: track.uri,
                                draggingTrackUri: $draggingTrackUri,
                                tracks: tracks,
                                onMove: { fromIdx, toIdx in
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                        appState.movePlaylistTrack(from: fromIdx, to: toIdx)
                                    }
                                }
                            )
                        )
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

    private func sourceDisplayLabel(_ source: PlaylistSource) -> String {
        switch source {
        case .youtube: return "YouTube"
        case .spotify: return "Spotify"
        case .tiktok: return "TikTok"
        case .dailymotion: return "Dailymotion"
        case .facebook: return "Facebook"
        case .local: return "Local Audio"
        }
    }

    private func dateFrom(hour: Int, minute: Int) -> Date {
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = min(max(hour, 0), 23)
        comps.minute = min(max(minute, 0), 59)
        return Calendar.current.date(from: comps) ?? Date()
    }
}

private struct PlaylistTrackDropDelegate: DropDelegate {
    let targetTrackUri: String
    @Binding var draggingTrackUri: String?
    let tracks: [AudioTrack]
    let onMove: @MainActor (Int, Int) -> Void

    func dropEntered(info: DropInfo) {
        guard let draggedUri = draggingTrackUri, draggedUri != targetTrackUri else { return }
        guard let fromIdx = tracks.firstIndex(where: { $0.uri == draggedUri }),
              let toIdx = tracks.firstIndex(where: { $0.uri == targetTrackUri }),
              fromIdx != toIdx else {
            return
        }
        let moveAction = onMove
        Task { @MainActor in
            moveAction(fromIdx, toIdx)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingTrackUri = nil
        return true
    }
}
