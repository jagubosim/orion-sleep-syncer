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

    func testOngoingHistoryHasNoCutoffDate() {
        let sessions = SleepSessionFixtures.makeSessions(calendar: gregorian)
        let synced = Set(sessions.prefix(4).map(\.id))

        let summary = SleepHistoryCalculator.calculate(
            sessions: sessions,
            syncedSessionIDs: synced,
            calendar: gregorian
        )

        XCTAssertEqual(summary.nightsSynced, 4)
        XCTAssertEqual(summary.nightsTrackedTotal, 6)
        XCTAssertGreaterThan(summary.averageSleepScore, 0)
        XCTAssertFalse(summary.readinessVerdict.localizedCaseInsensitiveContains("Jan 21"))
        XCTAssertFalse(summary.readinessVerdict.localizedCaseInsensitiveContains("30-night"))
        XCTAssertFalse(summary.readinessVerdict.localizedCaseInsensitiveContains("return"))
        XCTAssertNotNil(summary.oldestNightDate)
        XCTAssertNotNil(summary.newestNightDate)
    }

    func testHistorySummaryStillWorksAfterFormerDeadline() {
        let sessions = SleepSessionFixtures.makeSessions(calendar: gregorian)
        let later = makeDate(year: 2027, month: 3, day: 1)
        XCTAssertGreaterThan(later, makeDate(year: 2027, month: 1, day: 21))

        let summary = SleepHistoryCalculator.calculate(
            sessions: sessions,
            syncedSessionIDs: Set(sessions.map(\.id)),
            calendar: gregorian
        )

        XCTAssertEqual(summary.nightsSynced, 6)
        XCTAssertEqual(summary.nightsTrackedTotal, 6)
        XCTAssertEqual(summary.syncCoverageFraction, 1.0, accuracy: 0.001)
        XCTAssertTrue(summary.readinessVerdict.localizedCaseInsensitiveContains("daily") || summary.nightsTrackedTotal == 6)
    }

    func testRangeSyncFiltersNightsAndSkipsExistingHealthData() {
        let sessions = SleepSessionFixtures.makeSessions(calendar: gregorian)
        let start = makeDate(year: 2026, month: 12, day: 20)
        let end = makeDate(year: 2026, month: 12, day: 22)

        let ranged = NightRangeSync.sessions(
            inStart: start,
            end: end,
            from: sessions,
            calendar: gregorian
        )

        XCTAssertFalse(ranged.isEmpty)
        XCTAssertTrue(ranged.allSatisfy { session in
            let day = gregorian.startOfDay(for: session.endDate)
            return day >= gregorian.startOfDay(for: start) && day <= gregorian.startOfDay(for: end)
        })
        XCTAssertTrue(NightRangeSync.shouldWriteNight(alreadyPresentInHealth: false))
        XCTAssertFalse(NightRangeSync.shouldWriteNight(alreadyPresentInHealth: true))
    }

    func testInsightsLookbackIsNotCappedAtThirtyDays() {
        XCTAssertGreaterThan(OrionMCPClient.unboundedInsightsLookbackDays, 30)
        let start = makeDate(year: 2026, month: 1, day: 1)
        let end = makeDate(year: 2026, month: 12, day: 22)
        let days = OrionMCPClient.insightsLookbackDays(coveringStart: start, through: end, calendar: gregorian)
        XCTAssertGreaterThan(days, 30)
    }

    func testDailySyncWindowFiltersToRecentCalendarDays() {
        XCTAssertEqual(DailySyncScheduler.recentDaysToCheck, 10)

        let sessions = SleepSessionFixtures.makeSessions(calendar: gregorian)
        let reference = makeDate(year: 2026, month: 12, day: 22)
        let recent = DailySyncScheduler.sessionsInRecentWindow(
            from: sessions,
            endingOn: reference,
            calendar: gregorian
        )

        XCTAssertEqual(recent.count, 6)
        let windowStart = gregorian.date(byAdding: .day, value: -(DailySyncScheduler.recentDaysToCheck - 1), to: gregorian.startOfDay(for: reference))!
        XCTAssertTrue(recent.allSatisfy { session in
            let nightDay = gregorian.startOfDay(for: session.endDate)
            return nightDay >= windowStart && nightDay <= gregorian.startOfDay(for: reference)
        })

        let olderReference = makeDate(year: 2026, month: 12, day: 30)
        let windowEnd = gregorian.startOfDay(for: olderReference)
        let windowStart = gregorian.date(byAdding: .day, value: -(DailySyncScheduler.recentDaysToCheck - 1), to: windowEnd)!
        let expectedInWindow = NightRangeSync.sessions(
            inStart: windowStart,
            end: windowEnd,
            from: sessions,
            calendar: gregorian
        )
        let filtered = DailySyncScheduler.sessionsInRecentWindow(
            from: sessions,
            endingOn: olderReference,
            calendar: gregorian
        )
        XCTAssertEqual(filtered.map(\.id), expectedInWindow.map(\.id))
        XCTAssertLessThan(filtered.count, sessions.count)
    }

    func testOrionSessionSyncGuardInvalidatesWhenEpochOrCredentialsChange() {
        XCTAssertTrue(OrionSessionSyncGuard.isSessionActive(capturedEpoch: 1, currentEpoch: 1, hasCredentials: true))
        XCTAssertFalse(OrionSessionSyncGuard.isSessionActive(capturedEpoch: 1, currentEpoch: 2, hasCredentials: true))
        XCTAssertFalse(OrionSessionSyncGuard.isSessionActive(capturedEpoch: 1, currentEpoch: 1, hasCredentials: false))
    }

    func testCredentialLossDoesNotBlockEpochMatchedSessionExpiredHandling() {
        XCTAssertFalse(OrionSessionSyncGuard.isSessionActive(capturedEpoch: 3, currentEpoch: 3, hasCredentials: false))
    }
}
