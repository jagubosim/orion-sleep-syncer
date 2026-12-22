import SwiftUI

public struct RootTabView: View {
    @Bindable var appState: AppState

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        TabView(selection: $appState.selectedTab) {
            Tab("Tonight", systemImage: "moon.stars.fill", value: AppTab.overview) {
                OverviewView(appState: appState)
            }

            Tab("History", systemImage: "calendar.badge.clock", value: AppTab.history) {
                HistoryWindowView(appState: appState)
            }

            Tab("Sync & MCP", systemImage: "arrow.triangle.2.circlepath.circle.fill", value: AppTab.sync) {
                SyncMCPView(appState: appState)
            }
        }
        .tint(NocturnalTheme.accentCyan)
        .tabBarMinimizeBehavior(.onScrollDown)
        .preferredColorScheme(.dark)
    }
}
