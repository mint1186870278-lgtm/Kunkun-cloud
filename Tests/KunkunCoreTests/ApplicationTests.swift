import Foundation
import XCTest
@testable import KunkunCore

@MainActor
final class MemoryPersistence: LocalPersistence {
    var snapshot: ControlSnapshot?
    var reports: [ReportSource: SleepReport] = [:]
    var failControlWrite = false
    var corruptReport = false
    var controlWrites = 0
    var reportWrites = 0

    func loadControl() throws -> ControlSnapshot? { snapshot }
    func saveControl(_ snapshot: ControlSnapshot) throws {
        if failControlWrite { throw StorageError.writeFailed }
        self.snapshot = snapshot
        controlWrites += 1
    }
    func loadLatestReport(source: ReportSource) throws -> SleepReport? {
        if corruptReport { throw StorageError.corruptData }
        return reports[source]
    }
    func saveLatestReport(_ report: SleepReport) throws {
        reports[report.source] = report
        corruptReport = false
        reportWrites += 1
    }
}

@MainActor
private final class Scenario {
    var now = instant("2026-12-05T22:59:00+08:00")
    let disk = MemoryPersistence()
    let device = MockDeviceService()
    lazy var screen = MockScreenTimeService(context: { [unowned self] in context(now) })
    lazy var app = makeApp()

    func makeApp() -> ApplicationCoordinator {
        ApplicationCoordinator(screen: screen, device: device, storage: disk,
                               context: { [unowned self] in context(now) })
    }

    func start() async throws {
        app.restore()
        await app.requestAuthorization()
        app.saveSchedule(try schedule())
    }

    func connect() async {
        app.connect()
        device.finishConnection(generation: device.connection.generation)
        await app.handleDeviceEvent(.connectionChanged(device.connection))
    }
}

final class ApplicationTests: XCTestCase {
    @MainActor
    func testFirstUseThroughNightUnlockRelockAndWakeWithoutHardware() async throws {
        let flow = Scenario()
        let app = flow.app
        let screen = flow.screen
        app.restore()
        XCTAssertEqual(app.state.setup, .needsAuthorization)
        screen.authorizationResponse = .success(.denied)
        await app.requestAuthorization()
        XCTAssertEqual(app.state.authorization, .denied)
        XCTAssertEqual(app.state.restriction, .unrestricted)
        screen.authorizationResponse = .success(.authorized)
        await app.requestAuthorization()
        XCTAssertEqual(app.state.setup, .needsSchedule)
        app.saveSchedule(try schedule())
        XCTAssertEqual(app.state.setup, .ready)
        XCTAssertEqual(app.state.restriction, .unrestricted)
        XCTAssertEqual(app.state.screenTimeMode, .mock)
        XCTAssertEqual(app.state.device.connection, .notConnected)

        flow.now = instant("2026-12-05T23:00:00+08:00")
        XCTAssertEqual(screen.restriction, .restricted)
        app.reconcile()
        XCTAssertTrue(app.state.isBedtimeWindow)
        XCTAssertEqual(app.state.restriction, .restricted)
        let request = UUID()
        app.requestTemporaryUnlock(id: request, scope: .triggeringApp(reference: "fake-target"))
        guard case .temporarilyUnlocked(let grant) = app.state.restriction else {
            return XCTFail("Expected active temporary unlock")
        }
        XCTAssertEqual(grant.deadline, flow.now.addingTimeInterval(300))
        let writes = flow.disk.controlWrites
        app.requestTemporaryUnlock(id: request, scope: grant.scope)
        XCTAssertEqual(flow.disk.controlWrites, writes)
        flow.now = grant.deadline.addingTimeInterval(-1)
        app.reconcile()
        XCTAssertEqual(app.state.restriction, .temporarilyUnlocked(grant))
        flow.now = grant.deadline
        XCTAssertEqual(screen.restriction, .restricted)
        app.reconcile()
        XCTAssertEqual(app.state.restriction, .restricted)
        XCTAssertNil(flow.disk.snapshot?.unlock)
        flow.now = instant("2026-12-06T07:00:00+08:00")
        XCTAssertEqual(screen.restriction, .unrestricted)
        app.reconcile()
        XCTAssertFalse(app.state.isBedtimeWindow)
        XCTAssertEqual(app.state.restriction, .unrestricted)
    }

