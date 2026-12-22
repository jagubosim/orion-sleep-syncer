import SwiftUI

public struct OverviewView: View {
    @Bindable var appState: AppState

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                NocturnalBackdrop()

                ScrollView {
                    VStack(spacing: 16) {
                        headerStrip

                        if let session = appState.activeSession {
                            heroCard(for: session)
                            hypnogramCard(for: session)
                            stageBreakdownCard(for: session)
                            vitalsSection(for: session)
                        } else {
                            emptyStateCard
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Orion Sleep")
            .toolbarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await appState.fetchLiveInsights() }
                    } label: {
                        if appState.isFetchingMCP {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .accessibilityLabel("Refresh Orion Sleep insights")
                }
            }
        }
    }

    // MARK: - Header Strip with 30-Night Return Window Pill

    private var headerStrip: some View {
        let summary = appState.returnWindowSummary
        return GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(.spring(duration: 0.35)) {
                        appState.selectedTab = .history
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "hourglass.bottomhalf.filled")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(NocturnalTheme.accentMint)
                        Text("\(summary.nightsRemaining) nights left • Jan 21")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .glassEffect(.regular.tint(NocturnalTheme.accentMint.opacity(0.18)).interactive(), in: Capsule())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                GlassPillBadge(
                    icon: appState.isDemoMode ? "sparkles" : "bolt.horizontal.fill",
                    text: appState.isDemoMode ? "Demo • Dec 22" : "Live MCP",
                    tint: appState.isDemoMode ? NocturnalTheme.stageREM : NocturnalTheme.accentCyan
                )
            }
        }
    }

    // MARK: - Hero Sleep Session Card + One-Tap HealthKit Sync

    private func heroCard(for session: SleepSession) -> some View {
        let breakdown = session.stageBreakdown
        let isSynced = appState.syncedSessionIDs.contains(session.id)
        let plan = appState.mappingPlan(for: session)

        return GlassSurfaceCard(tint: NocturnalTheme.stageDeep) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 18) {
                    NocturnalScoreRing(
                        progress: Double(session.sleepScore) / 100.0,
                        primaryText: "\(session.sleepScore)",
                        secondaryText: "Score",
                        diameter: 102,
                        lineWidth: 9
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        Text(NocturnalTheme.mediumDate(session.endDate))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(NocturnalTheme.accentCyan)
                            .textCase(.uppercase)
                            .tracking(0.8)

                        Text(DurationFormatter.hoursMinutes(session.totalAsleepDuration))
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)

                        HStack(spacing: 10) {
                            Label("\(NocturnalTheme.clockTime(session.startDate)) – \(NocturnalTheme.clockTime(session.endDate))", systemImage: "bed.double.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.white.opacity(0.75))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }

                        HStack(spacing: 12) {
                            Label("\(Int(breakdown.efficiencyPercent.rounded()))% eff.", systemImage: "waveform.path.ecg")
                            Label("\(plan.totalSamples) HK samples", systemImage: "heart.text.square.fill")
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.65))
                    }
                }

                if let readiness = session.readinessSummary, !readiness.isEmpty {
                    Text(readiness)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.82))
                        .fixedSize(horizontal: false, vertical: true)
                }

                // One-Tap Sync to Apple Health
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        Task { await appState.syncSessionToHealthKit(session) }
                    } label: {
                        HStack(spacing: 10) {
                            if appState.isSyncingHealthKit {
                                ProgressView()
                                    .tint(.white)
                                    .controlSize(.small)
                            } else {
                                Image(systemName: isSynced ? "checkmark.seal.fill" : "heart.fill")
                                    .font(.body.weight(.semibold))
                            }
                            Text(
                                appState.isSyncingHealthKit
                                    ? "Syncing to Apple Health…"
                                    : (isSynced ? "Synced to Apple Health" : "Sync Tonight to Apple Health")
                            )
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            Spacer()
                            Image(systemName: isSynced ? "arrow.clockwise" : "arrow.right")
                                .font(.caption.weight(.bold))
                                .opacity(0.80)
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(isSynced ? NocturnalTheme.accentMint : NocturnalTheme.stageDeep)
                    .disabled(appState.isSyncingHealthKit)

                    if let banner = appState.lastSyncBannerMessage {
                        Label(banner, systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(NocturnalTheme.accentMint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: - Hypnogram Card

    private func hypnogramCard(for session: SleepSession) -> some View {
        GlassSurfaceCard {
            HypnogramChartView(session: session)
        }
    }

    // MARK: - Sleep Stage Breakdown

    private func stageBreakdownCard(for session: SleepSession) -> some View {
        let breakdown = session.stageBreakdown
        let stages: [SleepStage] = [.deep, .core, .rem, .awake]

        return GlassSurfaceCard {
            VStack(alignment: .leading, spacing: 14) {
                SectionEyebrow("Sleep Architecture", trailing: "Direct HealthKit Categories")

                // Proportional stacked glass bar
                GeometryReader { geo in
                    HStack(spacing: 3) {
                        ForEach(stages) { stage in
                            let frac = max(0.03, breakdown.fraction(for: stage))
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(NocturnalTheme.color(for: stage))
                                .frame(width: max(6, (geo.size.width - 9) * frac))
                        }
                    }
                }
                .frame(height: 10)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(stages) { stage in
                        let dur = breakdown.duration(for: stage)
                        let pct = Int((breakdown.fraction(for: stage) * 100).rounded())
                        let color = NocturnalTheme.color(for: stage)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(color)
                                    .frame(width: 8, height: 8)
                                Text(stage.displayName)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.80))
                                Spacer()
                                Text("\(pct)%")
                                    .font(.caption.weight(.bold))
                                    .monospacedDigit()
                                    .foregroundStyle(color)
                            }

                            Text(DurationFormatter.hoursMinutes(dur))
                                .font(.title3.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.white.opacity(0.055))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(color.opacity(0.22), lineWidth: 0.75)
                        )
                    }
                }
            }
        }
    }

    // MARK: - Vitals Cards

    private func vitalsSection(for session: SleepSession) -> some View {
        let vitals = session.vitals
        let hrText = vitals.averageHeartRateBPM.map { String(format: "%.0f", $0) } ?? "—"
        let hrSub = vitals.minimumHeartRateBPM.map { String(format: "Min %.0f bpm", $0) } ?? "Overnight avg"
        let hrvText = vitals.averageHRVSDNNms.map { String(format: "%.0f", $0) } ?? "—"
        let respText = vitals.averageRespiratoryRateBrPM.map { String(format: "%.1f", $0) } ?? "—"
        let tempText: String = vitals.temperatureDeviationCelsius.map {
            String(format: "%+.2f°C", $0)
        } ?? "—"
        let spo2Text = vitals.averageSpO2Percent.map { String(format: "%.1f%%", $0) } ?? "—"

        return VStack(alignment: .leading, spacing: 12) {
            SectionEyebrow("Overnight Vitals", trailing: "HKQuantitySample Ready")
                .padding(.horizontal, 4)

            GlassEffectContainer(spacing: 12) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    vitalTile(
                        title: "Heart Rate",
                        value: hrText,
                        unit: "bpm",
                        footnote: hrSub,
                        icon: "heart.fill",
                        tint: NocturnalTheme.accentRose
                    )
                    vitalTile(
                        title: "HRV (SDNN)",
                        value: hrvText,
                        unit: "ms",
                        footnote: "\(vitals.hrvSamples.count) samples",
                        icon: "waveform.path.ecg",
                        tint: NocturnalTheme.accentMint
                    )
                    vitalTile(
                        title: "Respiratory",
                        value: respText,
                        unit: "br/m",
                        footnote: "\(vitals.respiratoryRateSamples.count) samples",
                        icon: "lungs.fill",
                        tint: NocturnalTheme.accentCyan
                    )
                    vitalTile(
                        title: "Temp • SpO₂",
                        value: tempText,
                        unit: "",
                        footnote: "SpO₂ \(spo2Text)",
                        icon: "thermometer.medium",
                        tint: NocturnalTheme.accentAmber
                    )
                }
            }
        }
    }

    private func vitalTile(
        title: String,
        value: String,
        unit: String,
        footnote: String,
        icon: String,
        tint: Color
    ) -> some View {
        GlassSurfaceCard(tint: tint, cornerRadius: 20, padding: 15) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tint)
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.76))
                        .lineLimit(1)
                }

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value)
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if !unit.isEmpty {
                        Text(unit)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.60))
                    }
                }

                Text(footnote)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
        }
    }

    private var emptyStateCard: some View {
        GlassSurfaceCard {
            VStack(spacing: 12) {
                Image(systemName: "moon.zzz.fill")
                    .font(.largeTitle)
                    .foregroundStyle(NocturnalTheme.accentCyan)
                Text("No Sleep Sessions Loaded")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text("Connect your Orion Sleep account in Sync & MCP or enable Demo Mode to explore Dec 22, 2026 sample data.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
        }
    }
}
