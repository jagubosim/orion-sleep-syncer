import Charts
import SwiftUI

public struct HypnogramChartView: View {
    let session: SleepSession
    @State private var scrubbedDate: Date?

    public init(session: SleepSession) {
        self.session = session
    }

    private var segments: [CoalescedSleepSegment] {
        HealthKitMapper.coalesceEpochs(session.epochs, sessionID: session.id)
    }

    private var scrubbedEpoch: SleepEpoch? {
        guard let scrubbedDate else { return nil }
        return session.epochs.first { $0.startDate <= scrubbedDate && scrubbedDate <= $0.endDate }
            ?? session.epochs.min(by: { abs($0.startDate.timeIntervalSince(scrubbedDate)) < abs($1.startDate.timeIntervalSince(scrubbedDate)) })
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("30s Epoch Hypnogram")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text("\(session.epochs.count) epochs • \(segments.count) HK segments")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.60))
                        .lineLimit(1)
                }
                Spacer()
                if let epoch = scrubbedEpoch {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(NocturnalTheme.color(for: epoch.stage))
                            .frame(width: 8, height: 8)
                        Text("\(epoch.stage.displayName) • \(NocturnalTheme.clockTime(epoch.startDate))")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .glassEffect(.regular.tint(NocturnalTheme.color(for: epoch.stage).opacity(0.24)), in: Capsule())
                } else {
                    Text("Hold to inspect")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }

            Chart {
                ForEach(segments) { segment in
                    let stageColor = NocturnalTheme.color(for: segment.stage)
                    RectangleMark(
                        xStart: .value("Start", segment.startDate),
                        xEnd: .value("End", segment.endDate),
                        yStart: .value("Bottom", Double(segment.stage.chartLevel) - 0.34),
                        yEnd: .value("Top", Double(segment.stage.chartLevel) + 0.34)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [stageColor, stageColor.opacity(0.75)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .cornerRadius(4)
                }

                if let scrubbedDate {
                    RuleMark(x: .value("Selected", scrubbedDate))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .chartXScale(domain: session.startDate...session.endDate)
            .chartXSelection(value: $scrubbedDate)
            .chartYScale(domain: -0.55...3.55)
            .chartYAxis {
                AxisMarks(values: [0, 1, 2, 3]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4]))
                        .foregroundStyle(Color.white.opacity(0.12))
                    AxisValueLabel {
                        if let intVal = value.as(Int.self) {
                            Text(stageAxisLabel(for: intVal))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(stageAxisColor(for: intVal).opacity(0.92))
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .hour, count: 2)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.4))
                        .foregroundStyle(Color.white.opacity(0.08))
                    AxisValueLabel(format: .dateTime.hour(.defaultDigits(amPM: .abbreviated)))
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            .frame(height: 176)
        }
    }

    private func stageAxisLabel(for level: Int) -> String {
        switch level {
        case 0: return "Deep"
        case 1: return "Core"
        case 2: return "REM"
        default: return "Awake"
        }
    }

    private func stageAxisColor(for level: Int) -> Color {
        switch level {
        case 0: return NocturnalTheme.stageDeep
        case 1: return NocturnalTheme.stageCore
        case 2: return NocturnalTheme.stageREM
        default: return NocturnalTheme.stageAwake
        }
    }
}
