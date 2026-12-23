import Foundation

public enum SleepTrendDirection: String, Equatable, Sendable {
    case improving = "Improving"
    case steady = "Steady"
    case declining = "Needs Attention"
    case baseline = "Building Baseline"

    public var symbolName: String {
        switch self {
        case .improving: return "arrow.up.right"
        case .steady: return "equal"
        case .declining: return "arrow.down.right"
        case .baseline: return "sparkles"
        }
    }
}

public struct SleepHistorySummary: Equatable, Sendable {
    public let nightsSynced: Int
    public let nightsTrackedTotal: Int
    public let averageSleepScore: Double
    public let averageAsleepHours: Double
    public let bedtimeConsistencyPercent: Int
    public let trend: SleepTrendDirection
    public let readinessVerdict: String
    public let oldestNightDate: Date?
    public let newestNightDate: Date?

    public var syncCoverageFraction: Double {
        guard nightsTrackedTotal > 0 else { return 0 }
        return min(1.0, Double(nightsSynced) / Double(nightsTrackedTotal))
    }
}

public enum SleepHistoryCalculator {
    public static func calculate(
        sessions: [SleepSession],
        syncedSessionIDs: Set<String>,
        calendar: Calendar = .current
    ) -> SleepHistorySummary {
        let sortedSessions = sessions.sorted { $0.endDate < $1.endDate }
        let syncedCount = sortedSessions.filter { syncedSessionIDs.contains($0.id) }.count

        let avgScore: Double
        let avgAsleepHours: Double
        if sortedSessions.isEmpty {
            avgScore = 0
            avgAsleepHours = 0
        } else {
            avgScore = Double(sortedSessions.map(\.sleepScore).reduce(0, +)) / Double(sortedSessions.count)
            avgAsleepHours = sortedSessions.map { $0.totalAsleepDuration / 3600.0 }.reduce(0, +) / Double(sortedSessions.count)
        }

        let consistency = computeBedtimeConsistency(sessions: sortedSessions, calendar: calendar)
        let trend = computeTrend(sessions: sortedSessions)

        let verdict: String
        if sortedSessions.isEmpty {
            verdict = "Sync a night from Orion Sleep to start building your ongoing Apple Health history."
        } else if avgScore >= 82 && avgAsleepHours >= 7.0 {
            verdict = "Strong recovery profile — \(Int(avgScore.rounded())) avg score across \(sortedSessions.count) nights with \(consistency)% bedtime consistency."
        } else if avgScore >= 72 {
            verdict = "Solid baseline — daily sync keeps new nights flowing into Apple Health."
        } else {
            verdict = "Mixed recovery so far — keep syncing nightly to track HRV and deep sleep over time."
        }

        return SleepHistorySummary(
            nightsSynced: syncedCount,
            nightsTrackedTotal: sortedSessions.count,
            averageSleepScore: avgScore,
            averageAsleepHours: avgAsleepHours,
            bedtimeConsistencyPercent: consistency,
            trend: trend,
            readinessVerdict: verdict,
            oldestNightDate: sortedSessions.first?.endDate,
            newestNightDate: sortedSessions.last?.endDate
        )
    }

    private static func computeBedtimeConsistency(sessions: [SleepSession], calendar: Calendar) -> Int {
        guard sessions.count >= 2 else { return sessions.isEmpty ? 0 : 95 }
        let offsets: [Double] = sessions.map { session in
            let comps = calendar.dateComponents([.hour, .minute], from: session.startDate)
            let totalMinutes = Double((comps.hour ?? 0) * 60 + (comps.minute ?? 0))
            return totalMinutes >= 720 ? totalMinutes - 1440 : totalMinutes
        }
        let mean = offsets.reduce(0, +) / Double(offsets.count)
        let variance = offsets.map { pow($0 - mean, 2) }.reduce(0, +) / Double(offsets.count)
        let stdDevMinutes = sqrt(variance)
        let score = max(40, min(100, Int((100.0 - (stdDevMinutes / 90.0) * 60.0).rounded())))
        return score
    }

    private static func computeTrend(sessions: [SleepSession]) -> SleepTrendDirection {
        guard sessions.count >= 4 else { return .baseline }
        let midpoint = sessions.count / 2
        let earlier = sessions.prefix(midpoint)
        let recent = sessions.suffix(sessions.count - midpoint)
        let earlierAvg = Double(earlier.map(\.sleepScore).reduce(0, +)) / Double(earlier.count)
        let recentAvg = Double(recent.map(\.sleepScore).reduce(0, +)) / Double(recent.count)
        let delta = recentAvg - earlierAvg
        if delta >= 2.5 { return .improving }
        if delta <= -2.5 { return .declining }
        return .steady
    }
}

public enum NightRangeSync {
    public static func sessions(
        inStart startDate: Date,
        end endDate: Date,
        from sessions: [SleepSession],
        calendar: Calendar = .current
    ) -> [SleepSession] {
        let startDay = calendar.startOfDay(for: min(startDate, endDate))
        let endDay = calendar.startOfDay(for: max(startDate, endDate))
        return sessions.filter { session in
            let nightDay = calendar.startOfDay(for: session.endDate)
            return nightDay >= startDay && nightDay <= endDay
        }
        .sorted { $0.endDate < $1.endDate }
    }

    public static func shouldWriteNight(alreadyPresentInHealth: Bool) -> Bool {
        !alreadyPresentInHealth
    }
}
