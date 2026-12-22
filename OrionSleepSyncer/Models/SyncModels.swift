import Foundation

public struct CoalescedSleepSegment: Identifiable, Equatable, Sendable {
    public let id: String
    public let startDate: Date
    public let endDate: Date
    public let stage: SleepStage
    public let epochCount: Int
    public let syncIdentifier: String
    public let externalUUID: String

    public var duration: TimeInterval {
        max(0, endDate.timeIntervalSince(startDate))
    }
}

public struct PlannedVitalSample: Identifiable, Equatable, Sendable {
    public enum MetricKind: String, CaseIterable, Sendable {
        case heartRate = "Heart Rate"
        case hrvSDNN = "HRV (SDNN)"
        case respiratoryRate = "Respiratory Rate"
        case bodyTemperature = "Wrist Temperature"
        case bloodOxygen = "Blood Oxygen (SpO₂)"

        public var unitLabel: String {
            switch self {
            case .heartRate: return "bpm"
            case .hrvSDNN: return "ms"
            case .respiratoryRate: return "br/min"
            case .bodyTemperature: return "°C"
            case .bloodOxygen: return "%"
            }
        }
    }

    public let id: String
    public let kind: MetricKind
    public let startDate: Date
    public let endDate: Date
    public let value: Double
    public let syncIdentifier: String
    public let externalUUID: String
}

public struct HealthKitMappingPlan: Equatable, Sendable {
    public let sessionID: String
    public let nightKey: String
    public let rawEpochCount: Int
    public let inBedSegment: CoalescedSleepSegment?
    public let sleepSegments: [CoalescedSleepSegment]
    public let vitalSamples: [PlannedVitalSample]

    public var totalCategorySamples: Int {
        sleepSegments.count + (inBedSegment == nil ? 0 : 1)
    }

    public var totalQuantitySamples: Int {
        vitalSamples.count
    }

    public var totalSamples: Int {
        totalCategorySamples + totalQuantitySamples
    }
}

public struct HealthKitSyncResult: Equatable, Sendable {
    public let sessionID: String
    public let nightKey: String
    public let categorySamplesWritten: Int
    public let quantitySamplesWritten: Int
    public let deduplicatedViaSyncKey: Bool
    public let wroteDirectlyToHealthStore: Bool
    public let timestamp: Date
    public let note: String
}

public struct SyncLogEntry: Identifiable, Equatable, Sendable {
    public enum Level: String, Sendable {
        case info
        case success
        case warning
        case error
    }

    public let id: UUID
    public let timestamp: Date
    public let level: Level
    public let title: String
    public let detail: String

    public init(id: UUID = UUID(), timestamp: Date = Date(), level: Level, title: String, detail: String) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.title = title
        self.detail = detail
    }
}

public struct MCPTranscriptEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let direction: String
    public let summary: String
    public let payload: String

    public init(id: UUID = UUID(), timestamp: Date = Date(), direction: String, summary: String, payload: String) {
        self.id = id
        self.timestamp = timestamp
        self.direction = direction
        self.summary = summary
        self.payload = payload
    }
}
