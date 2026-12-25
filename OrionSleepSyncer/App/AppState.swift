import Foundation
import Observation
import SwiftUI

public enum AppTab: String, Hashable, CaseIterable, Identifiable {
    case overview
    case history
    case sync

    public var id: String { rawValue }
}

@MainActor
@Observable
public final class AppState {
    // Navigation
    public var selectedTab: AppTab = .overview

    // Mode & Config
    public var connectionConfig: OrionConnectionConfig = .default
    public var rangeSyncStartDate: Date = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
    public var rangeSyncEndDate: Date = Date()
    public var lastDailySyncAt: Date?
    public var isDailySyncRunning: Bool = false

    // Live OAuth & MCP state
    public var oauthStatus: OAuthConnectionStatus = .disconnected
    public var discoveredEndpoints: DiscoveredOAuthEndpoints?
    public var mcpSessionID: String?
    public var discoveredTools: [MCPToolDefinition] = []
    public var rawInsightsJSON: String = "{}"
    public var mcpTranscript: [MCPTranscriptEntry] = []

    // Sleep sessions & sync state
    public var sessions: [SleepSession] = []
    public var selectedSessionID: String?
    public var syncedSessionIDs: Set<String> = []
    public var syncResultsBySessionID: [String: HealthKitSyncResult] = [:]
    public var syncLogs: [SyncLogEntry] = []
    public var healthKitStatus: HealthKitPermissionStatus = .notDetermined
    public var isSyncingHealthKit: Bool = false
    public var isFetchingMCP: Bool = false
    public var lastSyncBannerMessage: String?

    // Services
    private let oauthService: OrionOAuthService
    private let mcpClient: OrionMCPClient
    private let healthKitService: HealthKitSyncService
    private var orionSessionEpoch: UInt64 = 0

    public init(
        oauthService: OrionOAuthService = OrionOAuthService(),
        mcpClient: OrionMCPClient = OrionMCPClient(),
        healthKitService: HealthKitSyncService = HealthKitSyncService()
    ) {
        self.oauthService = oauthService
        self.mcpClient = mcpClient
        self.healthKitService = healthKitService
        self.healthKitStatus = healthKitService.currentPermissionStatus()
        self.syncedSessionIDs = DailySyncScheduler.loadSyncedSessionIDs()
        self.lastDailySyncAt = DailySyncScheduler.loadLastDailySyncAt()
        if oauthService.loadStoredTokens() != nil {
            self.oauthStatus = .connected(method: "Keychain Token")
        }
        self.syncLogs = [
            SyncLogEntry(
                level: .info,
                title: "Ready for Live Orion Sync",
                detail: "No nights are loaded yet. Connect Orion Sleep to pull real sessions and write them to Apple Health."
            )
        ]

        DailySyncScheduler.appState = self
        DailySyncScheduler.scheduleNextRefresh()
    }

    public var activeSession: SleepSession? {
        if let selectedSessionID,
           let match = sessions.first(where: { $0.id == selectedSessionID }) {
            return match
        }
        return sessions.first
    }

    public var sleepHistorySummary: SleepHistorySummary {
        SleepHistoryCalculator.calculate(
            sessions: sessions,
            syncedSessionIDs: syncedSessionIDs
        )
    }

    public func mappingPlan(for session: SleepSession) -> HealthKitMappingPlan {
        HealthKitMapper.buildMappingPlan(for: session)
    }

    // MARK: - Live Discovery & OAuth

    public func runLiveEndpointDiscovery() async {
        oauthStatus = .discovering
        do {
            let discovered = try await oauthService.discoverMetadata(mcpServerURLString: connectionConfig.mcpServerURL)
            self.discoveredEndpoints = discovered
            if oauthService.loadStoredTokens() != nil {
                oauthStatus = .connected(method: "OAuth 2.1")
            } else {
                oauthStatus = .disconnected
            }
            appendLog(
                .success,
                title: "OAuth Metadata Discovered",
                detail: "Issuer \(discovered.authorizationServer.issuer) • Auth \(discovered.authorizationServer.authorizationEndpoint) • DCR \(discovered.authorizationServer.registrationEndpoint != nil ? "Enabled" : "Disabled")"
            )
        } catch {
            oauthStatus = .error(error.localizedDescription)
            appendLog(.error, title: "Discovery Failed", detail: error.localizedDescription)
        }
    }

