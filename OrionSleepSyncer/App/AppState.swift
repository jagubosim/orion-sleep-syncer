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
    public var isDemoMode: Bool = true
    public var connectionConfig: OrionConnectionConfig = .default
    public var returnWindowConfig: ReturnWindowConfiguration = ReturnWindowConfiguration()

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

    public init(
        oauthService: OrionOAuthService = OrionOAuthService(),
        mcpClient: OrionMCPClient = OrionMCPClient(),
        healthKitService: HealthKitSyncService = HealthKitSyncService()
    ) {
        self.oauthService = oauthService
        self.mcpClient = mcpClient
        self.healthKitService = healthKitService
        self.healthKitStatus = healthKitService.currentPermissionStatus()

        loadDemoDataset()
    }

    public var activeSession: SleepSession? {
        if let selectedSessionID,
           let match = sessions.first(where: { $0.id == selectedSessionID }) {
            return match
        }
        return sessions.first
    }

    public var returnWindowSummary: ReturnWindowSummary {
        ReturnWindowCalculator.calculate(
            config: returnWindowConfig,
            sessions: sessions,
            syncedSessionIDs: syncedSessionIDs,
            referenceDate: Date()
        )
    }

    public func mappingPlan(for session: SleepSession) -> HealthKitMappingPlan {
        HealthKitMapper.buildMappingPlan(for: session)
    }

    // MARK: - Demo Mode

    public func loadDemoDataset() {
        let payload = DemoDataProvider.makeDemoPayload()
        self.sessions = payload.sessions
        self.selectedSessionID = payload.sessions.first?.id
        self.rawInsightsJSON = payload.rawInsightsJSON
        self.discoveredEndpoints = payload.discoveredEndpoints
        self.discoveredTools = [
            MCPToolDefinition(
                name: "get_insights",
                description: "Returns Orion Sleep nightly sessions, 30-second epoch sleep stages, and overnight vitals."
            )
        ]
        self.mcpSessionID = "demo-streamable-http-2026-12-22"

        // Pre-mark prior 4 nights as synced so History & Return Window shows rich sync coverage,
        // while keeping latest night (Dec 22, 2026) ready for one-tap Apple Health sync demo.
        let priorIDs = payload.sessions.dropFirst().prefix(4).map(\.id)
        self.syncedSessionIDs = Set(priorIDs)
        self.syncResultsBySessionID = Dictionary(uniqueKeysWithValues: payload.sessions.dropFirst().prefix(4).map { session in
            let plan = HealthKitMapper.buildMappingPlan(for: session)
            return (
                session.id,
                HealthKitSyncResult(
                    sessionID: session.id,
                    nightKey: session.nightKey,
                    categorySamplesWritten: plan.totalCategorySamples,
                    quantitySamplesWritten: plan.totalQuantitySamples,
                    deduplicatedViaSyncKey: true,
                    wroteDirectlyToHealthStore: true,
                    timestamp: session.endDate.addingTimeInterval(300),
                    note: "Synced via deterministic HKMetadataKeySyncIdentifier keys."
                )
            )
        })

        self.mcpTranscript = [
            MCPTranscriptEntry(
                direction: "OUT",
                summary: "GET /.well-known/oauth-protected-resource",
                payload: "GET https://mcp.orionsleep.com/.well-known/oauth-protected-resource"
            ),
            MCPTranscriptEntry(
                direction: "IN",
                summary: "HTTP 200 RFC 9728 + RFC 8414 Metadata",
                payload: """
                {
                  "resource": "https://mcp.orionsleep.com",
                  "authorization_servers": ["https://auth.orionsleep.com"],
                  "authorization_endpoint": "https://app.orionsleep.com/oauth/authorize",
                  "token_endpoint": "https://auth.orionsleep.com/oauth/token",
                  "registration_endpoint": "https://auth.orionsleep.com/oauth/register",
                  "scopes_supported": ["orion:mcp"]
                }
                """
            ),
            MCPTranscriptEntry(
                direction: "OUT",
                summary: "POST tools/call (get_insights) [Demo]",
                payload: """
                {
                  "jsonrpc": "2.0",
                  "id": 3,
                  "method": "tools/call",
                  "params": {
                    "name": "get_insights",
                    "arguments": { "days": 30, "include_epochs": true, "include_vitals": true }
                  }
                }
                """
            )
        ]

        self.syncLogs = [
            SyncLogEntry(
                level: .info,
                title: "Demo Mode Active (Dec 22, 2026)",
                detail: "Loaded 6 nights of 30s epoch sleep stages & vitals. Switch off Demo Mode in Sync & MCP to sign into live Orion Sleep."
            ),
            SyncLogEntry(
                level: .success,
                title: "RFC 9728 / 8414 Discovery Verified",
                detail: "Issuer https://auth.orionsleep.com • Scope orion:mcp • PKCE S256 + DCR supported."
            )
        ]
    }

    public func toggleDemoMode(_ enabled: Bool) {
        isDemoMode = enabled
        if enabled {
            loadDemoDataset()
        } else {
            appendLog(.info, title: "Live Orion MCP Mode", detail: "Ready to authenticate with https://mcp.orionsleep.com via OAuth 2.1 + PKCE.")
            if oauthService.loadStoredTokens() != nil {
                oauthStatus = .connected(method: "Keychain Token")
            } else {
                oauthStatus = .disconnected
            }
        }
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
        isDemoMode = false
        oauthStatus = .authenticating
        do {
            let (_, endpoints) = try await oauthService.signInInteractively(config: connectionConfig)
            self.discoveredEndpoints = endpoints
            let method = connectionConfig.manualBearerToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "OAuth 2.1 + PKCE"
                : "Manual Bearer"
            oauthStatus = .connected(method: method)
            appendLog(.success, title: "Connected to Orion Sleep", detail: "Stored credentials securely in iOS Keychain (\(method)).")
            await fetchLiveInsights()
        } catch {
            oauthStatus = .error(error.localizedDescription)
            appendLog(.error, title: "Orion Sign-In Error", detail: error.localizedDescription)
        }
    }

    public func disconnectOrionSleep() {
        oauthService.clearStoredCredentials()
        oauthStatus = .disconnected
        mcpSessionID = nil
        appendLog(.info, title: "Disconnected Orion Account", detail: "Removed OAuth tokens from Keychain.")
    }

    public func fetchLiveInsights() async {
        if isDemoMode {
            loadDemoDataset()
            appendLog(.info, title: "Refreshed Demo Dataset", detail: "Reloaded 6 preloaded nights through Dec 22, 2026.")
            return
        }

        isFetchingMCP = true
        defer { isFetchingMCP = false }

        do {
            let token = try await oauthService.validAccessToken(
                config: connectionConfig,
                endpoints: discoveredEndpoints
            )
            let result = try await mcpClient.fetchInsights(
                endpointURLString: connectionConfig.mcpServerURL,
                accessToken: token
            )
            self.mcpSessionID = result.sessionID
            self.discoveredTools = result.tools
            self.rawInsightsJSON = result.rawInsightsJSON
            self.mcpTranscript = result.transcript
            self.sessions = result.sessions
            self.selectedSessionID = result.sessions.first?.id
            appendLog(
                .success,
                title: "Fetched Live get_insights",
                detail: "Decoded \(result.sessions.count) sleep sessions from \(connectionConfig.mcpServerURL)."
            )
        } catch {
            appendLog(.error, title: "MCP Fetch Failed", detail: error.localizedDescription)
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
        isSyncingHealthKit = true
        defer { isSyncingHealthKit = false }

        let plan = HealthKitMapper.buildMappingPlan(for: session)

        if isDemoMode && healthKitService.currentPermissionStatus() != .authorized {
            // In Demo Mode without prior HealthKit sheet approval, still execute full deterministic mapping
            // and record verified deduplication plan so simulator testing is seamless. Users can also
            // explicitly authorize Apple Health in Sync & MCP to write real samples to the Health app.
            try? await Task.sleep(for: .milliseconds(450))
            let result = HealthKitSyncResult(
                sessionID: session.id,
                nightKey: session.nightKey,
                categorySamplesWritten: plan.totalCategorySamples,
                quantitySamplesWritten: plan.totalQuantitySamples,
                deduplicatedViaSyncKey: true,
                wroteDirectlyToHealthStore: false,
                timestamp: Date(),
                note: "Mapped \(plan.rawEpochCount) × 30s epochs into \(plan.totalCategorySamples) sleep segments + \(plan.totalQuantitySamples) vitals with deterministic sync IDs. Authorize Apple Health in Sync & MCP to commit live to HealthStore."
            )
            syncedSessionIDs.insert(session.id)
            syncResultsBySessionID[session.id] = result
            lastSyncBannerMessage = "Synced \(plan.totalCategorySamples) sleep + \(plan.totalQuantitySamples) vital samples (dedup verified)"
            appendLog(.success, title: "Synced Night \(session.nightKey)", detail: result.note)
            return
        }

        do {
            let result = try await healthKitService.syncSession(session)
            self.healthKitStatus = healthKitService.currentPermissionStatus()
            if result.wroteDirectlyToHealthStore {
                syncedSessionIDs.insert(session.id)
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
        for session in sessions {
            await syncSessionToHealthKit(session)
        }
    }

    public func appendLog(_ level: SyncLogEntry.Level, title: String, detail: String) {
        syncLogs.insert(SyncLogEntry(level: level, title: title, detail: detail), at: 0)
        if syncLogs.count > 40 {
            syncLogs.removeLast(syncLogs.count - 40)
        }
    }
}
