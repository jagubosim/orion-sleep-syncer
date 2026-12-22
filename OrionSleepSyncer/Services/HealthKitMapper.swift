import CryptoKit
import Foundation
import HealthKit

public enum HealthKitMapper {
    public static let syncVersion = 1

    /// Produces a deterministic HealthKit mapping plan from an Orion Sleep session:
    /// - Coalesces contiguous 30-second epochs of identical stage into continuous sleep intervals.
    /// - Generates a single `inBed` envelope category sample covering the session bounds.
    /// - Maps vitals into planned quantity samples.
    /// - Stamps every sample with deterministic `HKMetadataKeySyncIdentifier` and `HKMetadataKeyExternalUUID`.
    public static func buildMappingPlan(for session: SleepSession) -> HealthKitMappingPlan {
        let coalesced = coalesceEpochs(session.epochs, sessionID: session.id)

        let inBedStart = session.startDate
        let inBedEnd = session.endDate
        let inBedSegment: CoalescedSleepSegment?
        if inBedEnd > inBedStart {
            let syncID = syncIdentifier(sessionID: session.id, metric: "sleep.inBed", startDate: inBedStart, endDate: inBedEnd)
            inBedSegment = CoalescedSleepSegment(
                id: syncID,
                startDate: inBedStart,
                endDate: inBedEnd,
                stage: .inBed,
                epochCount: session.epochs.count,
                syncIdentifier: syncID,
                externalUUID: deterministicUUID(for: syncID)
            )
        } else {
            inBedSegment = nil
        }

        let vitalSamples = buildPlannedVitals(for: session)

        return HealthKitMappingPlan(
            sessionID: session.id,
            nightKey: session.nightKey,
            rawEpochCount: session.epochs.count,
            inBedSegment: inBedSegment,
            sleepSegments: coalesced,
            vitalSamples: vitalSamples
        )
    }

    /// Coalesces adjacent epochs with the same sleep stage (gap <= 1 second) to keep HealthKit clean
    /// while preserving exact 30-second boundary fidelity.
    public static func coalesceEpochs(
        _ epochs: [SleepEpoch],
        sessionID: String,
        maxGapSeconds: TimeInterval = 1.0
    ) -> [CoalescedSleepSegment] {
        let sorted = epochs
            .filter { $0.endDate > $0.startDate && $0.stage != .inBed }
            .sorted { $0.startDate < $1.startDate }

        guard !sorted.isEmpty else { return [] }

        var segments: [CoalescedSleepSegment] = []
        var runStart = sorted[0].startDate
        var runEnd = sorted[0].endDate
        var runStage = sorted[0].stage
        var runCount = 1

        func flushCurrent() {
            let syncID = syncIdentifier(
                sessionID: sessionID,
                metric: "sleep.\(runStage.rawValue)",
                startDate: runStart,
                endDate: runEnd
            )
            segments.append(
                CoalescedSleepSegment(
                    id: syncID,
                    startDate: runStart,
                    endDate: runEnd,
                    stage: runStage,
                    epochCount: runCount,
                    syncIdentifier: syncID,
                    externalUUID: deterministicUUID(for: syncID)
                )
            )
        }

        for epoch in sorted.dropFirst() {
            let gap = epoch.startDate.timeIntervalSince(runEnd)
            if epoch.stage == runStage && gap <= maxGapSeconds && gap >= -maxGapSeconds {
                runEnd = max(runEnd, epoch.endDate)
                runCount += 1
            } else {
                flushCurrent()
                runStart = epoch.startDate
                runEnd = epoch.endDate
                runStage = epoch.stage
                runCount = 1
            }
        }
        flushCurrent()

        return segments
    }

    public static func buildHealthKitSamples(from plan: HealthKitMappingPlan) -> (categorySamples: [HKCategorySample], quantitySamples: [HKQuantitySample]) {
        var categorySamples: [HKCategorySample] = []
        var quantitySamples: [HKQuantitySample] = []

        if let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) {
            if let inBed = plan.inBedSegment {
                categorySamples.append(
                    HKCategorySample(
                        type: sleepType,
                        value: SleepStage.inBed.healthKitValue.rawValue,
                        start: inBed.startDate,
                        end: inBed.endDate,
                        metadata: metadata(
                            syncIdentifier: inBed.syncIdentifier,
                            externalUUID: inBed.externalUUID,
                            sessionID: plan.sessionID,
                            extra: ["OrionEpochCount": inBed.epochCount]
                        )
                    )
                )
            }

            for segment in plan.sleepSegments {
                categorySamples.append(
                    HKCategorySample(
                        type: sleepType,
                        value: segment.stage.healthKitValue.rawValue,
                        start: segment.startDate,
                        end: segment.endDate,
                        metadata: metadata(
                            syncIdentifier: segment.syncIdentifier,
                            externalUUID: segment.externalUUID,
                            sessionID: plan.sessionID,
                            extra: [
                                "OrionEpochCount": segment.epochCount,
                                "OrionSleepStage": segment.stage.rawValue
                            ]
                        )
                    )
                )
            }
        }

        for vital in plan.vitalSamples {
            if let sample = makeQuantitySample(vital, sessionID: plan.sessionID) {
                quantitySamples.append(sample)
            }
        }