    public func connectOrionSleep() async {
        oauthStatus = .authenticating
        do {
            let (_, endpoints) = try await oauthService.signInInteractively(config: connectionConfig)
            self.discoveredEndpoints = endpoints
            let method = connectionConfig.manualBearerToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "OAuth 2.1 + PKCE"
                : "Manual Bearer"
            oauthStatus = .connected(method: method)
            appendLog(.success, title: "Connected to Orion Sleep", detail: "Stored credentials securely in iOS Keychain (\(method)).")
            clearOrionSleepDataInMemory()
            await waitForInFlightDailySyncToFinish()
            DailySyncScheduler.scheduleNextRefresh()
            await performDailySync(trigger: "Signed in")
        } catch {
            oauthStatus = .error(error.localizedDescription)
            appendLog(.error, title: "Orion Sign-In Error", detail: error.localizedDescription)
        }
    }

    public func disconnectOrionSleep() {
        oauthService.clearStoredCredentials()
        oauthStatus = .disconnected
        mcpSessionID = nil
        clearOrionSleepDataInMemory()
        appendLog(.info, title: "Disconnected Orion Account", detail: "Removed OAuth tokens from Keychain.")
    }

    public func restorePersistedSession() async {
        if !connectionConfig.manualBearerToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || oauthService.loadStoredTokens() != nil {
            do {
                if let restored = try await oauthService.restoreSession(config: connectionConfig) {
                    discoveredEndpoints = restored.endpoints
                    oauthStatus = .connected(method: "Keychain Token")
                    appendLog(.success, title: "Restored Orion Session", detail: "Loaded the saved Orion tokens from Keychain and refreshed them if needed.")
                } else {
                    oauthStatus = .disconnected
                }
            } catch {
                if OrionOAuthService.requiresInteractiveSignIn(error) || oauthService.loadStoredTokens() == nil {
                    oauthStatus = .disconnected
                    appendLog(.error, title: "Orion Session Expired", detail: "The saved Orion session could not be refreshed. Sign in to Orion Sleep again.")
                } else {
                    oauthStatus = .connected(method: "Keychain Token")
                    appendLog(.warning, title: "Orion Session Restore Delayed", detail: error.localizedDescription)
                }
            }
            return
        }
        oauthStatus = .disconnected
    }

