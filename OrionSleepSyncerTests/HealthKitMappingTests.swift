import Foundation
import HealthKit
import XCTest
@testable import OrionSleepSyncer

final class HealthKitMappingTests: XCTestCase {
    func testStageToHealthKitCategoryMapping() {
        XCTAssertEqual(SleepStage.awake.healthKitValue, .awake)
        XCTAssertEqual(SleepStage.rem.healthKitValue, .asleepREM)
        XCTAssertEqual(SleepStage.core.healthKitValue, .asleepCore)
        XCTAssertEqual(SleepStage.deep.healthKitValue, .asleepDeep)
        XCTAssertEqual(SleepStage.inBed.healthKitValue, .inBed)
    }

    func testCoalescesContiguous30SecondEpochsAndSplitsOnChangeOrGap() {
        let t0 = Date(timeIntervalSince1970: 1_797_912_000)
        let epochs = [
            SleepEpoch(startDate: t0, endDate: t0.addingTimeInterval(30), stage: .core),
            SleepEpoch(startDate: t0.addingTimeInterval(30), endDate: t0.addingTimeInterval(60), stage: .core),
            SleepEpoch(startDate: t0.addingTimeInterval(60), endDate: t0.addingTimeInterval(90), stage: .deep),
            SleepEpoch(startDate: t0.addingTimeInterval(90), endDate: t0.addingTimeInterval(120), stage: .deep),
            // 120-second gap -> must NOT merge with prior deep block
            SleepEpoch(startDate: t0.addingTimeInterval(240), endDate: t0.addingTimeInterval(270), stage: .deep),
            SleepEpoch(startDate: t0.addingTimeInterval(270), endDate: t0.addingTimeInterval(300), stage: .rem),
            SleepEpoch(startDate: t0.addingTimeInterval(300), endDate: t0.addingTimeInterval(330), stage: .awake)
        ]

        let segments = HealthKitMapper.coalesceEpochs(epochs, sessionID: "orion-test-1")
        XCTAssertEqual(segments.count, 5)
        XCTAssertEqual(segments[0].stage, .core)
        XCTAssertEqual(segments[0].epochCount, 2)
        XCTAssertEqual(segments[0].duration, 60, accuracy: 0.001)

        XCTAssertEqual(segments[1].stage, .deep)
        XCTAssertEqual(segments[1].epochCount, 2)
        XCTAssertEqual(segments[1].duration, 60, accuracy: 0.001)

        XCTAssertEqual(segments[2].stage, .deep)
        XCTAssertEqual(segments[2].epochCount, 1)

        XCTAssertEqual(segments[3].stage, .rem)
        XCTAssertEqual(segments[4].stage, .awake)
    }

    func testDeterministicSyncIdentifierAndExternalUUIDDeduplication() throws {
        let session = try XCTUnwrap(DemoDataProvider.makeDemoPayload().sessions.first)

        let planA = HealthKitMapper.buildMappingPlan(for: session)
        let planB = HealthKitMapper.buildMappingPlan(for: session)

        XCTAssertEqual(planA, planB)
        XCTAssertNotNil(planA.inBedSegment)
        XCTAssertGreaterThan(planA.sleepSegments.count, 10)
        XCTAssertGreaterThan(planA.vitalSamples.count, 20)

        let builtA = HealthKitMapper.buildHealthKitSamples(from: planA)
        let builtB = HealthKitMapper.buildHealthKitSamples(from: planB)

        XCTAssertEqual(builtA.categorySamples.count, builtB.categorySamples.count)
        XCTAssertEqual(builtA.quantitySamples.count, builtB.quantitySamples.count)

        // Verify every sample has deterministic HKMetadataKeySyncIdentifier + HKMetadataKeyExternalUUID.
        for (sampleA, sampleB) in zip(builtA.categorySamples, builtB.categorySamples) {
            let idA = sampleA.metadata?[HKMetadataKeySyncIdentifier] as? String
            let idB = sampleB.metadata?[HKMetadataKeySyncIdentifier] as? String
            let uuidA = sampleA.metadata?[HKMetadataKeyExternalUUID] as? String
            let uuidB = sampleB.metadata?[HKMetadataKeyExternalUUID] as? String
            XCTAssertNotNil(idA)
            XCTAssertEqual(idA, idB)
            XCTAssertNotNil(uuidA)
            XCTAssertEqual(uuidA, uuidB)
            XCTAssertNotNil(UUID(uuidString: uuidA ?? ""))
        }

        // Verify SpO2 fraction scaling (98.4% -> 0.984 in HKUnit.percent()).
        let spo2Samples = builtA.quantitySamples.filter {
            $0.quantityType == HKObjectType.quantityType(forIdentifier: .oxygenSaturation)
        }
        XCTAssertFalse(spo2Samples.isEmpty)
        for sample in spo2Samples {
            let fraction = sample.quantity.doubleValue(for: .percent())
            XCTAssertGreaterThan(fraction, 0.90)
            XCTAssertLessThanOrEqual(fraction, 1.0)
        }
    }
}
