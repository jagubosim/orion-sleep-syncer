import SwiftUI

public struct SyncMCPView: View {
    @Bindable var appState: AppState
    @State private var showDiagnostics = false
    @State private var showAdvancedOAuth = false

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                NocturnalBackdrop()

                ScrollView {
                    VStack(spacing: 16) {
                        orionConnectionCard
                        dailySyncSettingsCard
                        rangeSyncCard
                        healthKitSyncCard
                        diagnosticsAndLogCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Sync & MCP")
            .toolbarTitleDisplayMode(.large)
            .sheet(isPresented: $showDiagnostics) {
                MCPDiagnosticsSheet(appState: appState)
            }
        }
    }

    // MARK: - Orion Sleep OAuth 2.1 + MCP Card

    private var orionConnectionCard: some View {
        GlassSurfaceCard(tint: NocturnalTheme.accentCyan) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Orion Sleep MCP")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                        Text(appState.connectionConfig.mcpServerURL)
                            .font(.caption.monospaced())
                            .foregroundStyle(NocturnalTheme.accentCyan)
                    }
                    Spacer()
                    GlassPillBadge(
                        icon: appState.oauthStatus.isConnected ? "checkmark.shield.fill" : "lock.shield.fill",
                        text: appState.oauthStatus.label,
                        tint: appState.oauthStatus.isConnected ? NocturnalTheme.accentMint : NocturnalTheme.accentCyan
                    )
                }

                if let endpoints = appState.discoveredEndpoints {
                    VStack(alignment: .leading, spacing: 6) {
                        metadataRow("Issuer", endpoints.authorizationServer.issuer)
                        metadataRow("Authorize", endpoints.authorizationServer.authorizationEndpoint)
                        metadataRow("Auth", "orion:mcp • PKCE S256 • DCR")
                    }
                    .padding(12)
                    .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                GlassEffectContainer(spacing: 10) {
                    VStack(spacing: 10) {
                        Button {
                            Task { await appState.connectOrionSleep() }
                        } label: {
                            HStack {
                                Image(systemName: "person.badge.key.fill")
                                Text(appState.oauthStatus.isConnected ? "Reconnect Orion Sleep" : "Connect Orion Sleep (OAuth 2.1)")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 3)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(NocturnalTheme.stageDeep)

                        HStack(spacing: 10) {
                            Button {
                                Task { await appState.runLiveEndpointDiscovery() }
                            } label: {
                                Label("Discover", systemImage: "antenna.radiowaves.left.and.right")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glass)

                            Button {
                                showDiagnostics = true
                            } label: {
                                Label("Raw JSON & MCP", systemImage: "chevron.left.forwardslash.chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glass)
                        }
                    }
                }

                // Expandable Advanced OAuth Overrides
                DisclosureGroup(isExpanded: $showAdvancedOAuth) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Connect uses an RFC 8252 loopback redirect (`http://127.0.0.1:<port>/oauth/callback`) because Orion DCR rejects custom URL schemes. Optional overrides if Orion requires a pre-registered Client ID or temporary Bearer token.")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.62))

                        labeledField("Redirect URI template", text: $appState.connectionConfig.redirectURI)
                        labeledField("Manual Client ID (optional)", text: $appState.connectionConfig.manualClientID)
                        labeledField("Manual Client Secret (optional)", text: $appState.connectionConfig.manualClientSecret, secure: true)
                        labeledField("Manual Bearer Token (optional)", text: $appState.connectionConfig.manualBearerToken, secure: true)

                        if appState.oauthStatus.isConnected {
                            Button(role: .destructive) {
                                appState.disconnectOrionSleep()
                            } label: {
                                Label("Sign Out & Clear Keychain", systemImage: "trash")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.glass)
                        }
                    }
                    .padding(.top, 8)
                } label: {
                    Text("Advanced OAuth Settings")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.75))
                }
                .tint(.white.opacity(0.75))
            }
        }
    }

    // MARK: - Daily Sync Settings

    private var dailySyncSettingsCard: some View {
        GlassSurfaceCard {
            VStack(alignment: .leading, spacing: 14) {
                SectionEyebrow("Daily Sync")

                VStack(alignment: .leading, spacing: 4) {
                    Text("Daily sync stays on with no end date")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                    Text(dailySyncStatusText)
                        .font(.caption)
                        .foregroundStyle(NocturnalTheme.accentMint)
                }
            }
        }
    }

    private var dailySyncStatusText: String {
        if let last = appState.lastDailySyncAt {
            return "Last daily sync \(NocturnalTheme.mediumDate(last)) \(NocturnalTheme.clockTime(last)). Runs when the app opens and in the background when iOS allows."
        }
        return "Connect Orion Sleep to start automatic daily sync. Runs when the app opens and in the background when iOS allows."
    }

    // MARK: - Range Sync

    private var rangeSyncCard: some View {
        GlassSurfaceCard(tint: NocturnalTheme.accentCyan) {
            VStack(alignment: .leading, spacing: 14) {
                SectionEyebrow("Range Sync", trailing: "Backfill or recheck")

                Text("Choose a start and end date. Each night is written only if Apple Health does not already have that Orion night. Existing samples are skipped, and deterministic sync IDs prevent duplicates.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.62))

                DatePicker("Start", selection: $appState.rangeSyncStartDate, displayedComponents: .date)
                    .tint(NocturnalTheme.accentCyan)
                    .foregroundStyle(.white)
                DatePicker("End", selection: $appState.rangeSyncEndDate, displayedComponents: .date)
                    .tint(NocturnalTheme.accentCyan)
                    .foregroundStyle(.white)

                Button {
                    Task { await appState.syncSelectedDateRange() }
                } label: {
                    Label("Sync Selected Range", systemImage: "calendar.badge.clock")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(NocturnalTheme.accentCyan)
                .disabled(appState.isSyncingHealthKit)
            }
        }
    }

    // MARK: - Direct-to-Apple HealthKit Card

    private var healthKitSyncCard: some View {
        GlassSurfaceCard(tint: NocturnalTheme.accentRose) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Apple HealthKit")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text("Direct • Deterministic dedup")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                    }
                    Spacer()
                    GlassPillBadge(
                        icon: "heart.fill",
                        text: appState.healthKitStatus.label,
                        tint: appState.healthKitStatus == .authorized ? NocturnalTheme.accentMint : NocturnalTheme.accentRose
                    )
                }

                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        Button {
                            Task { await appState.requestHealthKitAuthorization() }
                        } label: {
                            Label("Authorize Health", systemImage: "hand.raised.fill")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)

                        Button {
                            Task { await appState.syncAllSessionsToHealthKit() }
                        } label: {
                            Label("Sync All Nights", systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(NocturnalTheme.accentRose)
                        .disabled(appState.isSyncingHealthKit)
                    }
                }
            }
        }
    }

    // MARK: - Recent Sync Activity Log

    private var diagnosticsAndLogCard: some View {
        GlassSurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionEyebrow("Sync & Discovery Log", trailing: "\(appState.syncLogs.count) events")

                ForEach(appState.syncLogs.prefix(6)) { entry in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: icon(for: entry.level))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(color(for: entry.level))
                            .padding(.top, 2)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(entry.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                Spacer()
                                Text(NocturnalTheme.clockTime(entry.timestamp))
                                    .font(.caption2)
                                    .monospacedDigit()
                                    .foregroundStyle(.white.opacity(0.45))
                            }
                            Text(entry.detail)
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.65))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    private func metadataRow(_ key: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(key)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.55))
                .frame(width: 58, alignment: .leading)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.white.opacity(0.90))
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
    }

    private func labeledField(_ title: String, text: Binding<String>, secure: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.68))
            Group {
                if secure {
                    SecureField(title, text: text)
                } else {
                    TextField(title, text: text)
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .font(.system(.caption, design: .monospaced))
            .padding(10)
            .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func icon(for level: SyncLogEntry.Level) -> String {
        switch level {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    private func color(for level: SyncLogEntry.Level) -> Color {
        switch level {
        case .info: return NocturnalTheme.accentCyan
        case .success: return NocturnalTheme.accentMint
        case .warning: return NocturnalTheme.accentAmber
        case .error: return NocturnalTheme.accentRose
        }
    }
}
