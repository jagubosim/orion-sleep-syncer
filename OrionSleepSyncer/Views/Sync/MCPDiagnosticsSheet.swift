import SwiftUI

public struct MCPDiagnosticsSheet: View {
    @Bindable var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var selectedSection: DiagnosticsSection = .rawJSON

    enum DiagnosticsSection: String, CaseIterable, Identifiable {
        case rawJSON = "Raw JSON"
        case transcript = "MCP Wire Log"
        case oauth = "OAuth Metadata"
        var id: String { rawValue }
    }

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                NocturnalBackdrop()

                VStack(spacing: 12) {
                    Picker("Diagnostics View", selection: $selectedSection) {
                        ForEach(DiagnosticsSection.allCases) { section in
                            Text(section.rawValue).tag(section)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            switch selectedSection {
                            case .rawJSON:
                                rawJSONView
                            case .transcript:
                                transcriptView
                            case .oauth:
                                oauthMetadataView
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .navigationTitle("MCP Diagnostics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var rawJSONView: some View {
        GlassSurfaceCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionEyebrow("Raw get_insights Response", trailing: appState.mcpSessionID ?? "No Session")
                ScrollView(.horizontal, showsIndicators: true) {
                    Text(appState.rawInsightsJSON)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(NocturnalTheme.accentCyan.opacity(0.95))
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var transcriptView: some View {
        VStack(spacing: 10) {
            ForEach(appState.mcpTranscript) { entry in
                GlassSurfaceCard(cornerRadius: 16, padding: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(entry.direction)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(entry.direction == "OUT" ? NocturnalTheme.accentAmber : NocturnalTheme.accentMint)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(0.10), in: Capsule())
                            Text(entry.summary)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                            Spacer()
                        }
                        Text(entry.payload)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.76))
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }

    private var oauthMetadataView: some View {
        GlassSurfaceCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionEyebrow("Discovered RFC 9728 / RFC 8414")
                if let endpoints = appState.discoveredEndpoints {
                    metaLine("Protected Resource", endpoints.protectedResource.resource)
                    metaLine("Authorization Server", endpoints.authorizationServer.issuer)
                    metaLine("Authorization Endpoint", endpoints.authorizationServer.authorizationEndpoint)
                    metaLine("Token Endpoint", endpoints.authorizationServer.tokenEndpoint)
                    metaLine("Registration (DCR)", endpoints.authorizationServer.registrationEndpoint ?? "None")
                    metaLine("Scopes", (endpoints.protectedResource.scopesSupported ?? []).joined(separator: ", "))
                    metaLine("PKCE Methods", (endpoints.authorizationServer.codeChallengeMethodsSupported ?? []).joined(separator: ", "))
                    metaLine("Auth Methods", (endpoints.authorizationServer.tokenEndpointAuthMethodsSupported ?? []).joined(separator: ", "))
                    metaLine("RFC 9207 iss Param", endpoints.authorizationServer.authorizationResponseIssParameterSupported == true ? "Supported" : "No")
                } else {
                    Text("Run endpoint discovery from Sync & MCP to inspect live metadata.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.68))
                }
            }
        }
    }

    private func metaLine(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.55))
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.white)
                .textSelection(.enabled)
        }
    }
}
