import SwiftUI

public struct HistoryWindowView: View {
    @Bindable var appState: AppState
    @State private var inspectedSession: SleepSession?

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                NocturnalBackdrop()

                ScrollView {
                    VStack(spacing: 16) {
                        ongoingSyncHeroCard
                        trendMetricsRow
                        sessionsListSection
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("History")
            .toolbarTitleDisplayMode(.large)
            .sheet(item: $inspectedSession) { session in
                NightDetailSheet(appState: appState, session: session)
            }
        }
    }

    // MARK: - Ongoing Sync Coverage Card

    private var ongoingSyncHeroCard: some View {
        let summary = appState.sleepHistorySummary

        return GlassSurfaceCard(tint: NocturnalTheme.accentMint) {
            VStack(alignment: .leading, spacing: 16) {
                SectionEyebrow("Ongoing Nightly Sync", trailing: "\(summary.nightsTrackedTotal) nights tracked")

                HStack(alignment: .center, spacing: 18) {
                    NocturnalScoreRing(
                        progress: max(0.06, summary.syncCoverageFraction),
                        primaryText: "\(summary.nightsSynced)",
                        secondaryText: "Synced",
                        gradientColors: [NocturnalTheme.accentMint, NocturnalTheme.accentCyan, NocturnalTheme.stageDeep],
                        diameter: 108,
                        lineWidth: 9
                    )

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "calendar")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(NocturnalTheme.accentCyan)
                            Text(historyRangeLabel(summary))
                                .font(.headline.weight(.bold))
                                .foregroundStyle(.white)
                        }

                        Text("New nights keep syncing every day for as long as you keep this device.")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.62))

                        HStack(spacing: 8) {
                            GlassPillBadge(
                                icon: "checkmark.circle.fill",
                                text: "\(summary.nightsSynced)/\(summary.nightsTrackedTotal) Synced",
                                tint: NocturnalTheme.accentMint
                            )
                            GlassPillBadge(
                                icon: summary.trend.symbolName,
                                text: summary.trend.rawValue,
                                tint: NocturnalTheme.accentCyan
                            )
                        }
                    }
                }

                VStack(spacing: 6) {
                    GeometryReader { geo in
                        let fillWidth = max(16, geo.size.width * max(0.04, summary.syncCoverageFraction))
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.10))
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [NocturnalTheme.accentMint, NocturnalTheme.accentCyan],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: fillWidth)
                        }
                    }
                    .frame(height: 8)

                    HStack {
                        Text("Daily sync stays on")
                        Spacer()
                        Text("No cutoff date")
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.58))
                }

                Text(summary.readinessVerdict)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.84))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func historyRangeLabel(_ summary: SleepHistorySummary) -> String {
        guard let oldest = summary.oldestNightDate, let newest = summary.newestNightDate else {
            return "No nights yet"
        }
        return "\(NocturnalTheme.shortDate(oldest)) → \(NocturnalTheme.shortDate(newest))"
    }

    // MARK: - History Trend KPI Strip

    private var trendMetricsRow: some View {
        let summary = appState.sleepHistorySummary

        return GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                compactMetricCard(
                    title: "Avg Score",
                    value: summary.averageSleepScore > 0 ? "\(Int(summary.averageSleepScore.rounded()))" : "—",
                    subtitle: "Tracked avg",
                    tint: NocturnalTheme.stageDeep
                )
                compactMetricCard(
                    title: "Avg Sleep",
                    value: String(format: "%.1fh", summary.averageAsleepHours),
                    subtitle: "Asleep/night",
                    tint: NocturnalTheme.accentCyan
                )
                compactMetricCard(
                    title: "Consistency",
                    value: "\(summary.bedtimeConsistencyPercent)%",
                    subtitle: "Bedtime",
                    tint: NocturnalTheme.stageREM
                )
            }
        }
    }

    private func compactMetricCard(title: String, value: String, subtitle: String, tint: Color) -> some View {
        GlassSurfaceCard(tint: tint, cornerRadius: 18, padding: 13) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
                Text(value)
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.50))
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Night-by-Night Session List

    private var sessionsListSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionEyebrow("Recorded Nights", trailing: "Tap for HealthKit Breakdown")
            }
            .padding(.horizontal, 4)

            ForEach(appState.sessions) { session in
                sessionRow(session)
            }
        }
    }

    private func sessionRow(_ session: SleepSession) -> some View {
        let isSynced = appState.syncedSessionIDs.contains(session.id)
        let breakdown = session.stageBreakdown
        let plan = appState.mappingPlan(for: session)

        return Button {
            inspectedSession = session
        } label: {
            GlassSurfaceCard(cornerRadius: 20, padding: 15) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(NocturnalTheme.stageDeep.opacity(0.28))
                                .frame(width: 44, height: 44)
                            Text("\(session.sleepScore)")
                                .font(.headline.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(NocturnalTheme.mediumDate(session.endDate))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                if session.id == appState.sessions.first?.id {
                                    Text("LATEST")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(NocturnalTheme.accentCyan)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(NocturnalTheme.accentCyan.opacity(0.18), in: Capsule())
                                }
                            }
                            Text("\(DurationFormatter.hoursMinutes(session.totalAsleepDuration)) • \(session.epochs.count) epochs • \(plan.totalCategorySamples) HK segs")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.64))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }

                        Spacer()

                        Image(systemName: isSynced ? "checkmark.seal.fill" : "icloud.and.arrow.down")
                            .font(.body)
                            .foregroundStyle(isSynced ? NocturnalTheme.accentMint : .white.opacity(0.45))

                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.40))
                    }

                    // Mini stage composition bar
                    GeometryReader { geo in
                        let stages: [SleepStage] = [.deep, .core, .rem, .awake]
                        HStack(spacing: 2) {
                            ForEach(stages) { stage in
                                let frac = max(0.03, breakdown.fraction(for: stage))
                                Capsule()
                                    .fill(NocturnalTheme.color(for: stage))
                                    .frame(width: max(5, (geo.size.width - 6) * frac))
                            }
                        }
                    }
                    .frame(height: 5)
                }
            }
        }
        .buttonStyle(.plain)
    }
}
