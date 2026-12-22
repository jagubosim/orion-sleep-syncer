import Foundation
import XCTest
@testable import OrionSleepSyncer

final class InsightsDecoderTests: XCTestCase {
    func testDecodesNestedDataNightsWithFlexibleFieldNames() throws {
        let json = """
        {
          "data": {
            "nights": [
              {
                "session_id": "night-flex-1",
                "date": "2026-12-22",
                "bedtime": "2026-12-22T04:00:00.000Z",
                "wake_time": "2026-12-22T04:03:00.000Z",
                "score": 87,
                "sleep_stages": [
                  { "t": "2026-12-22T04:00:00Z", "state": "wake" },
                  { "t": "2026-12-22T04:00:30Z", "state": "light" },
                  { "t": "2026-12-22T04:01:00Z", "state": "sws" },
                  { "t": "2026-12-22T04:01:30Z", "state": "deep" },
                  { "t": "2026-12-22T04:02:00Z", "state": "asleep_rem" },
                  { "t": "2026-12-22T04:02:30Z", "state": "n2" }
                ],
                "biometrics": {
                  "avg_heart_rate": 52.5,
                  "resting_heart_rate": 48,
                  "hrv_sdnn_ms": 71.2,
                  "resp_rate": 13.9,
                  "temperature_deviation_c": -0.12,
                  "spo2": 98.5
                }
              }
            ]
          }
        }
        """

        let sessions = try InsightsDecoder.decodeSessions(from: Data(json.utf8))
        XCTAssertEqual(sessions.count, 1)
        let s = try XCTUnwrap(sessions.first)
        XCTAssertEqual(s.id, "night-flex-1")
        XCTAssertEqual(s.nightKey, "2026-12-22")
        XCTAssertEqual(s.sleepScore, 87)
        XCTAssertEqual(s.epochs.map(\.stage), [.awake, .core, .deep, .deep, .rem, .core])
        XCTAssertEqual(s.vitals.averageHeartRateBPM, 52.5)
        XCTAssertEqual(s.vitals.averageHRVSDNNms, 71.2)
        // Summary-only vitals should synthesize midpoint anchor samples for HealthKit write.
        XCTAssertEqual(s.vitals.heartRateSamples.count, 1)
        XCTAssertEqual(s.vitals.hrvSamples.count, 1)
        XCTAssertEqual(s.vitals.spo2Samples.count, 1)
    }

    func testDecodesUnixMillisecondEpochs() throws {
        let baseMs = 1797912000000.0 // Dec 22, 2026 UTC
        let json = """
        {
          "id": "unix-session",
          "epochs": [
            { "timestamp": \(Int64(baseMs)), "stage": "deep" },
            { "timestamp": \(Int64(baseMs + 30_000)), "stage": "rem" }
          ]
        }
        """
        let sessions = try InsightsDecoder.decodeSessions(from: Data(json.utf8))
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions[0].epochs.count, 2)
        XCTAssertEqual(sessions[0].epochs[0].duration, 30, accuracy: 0.001)
        XCTAssertEqual(sessions[0].epochs[1].stage, .rem)
    }
}
