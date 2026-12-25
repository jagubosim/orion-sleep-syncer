import Foundation
import HealthKit

public enum SleepStage: String, Codable, CaseIterable, Sendable, Identifiable {
    case awake
    case rem
    case core
    case deep
    case inBed

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .awake: return "Awake"
        case .rem: return "REM"
        case .core: return "Core"
        case .deep: return "Deep"
        case .inBed: return "In Bed"
        }
    }

    /// Vertical hypnogram rank (higher = lighter / more awake).
    public var chartLevel: Int {
        switch self {
        case .deep: return 0
        case .core: return 1
        case .rem: return 2
        case .awake: return 3
        case .inBed: return 3
        }
    }

    public var healthKitValue: HKCategoryValueSleepAnalysis {
        switch self {
        case .awake: return .awake
        case .rem: return .asleepREM
        case .core: return .asleepCore
        case .deep: return .asleepDeep
        case .inBed: return .inBed
        }
    }

    public var healthKitLabel: String {
        switch self {
        case .awake: return "HKCategoryValueSleepAnalysis.awake"
        case .rem: return "HKCategoryValueSleepAnalysis.asleepREM"
        case .core: return "HKCategoryValueSleepAnalysis.asleepCore"
        case .deep: return "HKCategoryValueSleepAnalysis.asleepDeep"
        case .inBed: return "HKCategoryValueSleepAnalysis.inBed"
        }
    }

    public static func fromOrionLabel(_ raw: String) -> SleepStage {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")

        switch normalized {
        case "awake", "wake", "w", "0", "out_of_bed", "restless":
            return .awake
        case "rem", "asleep_rem", "asleeprem", "r", "rapid_eye_movement", "3":
            return .rem
        case "deep", "asleep_deep", "asleepdeep", "sws", "n3", "d", "slow_wave", "4":
            return .deep
        case "in_bed", "inbed", "bed":
            return .inBed
        case "core", "light", "asleep_core", "asleepcore", "n1", "n2", "l", "asleep", "sleep", "1", "2":
            return .core
        default:
            return .core
        }
    }

    /// Live `get_insights` hypnograms are integer 30-second stages:
    /// 0 awake, 1 light/core, 2 deep, 3 REM.
    public static func fromOrionHypnogramCode(_ code: Int) -> SleepStage {
        switch code {
        case 0: return .awake
        case 1: return .core
        case 2: return .deep
        case 3: return .rem
        default: return .core
        }
    }
}

public struct SleepEpoch: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let startDate: Date
    public let endDate: Date
    public let stage: SleepStage

    public var duration: TimeInterval {
        max(0, endDate.timeIntervalSince(startDate))
    }

    public init(id: String? = nil, startDate: Date, endDate: Date, stage: SleepStage) {
        self.startDate = startDate
        self.endDate = endDate
        self.stage = stage
        self.id = id ?? "\(Int(startDate.timeIntervalSince1970))-\(stage.rawValue)"
    }
}

public struct VitalSamplePoint: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let timestamp: Date
    public let value: Double

    public init(id: String? = nil, timestamp: Date, value: Double) {
        self.timestamp = timestamp
        self.value = value
        self.id = id ?? "\(Int(timestamp.timeIntervalSince1970))-\(Int((value * 100).rounded()))"
    }
}

public struct SleepVitals: Codable, Equatable, Sendable {
    public let averageHeartRateBPM: Double?
    public let minimumHeartRateBPM: Double?
    public let averageHRVSDNNms: Double?
    public let averageRespiratoryRateBrPM: Double?
    public let temperatureDeviationCelsius: Double?
    public let averageSpO2Percent: Double?

    public let heartRateSamples: [VitalSamplePoint]
    public let hrvSamples: [VitalSamplePoint]
    public let respiratoryRateSamples: [VitalSamplePoint]
    public let temperatureSamples: [VitalSamplePoint]
    public let spo2Samples: [VitalSamplePoint]

    public init(
        averageHeartRateBPM: Double? = nil,
        minimumHeartRateBPM: Double? = nil,
        averageHRVSDNNms: Double? = nil,
        averageRespiratoryRateBrPM: Double? = nil,
        temperatureDeviationCelsius: Double? = nil,
        averageSpO2Percent: Double? = nil,
        heartRateSamples: [VitalSamplePoint] = [],
        hrvSamples: [VitalSamplePoint] = [],
        respiratoryRateSamples: [VitalSamplePoint] = [],
        temperatureSamples: [VitalSamplePoint] = [],
        spo2Samples: [VitalSamplePoint] = []
    ) {
        self.averageHeartRateBPM = averageHeartRateBPM
        self.minimumHeartRateBPM = minimumHeartRateBPM
        self.averageHRVSDNNms = averageHRVSDNNms
        self.averageRespiratoryRateBrPM = averageRespiratoryRateBrPM
        self.temperatureDeviationCelsius = temperatureDeviationCelsius
        self.averageSpO2Percent = averageSpO2Percent
        self.heartRateSamples = heartRateSamples
        self.hrvSamples = hrvSamples
        self.respiratoryRateSamples = respiratoryRateSamples
        self.temperatureSamples = temperatureSamples
        self.spo2Samples = spo2Samples
    }

