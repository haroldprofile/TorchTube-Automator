import MediaPlayer
import SwiftUI

#if canImport(UIKit)
private struct SystemVolumeSliderRepresentable: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.showsRouteButton = true
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}
#endif

public struct ControlTabView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.themePalette) private var palette

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if appState.needsOnboarding {
                    onboardingCard
                }

                themeSwitcherCard
                routineModeAndActionsCard
                volumeAndFlashlightCard
                listenerCard
            }
            .padding(16)
        }
        .background(palette.background)
    }

    // MARK: - Onboarding Card

    private var onboardingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Permissions Setup Required")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(palette.primary)

                    Text("Grant these permissions so routines, torch brightness, 3-clap/voice triggers, and schedules work reliably.")
                        .font(.system(size: 12))
                        .foregroundColor(ThemeTokens.warningTextSecondary)
                }

                Spacer()

                if appState.hasAnyDeniedPermission {
                    Button("Open Settings") {
                        appState.openAppSettings()
                    }
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(palette.onPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(palette.primary)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }

            ForEach(OnboardingPermissionKind.allCases) { kind in
                let status = appState.permissionStatus(for: kind)
                if !status.isGranted {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(kind.title)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(ThemeTokens.warningTextPrimary)
                            Text(kind.description)
                                .font(.system(size: 11))
                                .foregroundColor(ThemeTokens.warningTextSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Button(status == .denied ? "Open Settings" : "Enable") {
                            appState.requestPermission(kind)
                        }
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(palette.onPrimaryContainer)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(palette.primaryContainer)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
        }
        .padding(16)
        .background(ThemeTokens.warningContainer)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(ThemeTokens.warningStroke, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Display Theme Switcher

    private var themeSwitcherCard: some View {
        HStack(spacing: 10) {
            Text("Display Theme")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(palette.textSecondary)

            HStack(spacing: 6) {
                ForEach(AppThemeMode.allCases, id: \.self) { mode in
                    let selected = appState.themeMode == mode
                    Button {
                        appState.setThemeMode(mode)
                    } label: {
                        Text(mode.displayName)
                            .font(.system(size: 12, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .foregroundColor(selected ? palette.onPrimary : palette.textPrimary)
                            .background(selected ? palette.primary : palette.surfaceElevated)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(selected ? palette.primary : palette.outline, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .themedCard(palette, cornerRadius: 16)
    }

    // MARK: - Routine Mode & Quick Actions

    private var routineModeAndActionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Routine Mode & Quick Actions")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(palette.textPrimary)

            VStack(alignment: .leading, spacing: 6) {
                Text("Routine Action Mode")
                    .font(.system(size: 12))
                    .foregroundColor(palette.textSecondary)

                HStack(spacing: 6) {
                    modeButton(title: "Both", mode: .both)
                    modeButton(title: "Media Only", mode: .mediaOnly)
                    modeButton(title: "Flashlight", mode: .flashlightOnly)
                }
            }

            HStack(spacing: 12) {
                Tactile3DButton(variant: .primary, palette: palette, height: 50) {
                    appState.startRoutine()
                } label: {
                    Text("Run START")
                }

                Tactile3DButton(variant: .danger, palette: palette, height: 50) {
                    appState.stopRoutine()
                } label: {
                    Text("Run STOP")
                }
            }

            HStack(spacing: 8) {
                Text(appState.nowPlayingSummary)
                    .font(.system(size: 12))
                    .foregroundColor(palette.textSecondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button("Prev") {
                    appState.previousTrack()
                }
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(palette.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)

                Button("Next") {
                    appState.nextTrack()
                }
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(palette.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(palette.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .themedCard(palette)
    }

    private func modeButton(title: String, mode: RoutineActionMode) -> some View {
        let selected = appState.prefs.routineActionMode == mode
        return Button {
            appState.prefs.routineActionMode = mode
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .foregroundColor(selected ? palette.onPrimary : palette.textPrimary)
                .background(selected ? palette.primary : palette.surfaceElevated)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(selected ? palette.primary : palette.outline, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Volume & Flashlight

    private var volumeAndFlashlightCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Volume & Flashlight")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(palette.textPrimary)

            HStack {
                Text("Media Volume")
                    .font(.system(size: 14))
                    .foregroundColor(palette.textPrimary)
                Spacer()
                Text("\(appState.prefs.targetVolumePercent)%")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(palette.primary)
            }

            Slider(
                value: Binding(
                    get: { Double(appState.prefs.targetVolumePercent) },
                    set: { newVal in
                        appState.setVolumePercent(Int(newVal.rounded()))
                    }
                ),
                in: 0...100,
                step: 1
            )
            .tint(palette.primary)

            Toggle(isOn: Binding(
                get: { appState.prefs.applyVolumeOnStart },
                set: { appState.prefs.applyVolumeOnStart = $0 }
            )) {
                Text("Apply this volume on START routine")
                    .font(.system(size: 13))
                    .foregroundColor(palette.textSecondary)
            }
            .tint(palette.primary)

            #if canImport(UIKit)
            VStack(alignment: .leading, spacing: 4) {
                Text("System Hardware Volume")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(palette.textSecondary)
                SystemVolumeSliderRepresentable()
                    .frame(height: 30)
            }
            .padding(10)
            .background(palette.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            #endif

            Divider().background(palette.outline)

            Toggle(isOn: Binding(
                get: { appState.isTorchOn },
                set: { appState.setTorch($0) }
            )) {
                Text("Manual Flashlight")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(palette.textPrimary)
            }
            .tint(palette.primary)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Torch Brightness (1–5)")
                        .font(.system(size: 12))
                        .foregroundColor(palette.textSecondary)
                    Spacer()
                    Text("\(appState.torchBrightness) / 5")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(palette.primary)
                }

                Slider(
                    value: Binding(
                        get: { Double(appState.torchBrightness) },
                        set: { newVal in
                            appState.setTorchBrightness(Int(newVal.rounded()))
                        }
                    ),
                    in: 1...5,
                    step: 1
                )
                .tint(palette.primary)
            }

            Text("iOS foreground notice: iOS turns off the hardware camera torch when the app moves to the background; returning to TorchTube automatically re-applies it while a routine is running.")
                .font(.system(size: 11))
                .foregroundColor(palette.textSecondary)
        }
        .themedCard(palette)
    }

    // MARK: - Acoustic & Voice Listener

    private var listenerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(
                get: { appState.isListenerEnabled },
                set: { appState.setListenerEnabled($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Acoustic & Voice Listener")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(palette.textPrimary)
                    Text(appState.listenerStatusText)
                        .font(.system(size: 12))
                        .foregroundColor(appState.isListenerEnabled ? palette.accentCyan : palette.textSecondary)
                }
            }
            .tint(palette.primary)

            HStack(spacing: 8) {
                listenerModeButton(title: "3-Clap Mode", mode: .clap)
                listenerModeButton(title: "Voice Mode", mode: .voice)
            }

            if appState.prefs.listenerMode == .clap {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("3-Clap Sensitivity")
                            .font(.system(size: 14))
                            .foregroundColor(palette.textPrimary)
                        Spacer()
                        Text("\(appState.prefs.clapSensitivity) / 100")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(palette.primary)
                    }

                    Slider(
                        value: Binding(
                            get: { Double(appState.prefs.clapSensitivity) },
                            set: { appState.prefs.clapSensitivity = Int($0.rounded()) }
                        ),
                        in: 1...100,
                        step: 1
                    )
                    .tint(palette.primary)

                    Text("3 sharp claps (200–900ms apart) toggles Start / Stop")
                        .font(.system(size: 12))
                        .foregroundColor(palette.textSecondary)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Start trigger phrase")
                        .font(.system(size: 12))
                        .foregroundColor(palette.textSecondary)

                    TextField(
                        "lights and video",
                        text: Binding(
                            get: { appState.prefs.voicePhrase },
                            set: { appState.prefs.voicePhrase = $0 }
                        )
                    )
                    .textFieldStyle(.plain)
                    .padding(10)
                    .background(palette.surfaceElevated)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(palette.outline, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .foregroundColor(palette.textPrimary)

                    Text("Say \"\(appState.prefs.voicePhrase)\" to start, \"stop routine\" / \"turn off\" to stop, \"volume up\" / \"volume down\" for sound, or \"flashlight brighter\" / \"flashlight dimmer\" for torch strength.")
                        .font(.system(size: 12))
                        .foregroundColor(palette.textSecondary)
                }
            }
        }
        .themedCard(palette)
    }

    private func listenerModeButton(title: String, mode: ListenerMode) -> some View {
        let selected = appState.prefs.listenerMode == mode
        return Button {
            appState.setListenerMode(mode)
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .foregroundColor(selected ? palette.onPrimary : palette.textPrimary)
                .background(selected ? palette.primary : palette.surfaceElevated)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(selected ? palette.primary : palette.outline, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
