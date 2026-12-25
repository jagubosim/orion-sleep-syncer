import BackgroundTasks
import Foundation

public enum DailySyncScheduler {
    public static let taskIdentifier = "com.orionsleepsyncer.app.daily-sync"
    public static let syncedSessionIDsKey = "orion.syncedSessionIDs"
    public static let lastDailySyncKey = "orion.lastDailySyncAt"
    /// How many calendar days (inclusive, ending today) daily sync fetches from Orion and checks in Apple Health.
    public static let recentDaysToCheck = 10

    public static func sessionsInRecentWindow(
        from sessions: [SleepSession],
        endingOn referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [SleepSession] {
        let endDay = calendar.startOfDay(for: referenceDate)
        guard let startDay = calendar.date(byAdding: .day, value: -(recentDaysToCheck - 1), to: endDay) else {
            return []
        }
        return NightRangeSync.sessions(inStart: startDay, end: endDay, from: sessions, calendar: calendar)
    }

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

public enum OrionSessionSyncGuard {
    public static func isSessionActive(capturedEpoch: UInt64, currentEpoch: UInt64, hasCredentials: Bool) -> Bool {
        capturedEpoch == currentEpoch && hasCredentials
    }
}

private final class RefreshTaskBox: @unchecked Sendable {
    let task: BGAppRefreshTask
    init(_ task: BGAppRefreshTask) {
        self.task = task
    }
}
