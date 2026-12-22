import SwiftUI

@main
struct OrionSleepSyncerApp: App {
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            RootTabView(appState: appState)
        }
    }
}
