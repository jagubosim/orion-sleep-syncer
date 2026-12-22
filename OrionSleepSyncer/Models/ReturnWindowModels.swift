import Foundation

public struct ReturnWindowConfiguration: Codable, Equatable, Sendable {
    public var startDate: Date
    public var totalNights: Int

    public init(startDate: Date = Self.defaultStartDate, totalNights: Int = 30) {
        self.startDate = startDate
        self.totalNights = max(1, totalNights)
    }

    /// Default 30-night return window starts Dec 22, 2026 -> ends Jan 21, 2027.
    public static var defaultStartDate: Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 22
        components.hour = 0
        components.minute = 0
        components.second = 0
        return Calendar.current.date(from: components) ?? Date()
    }

    public var endDate: Date {
        Calendar.current.date(byAdding: .day, value: totalNights, to: Calendar.current.startOfDay(for: startDate)) ?? startDate
    }
}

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

public struct ReturnWindowSummary: Equatable, Sendable {
    public let startDate: Date
    public let endDate: Date
    public let totalNights: Int
    public let currentNightIndex: Int
    public let nightsElapsed: Int
    public let nightsRemaining: Int
    public let nightsSynced: Int
    public let nightsTrackedTotal: Int
    public let averageSleepScore: Double
    public let averageAsleepHours: Double
    public let bedtimeConsistencyPercent: Int
    public let trend: SleepTrendDirection
    public let readinessVerdict: String

    public var progressFraction: Double {
        guard totalNights > 0 else { return 0 }
        return min(1.0, max(0.0, Double(nightsElapsed) / Double(totalNights)))
    }

    public var syncCoverageFraction: Double {
        guard nightsTrackedTotal > 0 else { return 0 }
        return min(1.0, Double(nightsSynced) / Double(nightsTrackedTotal))
    }

    public var isExpired: Bool {
        nightsRemaining == 0
    }
}

public enum ReturnWindowCalculator {
    public static func calculate(
        config: ReturnWindowConfiguration,
        sessions: [SleepSession],
        syncedSessionIDs: Set<String>,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> ReturnWindowSummary {
        let startDay = calendar.startOfDay(for: config.startDate)
        let refDay = calendar.startOfDay(for: referenceDate)
        let endDay = calendar.date(byAdding: .day, value: config.totalNights, to: startDay) ?? startDay

        let rawDaysSinceStart = calendar.dateComponents([.day], from: startDay, to: refDay).day ?? 0
        // On Dec 22 (day 0), we are on Night 1 of 30 with 30 nights remaining until Jan 21.
        let clampedElapsed = min(config.totalNights, max(0, rawDaysSinceStart))
        let remaining = max(0, config.totalNights - clampedElapsed)
        let currentNight = min(config.totalNights, max(1, rawDaysSinceStart + 1))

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
            verdict = "Sync your first Orion Sleep night to begin evaluating your 30-night trial."
        } else if avgScore >= 82 && avgAsleepHours >= 7.0 {
            verdict = "Strong recovery profile — \(Int(avgScore.rounded())) avg score across \(sortedSessions.count) nights with \(consistency)% bedtime consistency."
        } else if avgScore >= 72 {
            verdict = "Solid early baseline — keep syncing nightly to track deep & REM gains before Jan 21."
        } else {
            verdict = "Mixed recovery so far — monitor HRV and deep sleep stages over the remaining \(remaining) nights."
        }

        return ReturnWindowSummary(
            startDate: startDay,
            endDate: endDay,
            totalNights: config.totalNights,
            currentNightIndex: currentNight,
            nightsElapsed: clampedElapsed,
            nightsRemaining: remaining,
            nightsSynced: syncedCount,
            nightsTrackedTotal: sortedSessions.count,
            averageSleepScore: avgScore,
            averageAsleepHours: avgAsleepHours,
            bedtimeConsistencyPercent: consistency,
            trend: trend,
            readinessVerdict: verdict
        )
    }

    private static func computeBedtimeConsistency(sessions: [SleepSession], calendar: Calendar) -> Int {
        guard sessions.count >= 2 else { return sessions.isEmpty ? 0 : 95 }
        // Measure bedtime circular offset relative to midnight (in minutes, where 23:00 = -60, 00:30 = +30).
        let offsets: [Double] = sessions.map { session in
            let comps = calendar.dateComponents([.hour, .minute], from: session.startDate)
            let totalMinutes = Double((comps.hour ?? 0) * 60 + (comps.minute ?? 0))
            return totalMinutes >= 720 ? totalMinutes - 1440 : totalMinutes
        }
        let mean = offsets.reduce(0, +) / Double(offsets.count)
        let variance = offsets.map { pow($0 - mean, 2) }.reduce(0, +) / Double(offsets.count)
        let stdDevMinutes = sqrt(variance)
        // 0 min stdDev => 100%, 90 min stdDev => 40%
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
