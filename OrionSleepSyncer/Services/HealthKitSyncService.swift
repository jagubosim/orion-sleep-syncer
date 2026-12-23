import Foundation
import HealthKit

public enum HealthKitPermissionStatus: Equatable, Sendable {
    case unavailable
    case notDetermined
    case authorized
    case denied

    public var label: String {
        switch self {
        case .unavailable: return "HealthKit Unavailable"
        case .notDetermined: return "Permission Needed"
        case .authorized: return "Authorized"
        case .denied: return "Write Denied"
        }
    }
}

public enum HealthKitSyncError: Error, LocalizedError, Sendable {
    case unavailable
    case saveFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable:
            return "Apple HealthKit is not available on this device."
        case .saveFailed(let reason):
            return "HealthKit save failed: \(reason)"
        }
    }
}

public final class HealthKitSyncService: @unchecked Sendable {
    private let healthStore: HKHealthStore

    public init(healthStore: HKHealthStore = HKHealthStore()) {
        self.healthStore = healthStore
    }

    public var isAvailable: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    public var writeTypes: Set<HKSampleType> {
        var types: Set<HKSampleType> = []
        if let sleep = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) { types.insert(sleep) }
        if let hr = HKObjectType.quantityType(forIdentifier: .heartRate) { types.insert(hr) }
        if let hrv = HKObjectType.quantityType(forIdentifier: .heartRateVariabilitySDNN) { types.insert(hrv) }
        if let resp = HKObjectType.quantityType(forIdentifier: .respiratoryRate) { types.insert(resp) }
        if let temp = HKObjectType.quantityType(forIdentifier: .bodyTemperature) { types.insert(temp) }
        if let spo2 = HKObjectType.quantityType(forIdentifier: .oxygenSaturation) { types.insert(spo2) }
        return types
    }

    public var readTypes: Set<HKObjectType> {
        Set(writeTypes.map { $0 as HKObjectType })
    }

    public func currentPermissionStatus() -> HealthKitPermissionStatus {
        guard isAvailable else { return .unavailable }
        guard let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
            return .notDetermined
        }
        switch healthStore.authorizationStatus(for: sleepType) {
        case .notDetermined:
            return .notDetermined
        case .sharingAuthorized:
            return .authorized
        case .sharingDenied:
            return .denied
        @unknown default:
            return .notDetermined
        }
    }

    public func requestAuthorization() async throws -> HealthKitPermissionStatus {
        guard isAvailable else {
            throw HealthKitSyncError.unavailable
        }
        try await healthStore.requestAuthorization(toShare: writeTypes, read: readTypes)
        return currentPermissionStatus()
    }

    /// Returns true when Apple Health already stores this night's Orion in-bed (or first sleep) sample.
    public func containsOrionNight(_ session: SleepSession) async -> Bool {
        guard isAvailable, currentPermissionStatus() == .authorized else { return false }
        let plan = HealthKitMapper.buildMappingPlan(for: session)
        guard let syncID = plan.inBedSegment?.syncIdentifier ?? plan.sleepSegments.first?.syncIdentifier,
              let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
            return false
        }

        let windowStart = session.startDate.addingTimeInterval(-6 * 3600)
        let windowEnd = session.endDate.addingTimeInterval(6 * 3600)
        let datePredicate = HKQuery.predicateForSamples(withStart: windowStart, end: windowEnd, options: [])
        let syncPredicate = HKQuery.predicateForObjects(
            withMetadataKey: HKMetadataKeySyncIdentifier,
            allowedValues: [syncID]
        )
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [datePredicate, syncPredicate])

        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: sleepType,
                predicate: predicate,
                limit: 1,
                sortDescriptors: nil
            ) { _, samples, _ in
                continuation.resume(returning: !(samples ?? []).isEmpty)
            }
            healthStore.execute(query)
        }
    }

    /// Writes a mapped sleep session directly to Apple HealthKit using deterministic
    /// `HKMetadataKeySyncIdentifier` + `HKMetadataKeyExternalUUID` deduplication.
    public func syncSession(_ session: SleepSession) async throws -> HealthKitSyncResult {
        let plan = HealthKitMapper.buildMappingPlan(for: session)
        let built = HealthKitMapper.buildHealthKitSamples(from: plan)
        let allSamples: [HKSample] = built.categorySamples + built.quantitySamples

        guard isAvailable else {
            throw HealthKitSyncError.unavailable
        }

        if currentPermissionStatus() == .notDetermined {
            _ = try await requestAuthorization()
        }

        if currentPermissionStatus() == .authorized {
            try await saveObjects(allSamples)
            return HealthKitSyncResult(
                sessionID: session.id,
                nightKey: session.nightKey,
                categorySamplesWritten: built.categorySamples.count,
                quantitySamplesWritten: built.quantitySamples.count,
                deduplicatedViaSyncKey: true,
                wroteDirectlyToHealthStore: true,
                timestamp: Date(),
                note: "Saved \(built.categorySamples.count) sleep category + \(built.quantitySamples.count) vital quantity samples directly to Apple Health with deterministic sync keys."
            )
        } else {
            // Permission was declined in the system sheet — still return accurate mapped verification so caller can inform user.
            return HealthKitSyncResult(
                sessionID: session.id,
                nightKey: session.nightKey,
                categorySamplesWritten: built.categorySamples.count,
                quantitySamplesWritten: built.quantitySamples.count,
                deduplicatedViaSyncKey: true,
                wroteDirectlyToHealthStore: false,
                timestamp: Date(),
                note: "HealthKit write access is not enabled yet. Enable Sleep & Vitals write access in Apple Health → Sharing → Orion Sleep."
            )
        }
    }

    private func saveObjects(_ objects: [HKSample]) async throws {
        guard !objects.isEmpty else { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            healthStore.save(objects) { success, error in
                if let error {
                    continuation.resume(throwing: HealthKitSyncError.saveFailed(error.localizedDescription))
                } else if !success {
                    continuation.resume(throwing: HealthKitSyncError.saveFailed("HealthStore returned false without an error."))
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }
}
