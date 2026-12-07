import Foundation
import XCTest
@testable import KunkunCore

final class RecoveryTimingTests: XCTestCase {
    func testCandidatesHaveLegalIntervalsAndDistinctCallbackMechanisms() {
        let deadline = instant("2026-12-06T00:01:02+08:00").addingTimeInterval(0.25)
        let start = RecoveryCandidate.intervalStart.timing(for: deadline)
        let warning = RecoveryCandidate.endWarning.timing(for: deadline)
        XCTAssertEqual(start.callback, deadline.addingTimeInterval(0.75))
        XCTAssertEqual(start.start, start.callback)
        XCTAssertEqual(start.end.timeIntervalSince(start.start), 900)
        XCTAssertEqual(start.warningLead, 0)
        XCTAssertEqual(warning.end.timeIntervalSince(warning.start), 1200)
        XCTAssertEqual(warning.end.addingTimeInterval(-warning.warningLead), start.callback)
        XCTAssertTrue(start.matches(DateInterval(start: start.start, end: start.end)))
        XCTAssertFalse(start.matches(DateInterval(start: start.start.addingTimeInterval(-1), end: start.end)))
    }

    func testLeaseRejectsOldPlanWakeAndUptimeRollback() throws {
        let now = instant("2026-12-06T06:58:11+08:00")
        let window = try XCTUnwrap(SleepScheduleLogic.evaluate(try schedule(), in: context(now)).activeWindow)
        let lease = try XCTUnwrap(RecoveryLease(id: UUID(), planVersion: 4, window: window, issued: now, uptime: 1000))
        XCTAssertEqual(lease.deadline, window.end)
        XCTAssertTrue(lease.isCurrent(planVersion: 4, window: window, now: now, uptime: 1000))
        XCTAssertFalse(lease.isCurrent(planVersion: 5, window: window, now: now, uptime: 1000))
        XCTAssertFalse(lease.isCurrent(planVersion: 4, window: window, now: window.end, uptime: 1109))
        XCTAssertFalse(lease.isCurrent(planVersion: 4, window: window, now: now, uptime: 1109))
        XCTAssertFalse(lease.isCurrent(planVersion: 4, window: window, now: now, uptime: 50))
    }

    func testInterruptedAndMissingRecoveryNeverLeaveAnEffectiveGrant() throws {
        let now = instant("2026-12-06T00:00:00+08:00")
        let window = try XCTUnwrap(SleepScheduleLogic.evaluate(try schedule(), in: context(now)).activeWindow)
        let lease = try XCTUnwrap(RecoveryLease(id: UUID(), planVersion: 1, window: window, issued: now, uptime: 100))
        func check(_ committed: Bool, _ registered: Bool) -> RecoveryLease.Disposition {
            lease.disposition(planVersion: 1, window: window, now: now, uptime: 100,
                              committed: committed, recoveryRegistered: registered)
        }
        XCTAssertEqual(check(false, false), .preparing)
        XCTAssertEqual(check(false, true), .preparing)
        XCTAssertEqual(check(true, false), .discard)
        XCTAssertEqual(check(true, true), .usable)
    }
}
