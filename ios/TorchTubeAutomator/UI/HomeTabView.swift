import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

public struct HomeTabView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.themePalette) private var palette
    @State private var isGlowing: Bool = false

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            Spacer()

            Text(appState.isRoutineRunning ? "ACTIVE • ON" : "STANDBY • OFF")
                .font(.system(size: 12, weight: .bold))
                .tracking(1.4)
                .foregroundColor(appState.isRoutineRunning ? palette.primary : palette.textSecondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(palette.surfaceElevated)
                .overlay(
                    Capsule()
                        .stroke(
                            appState.isRoutineRunning ? palette.primary.opacity(0.45) : palette.outline,
                            lineWidth: 1
                        )
                )
                .clipShape(Capsule())

            ZStack {
                // Ambient breathing glow halo when ON
                Circle()
                    .fill(
                        RadialGradient(
                            gradient: Gradient(colors: [
                                Color(red: 1.0, green: 0.624, blue: 0.11).opacity(0.55),
                                Color(red: 1.0, green: 0.624, blue: 0.11).opacity(0.18),
                                Color.clear
                            ]),
                            center: .center,
                            startRadius: 36,
                            endRadius: 128
                        )
                    )
                    .frame(width: 256, height: 256)
                    .scaleEffect(appState.isRoutineRunning ? (isGlowing ? 1.07 : 0.94) : 0.85)
                    .opacity(appState.isRoutineRunning ? (isGlowing ? 1.0 : 0.6) : 0.0)
                    .animation(
                        appState.isRoutineRunning
                            ? .easeInOut(duration: 1.5).repeatForever(autoreverses: true)
                            : .easeOut(duration: 0.25),
                        value: isGlowing
                    )
                    .animation(.easeInOut(duration: 0.25), value: appState.isRoutineRunning)

                // Outer recessed socket bezel
                Circle()
                    .fill(Color.black.opacity(0.16))
                    .overlay(
                        Circle()
                            .stroke(palette.outline.opacity(0.65), lineWidth: 1.5)
                    )
                    .frame(width: 214, height: 214)

                // Giant 3D tactile circular ON/OFF button
                Button {
                    #if canImport(UIKit)
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    #endif
                    appState.toggleRoutine()
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "power")
                            .font(.system(size: 50, weight: .bold))
                        Text(appState.isRoutineRunning ? "ON" : "OFF")
                            .font(.system(size: 18, weight: .heavy))
                            .tracking(2.0)
                    }
                    .foregroundColor(
                        appState.isRoutineRunning
                            ? Color(red: 0.102, green: 0.063, blue: 0.0)
                            : Color(red: 0.80, green: 0.84, blue: 0.89)
                    )
                }
                .buttonStyle(Tactile3DPowerButtonStyle(isOn: appState.isRoutineRunning))
                .accessibilityLabel(appState.isRoutineRunning ? "Turn TorchTube OFF" : "Turn TorchTube ON")
            }
            .frame(width: 256, height: 256)
            .padding(.top, 22)
            .padding(.bottom, 18)

            Text(appState.isRoutineRunning ? "Tap to turn OFF" : "Tap to turn ON")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(palette.textPrimary)

            Text(modeSummary)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(palette.textSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.top, 6)
                .padding(.horizontal, 28)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            isGlowing = appState.isRoutineRunning
        }
        .onChange(of: appState.isRoutineRunning) { running in
            isGlowing = running
        }
    }

    private var modeSummary: String {
        let mode = appState.prefs.routineActionMode
        let modeLabel = mode.displayName
        if appState.isRoutineRunning, !appState.currentTrackTitle.isEmpty {
            return "\(modeLabel) • \(appState.currentTrackTitle)"
        }
        if mode.includesMedia {
            let active = appState.prefs.activePlaylist()
            if !active.tracks.isEmpty {
                return "\(modeLabel) • \(active.name)"
            }
        }
        return modeLabel
    }
}

private struct Tactile3DPowerButtonStyle: ButtonStyle {
    let isOn: Bool

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let ledgeColor: Color = isOn
            ? Color(red: 0.65, green: 0.28, blue: 0.02)
            : Color(red: 0.05, green: 0.08, blue: 0.14)
        let domeTop: Color = isOn
            ? Color(red: 1.0, green: 0.82, blue: 0.42)
            : Color(red: 0.20, green: 0.27, blue: 0.41)
        let domeMid: Color = isOn
            ? Color(red: 1.0, green: 0.624, blue: 0.11)
            : Color(red: 0.12, green: 0.17, blue: 0.27)
        let domeBottom: Color = isOn
            ? Color(red: 0.91, green: 0.47, blue: 0.0)
            : Color(red: 0.08, green: 0.11, blue: 0.18)
        let rimColor: Color = isOn
            ? Color(red: 1.0, green: 0.94, blue: 0.76)
            : Color(red: 0.32, green: 0.41, blue: 0.56)

        ZStack {
            // Extruded 3D pedestal base
            Circle()
                .fill(ledgeColor)
                .frame(width: 192, height: 192)
                .offset(y: 8)
                .shadow(
                    color: isOn
                        ? Color(red: 1.0, green: 0.624, blue: 0.11).opacity(pressed ? 0.3 : 0.55)
                        : Color.black.opacity(pressed ? 0.25 : 0.45),
                    radius: pressed ? 6 : 16,
                    y: pressed ? 4 : 10
                )

            // Raised / depressed sculpted 3D dome face
            Circle()
                .fill(
                    LinearGradient(
                        gradient: Gradient(colors: [domeTop, domeMid, domeBottom]),
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    Circle()
                        .stroke(rimColor, lineWidth: isOn ? 2.0 : 1.5)
                )
                .frame(width: 190, height: 190)
                .overlay(configuration.label)
                .offset(y: pressed ? 5 : 0)
                .scaleEffect(pressed ? 0.97 : 1.0)
        }
        .animation(.spring(response: 0.22, dampingFraction: 0.68), value: pressed)
        .animation(.easeInOut(duration: 0.22), value: isOn)
    }
}