        return (categorySamples, quantitySamples)
    }

    // MARK: - Deterministic Deduplication Keys

    public static func syncIdentifier(
        sessionID: String,
        metric: String,
        startDate: Date,
        endDate: Date
    ) -> String {
        let startSec = Int(startDate.timeIntervalSince1970.rounded())
        let endSec = Int(endDate.timeIntervalSince1970.rounded())
        let cleanSession = sessionID
            .replacingOccurrences(of: " ", with: "_")
            .lowercased()
        return "orion.sleep.\(cleanSession).\(metric).\(startSec).\(endSec)"
    }

    /// Generates a stable RFC 4122-shaped UUID string derived via SHA-256 of the sync identifier.
    public static func deterministicUUID(for syncIdentifier: String) -> String {
        let digest = Array(SHA256.hash(data: Data(syncIdentifier.utf8)))
        var bytes = Array(digest.prefix(16))
        // Set version 5 bits and RFC 4122 variant bits for valid UUID representation.
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let uuid = uuid_t(
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        )
        return UUID(uuid: uuid).uuidString
    }

    // MARK: - Private Builders

    private static func buildPlannedVitals(for session: SleepSession) -> [PlannedVitalSample] {
        var result: [PlannedVitalSample] = []

        func appendSeries(_ points: [VitalSamplePoint], kind: PlannedVitalSample.MetricKind, metricKey: String) {
            for point in points {
                let start = point.timestamp
                let end = point.timestamp
                let syncID = syncIdentifier(sessionID: session.id, metric: "vital.\(metricKey)", startDate: start, endDate: end)
                result.append(
                    PlannedVitalSample(
                        id: syncID,
                        kind: kind,
                        startDate: start,
                        endDate: end,
                        value: point.value,
                        syncIdentifier: syncID,
                        externalUUID: deterministicUUID(for: syncID)
                    )
                )
            }
        }

        appendSeries(session.vitals.heartRateSamples, kind: .heartRate, metricKey: "hr")
        appendSeries(session.vitals.hrvSamples, kind: .hrvSDNN, metricKey: "hrv_sdnn")
        appendSeries(session.vitals.respiratoryRateSamples, kind: .respiratoryRate, metricKey: "resp_rate")
        appendSeries(session.vitals.temperatureSamples, kind: .bodyTemperature, metricKey: "wrist_temp")
        appendSeries(session.vitals.spo2Samples, kind: .bloodOxygen, metricKey: "spo2")

        return result
    }

    private static func makeQuantitySample(_ vital: PlannedVitalSample, sessionID: String) -> HKQuantitySample? {
        let meta = metadata(
            syncIdentifier: vital.syncIdentifier,
            externalUUID: vital.externalUUID,
            sessionID: sessionID
        )

        switch vital.kind {
        case .heartRate:
            guard let type = HKObjectType.quantityType(forIdentifier: .heartRate) else { return nil }
            let unit = HKUnit.count().unitDivided(by: .minute())
            return HKQuantitySample(
                type: type,
                quantity: HKQuantity(unit: unit, doubleValue: vital.value),
                start: vital.startDate,
                end: vital.endDate,
                metadata: meta
            )

        case .hrvSDNN:
            guard let type = HKObjectType.quantityType(forIdentifier: .heartRateVariabilitySDNN) else { return nil }
            let unit = HKUnit.secondUnit(with: .milli)
            return HKQuantitySample(
                type: type,
                quantity: HKQuantity(unit: unit, doubleValue: vital.value),
                start: vital.startDate,
                end: vital.endDate,
                metadata: meta
            )

        case .respiratoryRate:
            guard let type = HKObjectType.quantityType(forIdentifier: .respiratoryRate) else { return nil }
            let unit = HKUnit.count().unitDivided(by: .minute())
            return HKQuantitySample(
                type: type,
                quantity: HKQuantity(unit: unit, doubleValue: vital.value),
                start: vital.startDate,
                end: vital.endDate,
                metadata: meta
            )

        case .bodyTemperature:
            // Baseline 36.5 °C + deviation when value looks like a delta (-3...3 °C), otherwise absolute °C.
            guard let type = HKObjectType.quantityType(forIdentifier: .bodyTemperature) else { return nil }
            let absoluteCelsius = abs(vital.value) < 5.0 ? (36.5 + vital.value) : vital.value
            return HKQuantitySample(
                type: type,
                quantity: HKQuantity(unit: .degreeCelsius(), doubleValue: absoluteCelsius),
                start: vital.startDate,
                end: vital.endDate,
                metadata: meta
            )

        case .bloodOxygen:
            guard let type = HKObjectType.quantityType(forIdentifier: .oxygenSaturation) else { return nil }
            let fraction = vital.value > 1.0 ? min(1.0, vital.value / 100.0) : max(0.0, vital.value)
            return HKQuantitySample(
                type: type,
                quantity: HKQuantity(unit: .percent(), doubleValue: fraction),
                start: vital.startDate,
                end: vital.endDate,
                metadata: meta
            )
        }
    }

    private static func metadata(
        syncIdentifier: String,
        externalUUID: String,
        sessionID: String,
        extra: [String: Any] = [:]
    ) -> [String: Any] {
        var dict: [String: Any] = [
            HKMetadataKeySyncIdentifier: syncIdentifier,
            HKMetadataKeySyncVersion: syncVersion,
            HKMetadataKeyExternalUUID: externalUUID,
            "OrionSleepSessionID": sessionID,
            "OrionSleepSource": "https://mcp.orionsleep.com"
        ]
        for (k, v) in extra {
            dict[k] = v
        }
        return dict
    }
}
