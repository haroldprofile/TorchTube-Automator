import SwiftUI

@main
public struct TorchTubeAutomatorApp: App {
    @StateObject private var appState = AppState()
    @Environment(\.scenePhase) private var scenePhase

    public init() {}

    public var body: some Scene {
        WindowGroup {
            Group {
                if AppState.isRunningUnitTests {
                    Color.clear
                } else {
                    MainTabView()
                        .environmentObject(appState)
                        .environment(\.themePalette, appState.themePalette)
                        .preferredColorScheme(appState.themePalette.colorScheme)
                        .onOpenURL { url in
                            appState.handleIncomingURL(url)
                        }
                }
            }
            .onChange(of: scenePhase) { newPhase in
                if newPhase == .active {
                    appState.onSceneDidBecomeActive()
                }
            }
        }
    }
}