    @MainActor
    func testPlanReplacementAndRegistrationFailureKeepCommittedVersion() async throws {
        let flow = Scenario()
        try await flow.start()
        let original = flow.app.state.plan
        let edited = try schedule(22, 0, 6, 30)
        flow.screen.failNextRegistration = true
        flow.app.saveSchedule(edited)
        XCTAssertEqual(flow.app.state.controlFailure, .screenTime(.registrationFailed))
        XCTAssertEqual(flow.app.state.plan, original)
        XCTAssertEqual(flow.disk.snapshot?.plan, original)
        flow.disk.failControlWrite = true
        flow.app.saveSchedule(edited)
        XCTAssertEqual(flow.app.state.controlFailure, .storage(.writeFailed))
        XCTAssertEqual(flow.screen.registeredPlan, original)
        XCTAssertEqual(flow.disk.snapshot?.plan, original)
        flow.disk.failControlWrite = false
        flow.app.saveSchedule(edited)
        XCTAssertEqual(flow.app.state.plan?.version, 2)
        XCTAssertEqual(flow.app.state.restriction, .restricted)
        let writes = flow.disk.controlWrites
        flow.app.reconcile(.planEvent(version: 1))
        flow.app.reconcile(.planEvent(version: 2))
        flow.app.reconcile(.planEvent(version: 2))
        XCTAssertEqual(flow.disk.controlWrites, writes)
        XCTAssertEqual(flow.app.state.plan?.schedule, edited)
    }

    @MainActor
    func testReopenRestoresGrantThenExpiresItEvenIfCleanupCannotWrite() async throws {
        let flow = Scenario()
        try await flow.start()
        flow.now = instant("2026-12-05T23:00:00+08:00")
        flow.app.requestTemporaryUnlock(id: UUID(), scope: .allRestrictedApps)
        let grant = try XCTUnwrap(flow.disk.snapshot?.unlock)
        let replacementScreen = MockScreenTimeService(authorization: .authorized, context: { context(flow.now) })
        let reopened = ApplicationCoordinator(screen: replacementScreen, device: flow.device, storage: flow.disk,
                                              context: { context(flow.now) })
        reopened.restore()
        XCTAssertEqual(reopened.state.restriction, .temporarilyUnlocked(grant))
        XCTAssertEqual(replacementScreen.registeredPlan, reopened.state.plan)
        flow.now = grant.deadline
        flow.disk.failControlWrite = true
        reopened.reconcile()
        XCTAssertEqual(reopened.state.controlFailure, .storage(.writeFailed))
        XCTAssertEqual(reopened.state.restriction, .restricted)
        XCTAssertEqual(flow.disk.snapshot?.unlock, grant)
        flow.now = grant.deadline.addingTimeInterval(-2)
        reopened.reconcile(.clockChanged)
        XCTAssertEqual(reopened.state.restriction, .restricted)
        flow.disk.failControlWrite = false
        reopened.reconcile()
        XCTAssertNil(flow.disk.snapshot?.unlock)
        XCTAssertNil(reopened.state.controlFailure)
        reopened.revokeAuthorization()
        XCTAssertEqual(reopened.state.authorization, .revoked)
        XCTAssertEqual(reopened.state.restriction, .unrestricted)
        XCTAssertNil(replacementScreen.registeredPlan)
        XCTAssertEqual(reopened.state.plan?.version, 1)
    }

