import Foundation
import XCTest
@testable import OrionSleepSyncer

final class ReturnWindowTests: XCTestCase {
    private var gregorian: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        return cal
    }

    private func makeDate(year: Int, month: Int, day: Int) -> Date {
        gregorian.date(from: DateComponents(year: year, month: month, day: day, hour: 8, minute: 0))!
    }

    func testDefaultReturnWindowDec22ToJan21() {
        let dec22 = makeDate(year: 2026, month: 12, day: 22)
        let config = ReturnWindowConfiguration(startDate: dec22, totalNights: 30)
        let demo = DemoDataProvider.makeDemoPayload(calendar: gregorian)
        let synced = Set(demo.sessions.prefix(4).map(\.id))

        let summary = ReturnWindowCalculator.calculate(
            config: config,
            sessions: demo.sessions,
            syncedSessionIDs: synced,
            referenceDate: dec22,
            calendar: gregorian
        )

        XCTAssertEqual(summary.currentNightIndex, 1)
        XCTAssertEqual(summary.nightsElapsed, 0)
        XCTAssertEqual(summary.nightsRemaining, 30)
        XCTAssertEqual(summary.nightsSynced, 4)
        XCTAssertEqual(summary.nightsTrackedTotal, 6)
        XCTAssertFalse(summary.isExpired)

        let endComps = gregorian.dateComponents([.year, .month, .day], from: summary.endDate)
        XCTAssertEqual(endComps.year, 2027)
        XCTAssertEqual(endComps.month, 1)
        XCTAssertEqual(endComps.day, 21)
    }

    func testReturnWindowMidpointAndExpiration() {
        let dec22 = makeDate(year: 2026, month: 12, day: 22)
        let jan06 = makeDate(year: 2027, month: 1, day: 6)
        let jan21 = makeDate(year: 2027, month: 1, day: 21)
        let config = ReturnWindowConfiguration(startDate: dec22, totalNights: 30)

        let mid = ReturnWindowCalculator.calculate(
            config: config,
            sessions: [],
            syncedSessionIDs: [],
            referenceDate: jan06,
            calendar: gregorian
        )
        XCTAssertEqual(mid.nightsElapsed, 15)
        XCTAssertEqual(mid.nightsRemaining, 15)
        XCTAssertEqual(mid.currentNightIndex, 16)

        let expired = ReturnWindowCalculator.calculate(
            config: config,
            sessions: [],
            syncedSessionIDs: [],
            referenceDate: jan21,
            calendar: gregorian
        )
        XCTAssertEqual(expired.nightsElapsed, 30)
        XCTAssertEqual(expired.nightsRemaining, 0)
        XCTAssertTrue(expired.isExpired)
    }
}
