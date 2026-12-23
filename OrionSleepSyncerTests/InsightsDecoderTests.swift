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

    func testDecodesLiveGranularitiesDaySessionsWithIntegerHypnogram() throws {
        let json = """
        {
          "user_id": "fixture-user",
          "timezone": "America/New_York",
          "data_availability": {
            "earliest_date": "2026-12-01",
            "latest_date": "2026-12-22",
            "latest_insight_date": "2026-12-22"
          },
          "granularities": {
            "day": {
              "range": { "start_date": "2026-12-21", "end_date": "2026-12-22", "count": 2 },
              "data": {
                "2026-12-21": {
                  "period_key": "2026-12-21",
                  "granularity": "day",
                  "overview": { "score": null, "rating": null },
                  "metrics": {
                    "sleep_duration": { "value": null, "sessions": [] }
                  }
                },
                "2026-12-22": {
                  "period_key": "2026-12-22",
                  "granularity": "day",
                  "overview": { "score": 81, "rating": "Good" },
                  "sessions": [
                    {
                      "session_id": "live-shape-session",
                      "start_time": "2026-12-22T04:00:00.000Z",
                      "end_time": "2026-12-22T04:02:00.000Z",
                      "is_in_progress": false
                    }
                  ],
                  "metrics": {
                    "sleep_duration": {
                      "value": 2,
                      "sessions": [
                        {
                          "session_id": "live-shape-session",
                          "start_time": "2026-12-22T04:00:00.000Z",
                          "end_time": "2026-12-22T04:02:00.000Z",
                          "hypnogram": [0, 1, 2, 3]
                        }
                      ]
                    },
                    "heart_rate": {
                      "sessions": [
                        { "session_id": "live-shape-session", "average": 54, "min": 48, "values": [60, 55, 52, null] }
                      ]
                    },
                    "hrv": {
                      "sessions": [
                        { "session_id": "live-shape-session", "average": 66, "values": [70, null, 64, 62] }
                      ]
                    },
                    "breath_rate": {
                      "sessions": [
                        { "session_id": "live-shape-session", "average": 14.2, "values": [14.0, 14.1, 14.3, 14.4] }
                      ]
                    }
                  }
                }
              },
              "overview": {
                "2026-12-22": { "score": 81, "rating": "Good" }
              }
            },
            "week": { "range": { "count": 0 }, "data": {}, "overview": {} },
            "month": { "range": { "count": 0 }, "data": {}, "overview": {} }
          }
        }
        """

        let sessions = try InsightsDecoder.decodeSessions(from: Data(json.utf8))
        XCTAssertEqual(sessions.count, 1)
        let session = try XCTUnwrap(sessions.first)
        XCTAssertEqual(session.id, "live-shape-session")
        XCTAssertEqual(session.nightKey, "2026-12-22")
        XCTAssertEqual(session.sleepScore, 81)
        XCTAssertEqual(session.epochs.map(\.stage), [.awake, .core, .deep, .rem])
        XCTAssertEqual(session.epochs.count, 4)
        XCTAssertEqual(session.vitals.averageHeartRateBPM, 54)
        XCTAssertEqual(session.vitals.minimumHeartRateBPM, 48)
        XCTAssertEqual(session.vitals.heartRateSamples.count, 3)
        XCTAssertEqual(session.vitals.hrvSamples.count, 3)
        XCTAssertEqual(session.vitals.respiratoryRateSamples.count, 4)
    }
}