    @MainActor
    func testUnlockWriteFailureRollsBackAndReconciliationCanRetry() async throws {
        let flow = Scenario()
        try await flow.start()
        flow.now = instant("2026-12-05T23:00:00+08:00")
        flow.app.reconcile()
        flow.disk.failControlWrite = true
        flow.app.requestTemporaryUnlock(id: UUID(), scope: .allRestrictedApps)
        XCTAssertEqual(flow.app.state.controlFailure, .storage(.writeFailed))
        XCTAssertEqual(flow.screen.restriction, .restricted)
        XCTAssertNil(flow.disk.snapshot?.unlock)
        flow.disk.failControlWrite = false
        flow.screen.failNextReconciliation = true
        flow.app.reconcile()
        XCTAssertEqual(flow.app.state.restriction, .unavailable)
        XCTAssertEqual(flow.app.state.controlFailure, .screenTime(.reconciliationFailed))
        flow.app.reconcile()
        XCTAssertEqual(flow.app.state.restriction, .restricted)
        XCTAssertNil(flow.app.state.controlFailure)
    }

    @MainActor
    func testNoDefaultRepeatClockChangeOrEditingPolicy() async throws {
        let flow = Scenario()
        try await flow.start()
        flow.now = instant("2026-12-06T06:57:00+08:00")
        flow.app.requestTemporaryUnlock(id: UUID(), scope: .allRestrictedApps)
        let grant = try XCTUnwrap(flow.disk.snapshot?.unlock)
        XCTAssertEqual(grant.deadline, instant("2026-12-06T07:00:00+08:00"))
        flow.app.requestTemporaryUnlock(id: UUID(), scope: .allRestrictedApps)
        XCTAssertEqual(flow.app.state.controlFailure, .screenTime(.repeatRuleRequired))
        let edited = try schedule(23, 0, 6, 59)
        flow.app.saveSchedule(edited)
        XCTAssertEqual(flow.app.state.controlFailure, .screenTime(.activeUnlockChangeRequired))
        XCTAssertEqual(flow.app.state.plan?.version, 1)
        flow.app.reconcile(.clockChanged)
        XCTAssertEqual(flow.app.state.controlFailure, .screenTime(.clockChangeNeedsDecision))
        XCTAssertEqual(flow.app.state.restriction, .unavailable)
        flow.app.reconcile(.resolveClockChange(.keepAbsoluteDeadline))
        XCTAssertEqual(flow.app.state.restriction, .temporarilyUnlocked(grant))
        flow.app.saveSchedule(edited, activeUnlock: .keepUntilDeadline)
        XCTAssertEqual(flow.app.state.plan?.version, 2)
        XCTAssertEqual(flow.disk.snapshot?.unlock?.deadline, instant("2026-12-06T06:59:00+08:00"))
    }

    @MainActor
    func testExplicitDemoRepeatOptionsControlRenewal() async throws {
        let flow = Scenario()
        try await flow.start()
        flow.now = instant("2026-12-05T23:00:00+08:00")
        flow.app.requestTemporaryUnlock(id: UUID(), scope: .allRestrictedApps)
        let first = try XCTUnwrap(flow.disk.snapshot?.unlock)
        flow.now = flow.now.addingTimeInterval(60)
        flow.app.requestTemporaryUnlock(id: UUID(), scope: first.scope, repeatRule: .afterExpiry)
        XCTAssertEqual(flow.app.state.controlFailure, .screenTime(.unlockAlreadyActive))
        flow.app.requestTemporaryUnlock(id: UUID(), scope: first.scope, repeatRule: .renew)
        let renewed = try XCTUnwrap(flow.disk.snapshot?.unlock)
        XCTAssertEqual(renewed.deadline, first.deadline.addingTimeInterval(60))
        flow.now = renewed.deadline
        flow.app.requestTemporaryUnlock(id: UUID(), scope: first.scope, repeatRule: .oncePerWindow)
        XCTAssertEqual(flow.app.state.controlFailure, .screenTime(.repeatNotAllowed))
        flow.app.requestTemporaryUnlock(id: UUID(), scope: first.scope, repeatRule: .afterExpiry)
        XCTAssertEqual(flow.disk.snapshot?.unlock?.deadline, flow.now.addingTimeInterval(300))
    }