    public func fetchLiveInsights(
        lookbackDays: Int = OrionMCPClient.unboundedInsightsLookbackDays,
        mergeWithExistingSessions: Bool = false
    ) async {
        isFetchingMCP = true
        defer { isFetchingMCP = false }

        let epoch = orionSessionEpoch

        do {
            if discoveredEndpoints == nil {
                discoveredEndpoints = try await oauthService.discoverMetadata(mcpServerURLString: connectionConfig.mcpServerURL)
            }
            let token = try await oauthService.validAccessToken(
                config: connectionConfig,
                endpoints: discoveredEndpoints
            )
            let result: MCPInsightsFetchResult
            do {
                result = try await mcpClient.fetchInsights(
                    endpointURLString: connectionConfig.mcpServerURL,
                    accessToken: token,
                    lookbackDays: lookbackDays
                )
            } catch OrionMCPError.unauthorized(_) {
                let endpoints: DiscoveredOAuthEndpoints
                if let discoveredEndpoints {
                    endpoints = discoveredEndpoints
                } else {
                    endpoints = try await oauthService.discoverMetadata(mcpServerURLString: connectionConfig.mcpServerURL)
                    discoveredEndpoints = endpoints
                }
                let refreshed = try await oauthService.refreshTokens(
                    config: connectionConfig,
                    endpoints: endpoints
                )
                result = try await mcpClient.fetchInsights(
                    endpointURLString: connectionConfig.mcpServerURL,
                    accessToken: refreshed.accessToken,
                    lookbackDays: lookbackDays
                )
            }
            guard isOrionSessionActive(for: epoch) else { return }

            self.mcpSessionID = result.sessionID
            self.discoveredTools = result.tools
            self.rawInsightsJSON = result.rawInsightsJSON
            self.mcpTranscript = result.transcript
            if mergeWithExistingSessions {
                self.sessions = self.sessions.mergingFetchedOrionSessions(result.sessions)
                self.selectedSessionID = self.sessions.first?.id
            } else {
                self.sessions = result.sessions
                self.selectedSessionID = result.sessions.first?.id
            }
            if oauthService.loadStoredTokens() != nil
                || !connectionConfig.manualBearerToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                oauthStatus = .connected(method: "OAuth 2.1")
            }
            appendLog(
                .success,
                title: "Fetched Live get_insights",
                detail: "Decoded \(result.sessions.count) sleep sessions from \(connectionConfig.mcpServerURL)."
            )
        } catch let failure as MCPInsightsFetchFailure {
            self.mcpSessionID = failure.sessionID
            self.discoveredTools = failure.tools
            self.rawInsightsJSON = failure.rawInsightsJSON
            self.mcpTranscript = failure.transcript
            appendLog(.error, title: "MCP Fetch Failed", detail: failure.localizedDescription)
        } catch {
            if OrionOAuthService.requiresInteractiveSignIn(error) || oauthService.loadStoredTokens() == nil {
                oauthStatus = .disconnected
                appendLog(.error, title: "Orion Session Expired", detail: "The saved Orion session could not be refreshed. Sign in to Orion Sleep again.")
            } else {
                appendLog(.error, title: "MCP Fetch Failed", detail: error.localizedDescription)
            }
        }
    }

    // MARK: - Apple HealthKit Authorization & Sync

    public func requestHealthKitAuthorization() async {
        do {
            let status = try await healthKitService.requestAuthorization()
            self.healthKitStatus = status
            appendLog(
                status == .authorized ? .success : .warning,
                title: "Apple Health Authorization: \(status.label)",
                detail: "Sleep Analysis + Heart Rate, HRV (SDNN), Respiratory Rate, Temperature & SpO₂."
            )
        } catch {
            appendLog(.error, title: "HealthKit Permission Error", detail: error.localizedDescription)
        }
    }

    public func syncSessionToHealthKit(_ session: SleepSession) async {
        if Self.isRunningUnitTests {
            return
        }
        isSyncingHealthKit = true
        defer { isSyncingHealthKit = false }

        if session.source == "orion-mcp-demo" || session.source == "test-fixture" {
            lastSyncBannerMessage = "Only live Orion sessions can be written to Apple Health"
            appendLog(.error, title: "Rejected Non-Live Session", detail: "Session \(session.nightKey) is not live Orion data and was not written to Apple Health.")
            return
        }

        do {
            let result = try await healthKitService.syncSession(session)
            self.healthKitStatus = healthKitService.currentPermissionStatus()
            if result.wroteDirectlyToHealthStore {
                markSessionSynced(session.id)
            }
            syncResultsBySessionID[session.id] = result
            lastSyncBannerMessage = result.wroteDirectlyToHealthStore
                ? "Wrote \(result.categorySamplesWritten) sleep + \(result.quantitySamplesWritten) vitals to Apple Health"
                : "HealthKit permission required in Apple Health"
            appendLog(
                result.wroteDirectlyToHealthStore ? .success : .warning,
                title: result.wroteDirectlyToHealthStore ? "Apple Health Sync Complete (\(session.nightKey))" : "Apple Health Write Pending",
                detail: result.note
            )
        } catch {
            lastSyncBannerMessage = "Sync failed: \(error.localizedDescription)"
            appendLog(.error, title: "Apple Health Sync Failed", detail: error.localizedDescription)
        }
    }

    public func syncAllSessionsToHealthKit() async {
        guard !Self.isRunningUnitTests else { return }
        for session in sessions {
            await syncSessionToHealthKit(session)
        }
    }

    public func handleAppBecameActive() async {
        DailySyncScheduler.scheduleNextRefresh()
        guard !Self.isRunningUnitTests else { return }
        await restorePersistedSession()
        _ = await performDailySync(trigger: "App opened")
    }

    @discardableResult
    public func performDailySync(trigger: String) async -> Bool {
        guard !Self.isRunningUnitTests else { return true }
        guard oauthService.loadStoredTokens() != nil
                || !connectionConfig.manualBearerToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return true
        }
        guard !isDailySyncRunning else { return true }

        isDailySyncRunning = true
        defer { isDailySyncRunning = false }

        let epoch = orionSessionEpoch
        let windowDays = DailySyncScheduler.recentDaysToCheck
        appendLog(
            .info,
            title: "Daily Sync Started",
            detail: "\(trigger): checking the last \(windowDays) calendar days of Orion nights for missing Apple Health samples."
        )
        await fetchLiveInsights(lookbackDays: windowDays, mergeWithExistingSessions: true)
        guard isOrionSessionActive(for: epoch) else { return false }

        let recentSessions = DailySyncScheduler.sessionsInRecentWindow(from: sessions)
        if recentSessions.isEmpty {
            appendLog(
                .warning,
                title: "Daily Sync",
                detail: "No Orion nights in the last \(windowDays) calendar days were available to sync."
            )
            return false
        }

        var wrote = 0
        var skipped = 0
        for session in recentSessions {
            guard isOrionSessionActive(for: epoch) else { return false }
            let alreadyPresent = await nightAlreadyInAppleHealth(session)
            if NightRangeSync.shouldWriteNight(alreadyPresentInHealth: alreadyPresent) {
                await syncSessionToHealthKit(session)
                wrote += 1
            } else {
                markSessionSynced(session.id)
                skipped += 1
            }
        }

        guard isOrionSessionActive(for: epoch) else { return false }

        lastDailySyncAt = Date()
        DailySyncScheduler.saveLastDailySyncAt(lastDailySyncAt ?? Date())
        DailySyncScheduler.scheduleNextRefresh()
        appendLog(
            .success,
            title: "Daily Sync Complete",
            detail: "Last \(windowDays) calendar days: wrote \(wrote) new night(s), skipped \(skipped) already in Apple Health. Ongoing daily sync stays enabled."
        )
        return true
    }

    public func syncSelectedDateRange() async {
        guard !Self.isRunningUnitTests else { return }
        let start = min(rangeSyncStartDate, rangeSyncEndDate)
        let end = max(rangeSyncStartDate, rangeSyncEndDate)
        isSyncingHealthKit = true
        defer { isSyncingHealthKit = false }

        let lookback = OrionMCPClient.insightsLookbackDays(coveringStart: start, through: Date())
        await fetchLiveInsights(lookbackDays: lookback)

        let nights = NightRangeSync.sessions(inStart: start, end: end, from: sessions)
        guard !nights.isEmpty else {
            lastSyncBannerMessage = "No Orion nights found in the selected range"
            appendLog(.warning, title: "Range Sync", detail: "No sessions fell between \(NocturnalTheme.mediumDate(start)) and \(NocturnalTheme.mediumDate(end)).")
            return
        }

        var wrote = 0
        var skipped = 0
        for session in nights {
            let alreadyPresent = await nightAlreadyInAppleHealth(session)
            if NightRangeSync.shouldWriteNight(alreadyPresentInHealth: alreadyPresent) {
                await syncSessionToHealthKit(session)
                wrote += 1
            } else {
                markSessionSynced(session.id)
                skipped += 1
                appendLog(.info, title: "Skipped Night \(session.nightKey)", detail: "Apple Health already has this Orion night; existing samples were left unchanged.")
            }
        }

        lastSyncBannerMessage = "Range sync: wrote \(wrote), skipped \(skipped) already in Health"
        appendLog(
            .success,
            title: "Range Sync Complete",
            detail: "\(NocturnalTheme.mediumDate(start)) → \(NocturnalTheme.mediumDate(end)): wrote \(wrote) night(s), skipped \(skipped) already present. Dedup keys prevent duplicate samples."
        )
    }

    public func appendLog(_ level: SyncLogEntry.Level, title: String, detail: String) {
        syncLogs.insert(SyncLogEntry(level: level, title: title, detail: detail), at: 0)
        if syncLogs.count > 40 {
            syncLogs.removeLast(syncLogs.count - 40)
        }
    }

    private func nightAlreadyInAppleHealth(_ session: SleepSession) async -> Bool {
        if await healthKitService.containsOrionNight(session) {
            return true
        }
        if healthKitService.currentPermissionStatus() != .authorized {
            return syncedSessionIDs.contains(session.id)
        }
        return false
    }

    private func markSessionSynced(_ sessionID: String) {
        syncedSessionIDs.insert(sessionID)
        DailySyncScheduler.saveSyncedSessionIDs(syncedSessionIDs)
    }

    private func clearOrionSleepDataInMemory() {
        orionSessionEpoch &+= 1
        sessions = []
        selectedSessionID = nil
        syncedSessionIDs = []
        syncResultsBySessionID = [:]
        rawInsightsJSON = "{}"
        DailySyncScheduler.saveSyncedSessionIDs([])
    }

    private func isOrionSessionActive(for epoch: UInt64) -> Bool {
        epoch == orionSessionEpoch && oauthStatus != .disconnected
    }

    private func waitForInFlightDailySyncToFinish(maxWaitSeconds: TimeInterval = 30) async {
        let deadline = Date().addingTimeInterval(maxWaitSeconds)
        while isDailySyncRunning && Date() < deadline {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private static var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }
}
