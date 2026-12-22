import SwiftUI

public struct NightDetailSheet: View {
    @Bindable var appState: AppState
    let session: SleepSession
    @Environment(\.dismiss) private var dismiss

    public init(appState: AppState, session: SleepSession) {
        self.appState = appState
        self.session = session
    }

    public var body: some View {
        let plan = appState.mappingPlan(for: session)
        let isSynced = appState.syncedSessionIDs.contains(session.id)

        NavigationStack {
            ZStack {
                NocturnalBackdrop()

                ScrollView {
                    VStack(spacing: 16) {
                        GlassSurfaceCard(tint: NocturnalTheme.stageDeep) {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(NocturnalTheme.mediumDate(session.endDate))
                                            .font(.title3.weight(.bold))
                                            .foregroundStyle(.white)
                                        Text("\(NocturnalTheme.clockTime(session.startDate)) – \(NocturnalTheme.clockTime(session.endDate)) • \(DurationFormatter.hoursMinutes(session.totalAsleepDuration)) asleep")
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.70))
                                    }
                                    Spacer()
                                    GlassPillBadge(
                                        icon: isSynced ? "checkmark.seal.fill" : "clock.badge.exclamationmark",
                                        text: isSynced ? "Synced" : "Pending",
                                        tint: isSynced ? NocturnalTheme.accentMint : NocturnalTheme.accentAmber
                                    )
                                }

                                Button {
                                    Task { await appState.syncSessionToHealthKit(session) }
                                } label: {
                                    Label(
                                        isSynced ? "Re-Sync (Deterministic Dedup)" : "Sync Night to Apple Health",
                                        systemImage: "heart.fill"
                                    )
                                    .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.glassProminent)
                                .tint(isSynced ? NocturnalTheme.accentMint : NocturnalTheme.stageDeep)
                                .disabled(appState.isSyncingHealthKit)
                            }
                        }

                        GlassSurfaceCard {
                            HypnogramChartView(session: session)
                        }

                        // Per-night HealthKit Mapping Breakdown
                        GlassSurfaceCard {
                            VStack(alignment: .leading, spacing: 12) {
                                SectionEyebrow("HealthKit Mapping Plan", trailing: "\(plan.totalSamples) Total Samples")

                                mappingSummaryRow(
                                    label: "Raw Orion 30s Epochs",
                                    value: "\(plan.rawEpochCount) epochs"
                                )
                                mappingSummaryRow(
                                    label: "Coalesced HKCategorySample",
                                    value: "\(plan.sleepSegments.count) stage runs + 1 inBed"
                                )
                                mappingSummaryRow(
                                    label: "Vitals HKQuantitySample",
                                    value: "\(plan.vitalSamples.count) records (HR, HRV, Resp, Temp, SpO₂)"
                                )
                                mappingSummaryRow(
                                    label: "Deduplication Keys",
                                    value: "SyncIdentifier + ExternalUUID"
                                )

                                if let firstSegment = plan.sleepSegments.first {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("SAMPLE DETERMINISTIC METADATA")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.white.opacity(0.50))
                                        Text("SyncID: \(firstSegment.syncIdentifier)")
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(NocturnalTheme.accentCyan)
                                            .textSelection(.enabled)
                                        Text("ExternalUUID: \(firstSegment.externalUUID)")
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(.white.opacity(0.68))
                                            .textSelection(.enabled)
                                    }
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                            }
                        }

                        // Preview of Coalesced Segments
                        GlassSurfaceCard {
                            VStack(alignment: .leading, spacing: 10) {
                                SectionEyebrow("Coalesced Sleep Segments", trailing: "Showing first \(min(10, plan.sleepSegments.count)) of \(plan.sleepSegments.count)")

                                ForEach(plan.sleepSegments.prefix(10)) { segment in
                                    HStack(spacing: 10) {
                                        Circle()
                                            .fill(NocturnalTheme.color(for: segment.stage))
                                            .frame(width: 8, height: 8)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(segment.stage.displayName)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.white)
                                            Text("\(NocturnalTheme.clockTime(segment.startDate)) – \(NocturnalTheme.clockTime(segment.endDate)) • \(segment.epochCount) epochs")
                                                .font(.caption2)
                                                .foregroundStyle(.white.opacity(0.58))
                                        }
                                        Spacer()
                                        Text(DurationFormatter.hoursMinutes(segment.duration))
                                            .font(.caption.weight(.bold))
                                            .monospacedDigit()
                                            .foregroundStyle(.white.opacity(0.85))
                                    }
                                    .padding(.vertical, 3)
                                }
                            }
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Night Breakdown")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func mappingSummaryRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.68))
            Spacer()
            Text(value)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
        }
    }
}