    @MainActor
    func testDeviceRecoveryAndReportUpdatesDoNotChangeTheNightSchedule() async throws {
        let flow = Scenario()
        try await flow.start()
        flow.now = instant("2026-12-05T23:30:00+08:00")
        flow.app.reconcile()
        await flow.connect()
        let old = flow.device.connection
        flow.device.simulateLinkLoss(generation: old.generation)
        await flow.app.handleDeviceEvent(.connectionChanged(flow.device.connection))
        XCTAssertEqual(flow.app.state.device.connection, .disconnected(.linkLost))
        XCTAssertEqual(flow.app.state.restriction, .restricted)
        flow.app.reconnect()
        flow.device.finishConnection(generation: flow.device.connection.generation)
        await flow.app.handleDeviceEvent(.connectionChanged(flow.device.connection))
        await flow.app.handleDeviceEvent(.connectionChanged(old))
        XCTAssertEqual(flow.app.state.device.connection, .connected(DeviceReference("mock-device")))
        XCTAssertEqual(flow.app.state.plan?.version, 1)

        await flow.app.refreshLatestReport()
        XCTAssertEqual(flow.app.state.report, .noData(.mock))
        let report = try MockDeviceService.phaseZeroReport()
        flow.device.setReport(.success(.available(report)))
        await flow.app.handleDeviceEvent(.reportReady(generation: old.generation))
        XCTAssertEqual(flow.app.state.report, .noData(.mock))
        let event = DeviceEvent.reportReady(generation: flow.device.connection.generation)
        await flow.app.handleDeviceEvent(event)
        await flow.app.handleDeviceEvent(event)
        XCTAssertEqual(flow.app.state.report, .available(report))
        XCTAssertEqual(flow.disk.reportWrites, 1)
        let conflict = SleepReport(reportId: report.reportId, source: .mock, reportTimeZone: "UTC", totalSleepSeconds: 2)
        flow.device.setReport(.success(.available(conflict)))
        await flow.app.refreshLatestReport()
        XCTAssertEqual(flow.app.state.report, .failed(.mock, .validation(.conflictingReportID(report.reportId))))
        let invalid = SleepReport(reportId: "invalid", source: .mock, reportTimeZone: "UTC",
                                  heartRate: SleepMetric(unit: "wrong", average: 62))
        flow.device.setReport(.success(.available(invalid)))
        await flow.app.refreshLatestReport()
        XCTAssertEqual(flow.app.state.report, .failed(.mock, .validation(.invalidUnit(expected: "bpm"))))
        flow.device.setReport(.success(.noData))
        await flow.app.refreshLatestReport()
        XCTAssertEqual(flow.app.state.report, .noData(.mock))
        XCTAssertEqual(flow.disk.reports[.mock], report)
        XCTAssertNil(flow.disk.reports[.device])
        XCTAssertEqual(flow.app.state.restriction, .restricted)
    }

    @MainActor
    func testCorruptReportIsAnErrorAndFreshValidDataCanReplaceIt() async throws {
        let flow = Scenario()
        await flow.connect()
        flow.disk.corruptReport = true
        flow.app.loadCachedReport()
        XCTAssertEqual(flow.app.state.report, .failed(.mock, .storage(.corruptData)))
        let fixture = try MockDeviceService.phaseZeroReport()
        flow.device.setReport(.success(.available(fixture)))
        await flow.app.refreshLatestReport()
        XCTAssertFalse(flow.disk.corruptReport)
        XCTAssertEqual(flow.app.state.report, .available(fixture))
    }
}
