import SwiftUI

@main
struct OrionSleepSyncerApp: App {
    @State private var appState = AppState()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        DailySyncScheduler.register()
    }

    var body: some Scene {
        WindowGroup {
            RootTabView(appState: appState)
                .task {
                    await appState.handleAppBecameActive()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        Task { await appState.handleAppBecameActive() }
                    } else if newPhase == .background {
                        DailySyncScheduler.scheduleNextRefresh()
                    }
                }
        }
    }
}
