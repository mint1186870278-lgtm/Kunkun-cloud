import Foundation
import XCTest
@testable import KunkunCore

func instant(_ text: String) -> Date {
    guard let date = ISO8601DateFormatter().date(from: text) else {
        preconditionFailure("Invalid test fixture timestamp: \(text)")
    }
    return date
}

func schedule(_ bedHour: Int = 23, _ bedMinute: Int = 0,
              _ wakeHour: Int = 7, _ wakeMinute: Int = 0) throws -> SleepSchedule {
    try SleepSchedule(bedtime: LocalTime(hour: bedHour, minute: bedMinute),
                      wakeTime: LocalTime(hour: wakeHour, minute: wakeMinute))
}

func context(_ date: Date, zone: String = "Asia/Shanghai") -> ScheduleContext {
    ScheduleContext(now: date, calendar: Calendar(identifier: .gregorian), timeZone: TimeZone(identifier: zone)!)
}

final class SleepScheduleTests: XCTestCase {
    func testCrossMidnightKeepsTheSameWindowAndUsesHalfOpenBoundaries() throws {
        let plan = try schedule()
        let before = try SleepScheduleLogic.evaluate(plan, in: context(instant("2026-12-05T22:59:59+08:00")))
        let start = instant("2026-12-05T23:00:00+08:00")
        let wake = instant("2026-12-06T07:00:00+08:00")
        XCTAssertNil(before.activeWindow)
        XCTAssertEqual(try before.nextBedtime.get(), start)
        XCTAssertEqual(try before.nextWakeTime.get(), wake)
        let atBed = try SleepScheduleLogic.evaluate(plan, in: context(start))
        let midnight = try SleepScheduleLogic.evaluate(plan, in: context(instant("2026-12-06T00:00:00+08:00")))
        let beforeWake = try SleepScheduleLogic.evaluate(plan, in: context(wake.addingTimeInterval(-1)))
        XCTAssertEqual(atBed.activeWindow, midnight.activeWindow)
        XCTAssertEqual(atBed.activeWindow, beforeWake.activeWindow)
        XCTAssertEqual(atBed.activeWindow?.start, start)
        XCTAssertEqual(atBed.activeWindow?.end, wake)
        let atWake = try SleepScheduleLogic.evaluate(plan, in: context(wake))
        XCTAssertNil(atWake.activeWindow)
        XCTAssertEqual(try atWake.nextWakeTime.get(), instant("2026-12-07T07:00:00+08:00"))
    }

    func testOrdinaryWindowAndStrictlyFutureBoundaries() throws {
        let plan = try schedule(10, 15, 11, 45)
        let start = instant("2026-12-05T10:15:00+08:00")
        let atStart = try SleepScheduleLogic.evaluate(plan, in: context(start))
        XCTAssertEqual(atStart.activeWindow?.start, start)
        XCTAssertEqual(try atStart.nextBedtime.get(), instant("2026-12-06T10:15:00+08:00"))
        XCTAssertEqual(try atStart.nextWakeTime.get(), instant("2026-12-05T11:45:00+08:00"))
        XCTAssertNil(try SleepScheduleLogic.evaluate(plan, in: context(instant("2026-12-05T11:45:00+08:00"))).activeWindow)
    }

    func testUnlockUsesFiveElapsedMinutesAndStopsAtWake() throws {
        let plan = try schedule()
        let start = instant("2026-12-05T23:07:42+08:00")
        let window = try XCTUnwrap(SleepScheduleLogic.evaluate(plan, in: context(start)).activeWindow)
        XCTAssertEqual(window.unlockDeadline(from: start), instant("2026-12-05T23:12:42+08:00"))
        XCTAssertEqual(window.unlockDeadline(from: instant("2026-12-06T06:58:00+08:00")), window.end)
        XCTAssertNil(window.unlockDeadline(from: window.end))
        XCTAssertNil(window.unlockDeadline(from: window.start.addingTimeInterval(-1)))
    }

    func testExplicitTimeZoneOverridesInjectedCalendarZone() throws {
        let plan = try schedule()
        let date = instant("2026-12-05T15:10:00Z")
        let shanghai = try SleepScheduleLogic.evaluate(plan, in: context(date))
        let utc = try SleepScheduleLogic.evaluate(plan, in: context(date, zone: "UTC"))
        XCTAssertEqual(shanghai.activeWindow?.timeZoneIdentifier, "Asia/Shanghai")
        XCTAssertNil(utc.activeWindow)
    }

    func testDSTChangesElapsedWindowLength() throws {
        let plan = try schedule()
        let spring = try XCTUnwrap(SleepScheduleLogic.evaluate(plan, in: context(
            instant("2026-03-08T04:15:00-04:00"), zone: "America/New_York")).activeWindow)
        let autumn = try XCTUnwrap(SleepScheduleLogic.evaluate(plan, in: context(
            instant("2026-11-01T04:15:00-05:00"), zone: "America/New_York")).activeWindow)
        XCTAssertEqual(spring.end.timeIntervalSince(spring.start), 7 * 3600)
        XCTAssertEqual(autumn.end.timeIntervalSince(autumn.start), 9 * 3600)
    }

    func testNonexistentAndRepeatedBoundariesNeedDecisions() throws {
        let skipped = try schedule(2, 30, 5, 0)
        let beforeGap = context(instant("2026-03-08T01:45:00-05:00"), zone: "America/New_York")
        let upcoming = try SleepScheduleLogic.evaluate(skipped, in: beforeGap)
        XCTAssertThrowsError(try upcoming.nextBedtime.get()) { error in
            guard let issue = error as? ScheduleIssue, case .nonexistentTime = issue else {
                return XCTFail("Expected the DST gap, got \(error)")
            }
        }
        let repeated = try schedule(1, 30, 5, 0)
        let afterFold = context(instant("2026-11-01T02:15:00-05:00"), zone: "America/New_York")
        XCTAssertThrowsError(try SleepScheduleLogic.evaluate(repeated, in: afterFold)) { error in
            guard let issue = error as? ScheduleIssue, case .ambiguousTime = issue else {
                return XCTFail("Expected the DST fold, got \(error)")
            }
        }
    }

    func testInvalidInputAndShortWindowHaveDistinctResults() throws {
        XCTAssertThrowsError(try LocalTime(hour: 24, minute: 0))
        XCTAssertThrowsError(try LocalTime(hour: 0, minute: -1))
        XCTAssertThrowsError(try JSONDecoder().decode(LocalTime.self, from: Data(#"{"hour":23,"minute":60}"#.utf8)))
        let same = try schedule(7, 0, 7, 0)
        XCTAssertEqual(SleepScheduleLogic.inputIssue(for: same), .identicalTimes)
        XCTAssertThrowsError(try SleepScheduleLogic.evaluate(same, in: context(Date())))
        let short = try schedule(23, 58, 0, 5)
        XCTAssertEqual(SleepScheduleLogic.inputIssue(for: short), .shortWindowNeedsDecision(nominalMinutes: 7))
        XCTAssertNotNil(try SleepScheduleLogic.evaluate(short, in: context(instant("2026-12-06T00:00:00+08:00"))).activeWindow)
    }
}
