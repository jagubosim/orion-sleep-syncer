import BackgroundTasks
import Foundation

public enum DailySyncScheduler {
    public static let taskIdentifier = "com.orionsleepsyncer.app.daily-sync"
    public static let syncedSessionIDsKey = "orion.syncedSessionIDs"
    public static let lastDailySyncKey = "orion.lastDailySyncAt"

    @MainActor
    public static weak var appState: AppState?

    public static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            scheduleNextRefresh()
            let box = RefreshTaskBox(refreshTask)
            let work = Task { @MainActor in
                guard let appState else {
                    box.task.setTaskCompleted(success: false)
                    return
                }
                await appState.restorePersistedSession()
                let succeeded = await appState.performDailySync(trigger: "Background refresh")
                box.task.setTaskCompleted(success: succeeded)
            }
            refreshTask.expirationHandler = {
                work.cancel()
            }
        }
    }

    public static func scheduleNextRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 12 * 60 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    public static func loadSyncedSessionIDs() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: syncedSessionIDsKey) ?? [])
    }

    public static func saveSyncedSessionIDs(_ ids: Set<String>) {
        UserDefaults.standard.set(Array(ids), forKey: syncedSessionIDsKey)
    }

    public static func loadLastDailySyncAt() -> Date? {
        UserDefaults.standard.object(forKey: lastDailySyncKey) as? Date
    }

    public static func saveLastDailySyncAt(_ date: Date) {
        UserDefaults.standard.set(date, forKey: lastDailySyncKey)
    }
}

private final class RefreshTaskBox: @unchecked Sendable {
    let task: BGAppRefreshTask
    init(_ task: BGAppRefreshTask) {
        self.task = task
    }
}