    public var totalTimeSeriesCount: Int {
        heartRateSamples.count
        + hrvSamples.count
        + respiratoryRateSamples.count
        + temperatureSamples.count
        + spo2Samples.count
    }
}

public struct StageBreakdown: Equatable, Sendable {
    public let deepSeconds: TimeInterval
    public let coreSeconds: TimeInterval
    public let remSeconds: TimeInterval
    public let awakeSeconds: TimeInterval
    public let inBedSeconds: TimeInterval

    public var totalAsleepSeconds: TimeInterval {
        deepSeconds + coreSeconds + remSeconds
    }

    public var totalTrackedSeconds: TimeInterval {
        totalAsleepSeconds + awakeSeconds
    }

    public var efficiencyPercent: Double {
        guard totalTrackedSeconds > 0 else { return 0 }
        return min(100, (totalAsleepSeconds / totalTrackedSeconds) * 100)
    }

    public func fraction(for stage: SleepStage) -> Double {
        let denom = max(totalTrackedSeconds, 1)
        switch stage {
        case .deep: return deepSeconds / denom
        case .core: return coreSeconds / denom
        case .rem: return remSeconds / denom
        case .awake: return awakeSeconds / denom
        case .inBed: return inBedSeconds / denom
        }
    }

    public func duration(for stage: SleepStage) -> TimeInterval {
        switch stage {
        case .deep: return deepSeconds
        case .core: return coreSeconds
        case .rem: return remSeconds
        case .awake: return awakeSeconds
        case .inBed: return inBedSeconds
        }
    }
}

public struct SleepSession: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    /// Calendar day string (YYYY-MM-DD) for the wake date (e.g., "2026-12-22").
    public let nightKey: String
    public let startDate: Date
    public let endDate: Date
    public let sleepScore: Int
    public let readinessSummary: String?
    public let epochs: [SleepEpoch]
    public let vitals: SleepVitals
    public let source: String

    public init(
        id: String,
        nightKey: String,
        startDate: Date,
        endDate: Date,
        sleepScore: Int,
        readinessSummary: String? = nil,
        epochs: [SleepEpoch],
        vitals: SleepVitals,
        source: String = "orion-mcp"
    ) {
        self.id = id
        self.nightKey = nightKey
        self.startDate = startDate
        self.endDate = endDate
        self.sleepScore = sleepScore
        self.readinessSummary = readinessSummary
        self.epochs = epochs
        self.vitals = vitals
        self.source = source
    }

    public var stageBreakdown: StageBreakdown {
        var deep: TimeInterval = 0
        var core: TimeInterval = 0
        var rem: TimeInterval = 0
        var awake: TimeInterval = 0
        var inBed: TimeInterval = 0

        for epoch in epochs {
            switch epoch.stage {
            case .deep: deep += epoch.duration
            case .core: core += epoch.duration
            case .rem: rem += epoch.duration
            case .awake: awake += epoch.duration
            case .inBed: inBed += epoch.duration
            }
        }

        let envelopeInBed = max(inBed, max(0, endDate.timeIntervalSince(startDate)))
        return StageBreakdown(
            deepSeconds: deep,
            coreSeconds: core,
            remSeconds: rem,
            awakeSeconds: awake,
            inBedSeconds: envelopeInBed
        )
    }

    public var totalAsleepDuration: TimeInterval {
        stageBreakdown.totalAsleepSeconds
    }

    public var inBedDuration: TimeInterval {
        max(0, endDate.timeIntervalSince(startDate))
    }
}

public extension Array where Element == SleepSession {
    /// Keeps older in-memory nights when a partial Orion fetch returns only a recent window; fetched rows win on ID collision.
    func mergingFetchedOrionSessions(_ fetched: [SleepSession]) -> [SleepSession] {
        var byID = Dictionary(uniqueKeysWithValues: map { ($0.id, $0) })
        for session in fetched {
            byID[session.id] = session
        }
        return byID.values.sorted { $0.endDate > $1.endDate }
    }
}

public enum DurationFormatter {
    public static func hoursMinutes(_ seconds: TimeInterval) -> String {
        let totalMinutes = Int((seconds / 60).rounded())
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        return "\(minutes)m"
    }

    public static func shortHours(_ seconds: TimeInterval) -> String {
        String(format: "%.1fh", seconds / 3600)
    }
}
