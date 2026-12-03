import Foundation
import XCTest
@testable import KunkunCore

final class PersistenceAndDeviceTests: XCTestCase {
    @MainActor
    func testFileStoreMissingRoundTripAndCorruption() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileLocalPersistence(directory: directory)
        XCTAssertNil(try store.loadControl())
        XCTAssertNil(try store.loadLatestReport(source: .mock))
        let plan = SchedulePlan(version: 3, schedule: try schedule())
        let now = instant("2026-12-05T23:00:00+08:00")
        let window = try XCTUnwrap(SleepScheduleLogic.evaluate(plan.schedule, in: context(now)).activeWindow)
        var snapshot = ControlSnapshot(plan: plan)
        snapshot.activeWindow = window
        let id = UUID()
        snapshot.acceptedUnlockIDs = [id]
        snapshot.unlock = TemporaryUnlock(requestID: id, scope: .allRestrictedApps, grantedAt: now,
                                          deadline: now.addingTimeInterval(300))
        try store.saveControl(snapshot)
        XCTAssertEqual(try store.loadControl(), snapshot)

        let path = directory.appendingPathComponent("control.json")
        var future = snapshot
        future.schemaVersion = 99
        try JSONEncoder().encode(future).write(to: path)
        XCTAssertThrowsError(try store.loadControl()) { XCTAssertEqual($0 as? StorageError, .unsupportedVersion(99)) }
        try Data("broken".utf8).write(to: path)
        XCTAssertThrowsError(try store.loadControl()) { XCTAssertEqual($0 as? StorageError, .corruptData) }
    }

    @MainActor
    func testFileStoreKeepsReportSourcesSeparateAndSurfacesWriteFailure() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileLocalPersistence(directory: directory)
        let mock = try MockDeviceService.phaseZeroReport()
        try store.saveLatestReport(mock)
        XCTAssertNil(try store.loadLatestReport(source: .device))
        let device = SleepReport(reportId: mock.reportId, source: .device, reportTimeZone: "UTC", totalSleepSeconds: 100)
        try store.saveLatestReport(device)
        XCTAssertEqual(try store.loadLatestReport(source: .mock), mock)
        XCTAssertEqual(try store.loadLatestReport(source: .device), device)
        let blocked = FileLocalPersistence(directory: directory.appendingPathComponent("latest-device.json"))
        XCTAssertThrowsError(try blocked.saveControl(ControlSnapshot())) {
            XCTAssertEqual($0 as? StorageError, .writeFailed)
        }
        try JSONEncoder().encode(mock).write(to: directory.appendingPathComponent("latest-device.json"))
        XCTAssertThrowsError(try store.loadLatestReport(source: .device)) {
            XCTAssertEqual($0 as? StorageError, .corruptData)
        }
    }

    @MainActor
    func testDeviceAttemptDeduplicationDisconnectTimeoutAndLateEvents() async throws {
        let mock = MockDeviceService()
        XCTAssertEqual(mock.connection.connection, .notConnected)
        let target = DeviceReference("demo")
        mock.connect(to: target)
        let first = mock.connection
        XCTAssertEqual(first.connection, .connecting)
        mock.connect(to: DeviceReference("ignored"))
        XCTAssertEqual(mock.connection, first)
        mock.disconnect()
        mock.finishConnection(generation: first.generation)
        XCTAssertEqual(mock.connection.connection, .disconnected(nil))
        mock.reconnect()
        let second = mock.connection.generation
        mock.finishConnection(generation: second, failure: .timeout)
        XCTAssertEqual(mock.connection.connection, .failed(.timeout))
        mock.reconnect()
        let third = mock.connection.generation
        mock.finishConnection(generation: second, failure: .connectionFailed)
        XCTAssertEqual(mock.connection.connection, .connecting)
        mock.finishConnection(generation: third)
        XCTAssertEqual(mock.connection.connection, .connected(target))
        let report = try await mock.readLatestReport()
        XCTAssertEqual(report, .noData)
        mock.simulateLinkLoss(generation: third)
        XCTAssertEqual(mock.connection.connection, .disconnected(.linkLost))
        do {
            _ = try await mock.readLatestReport()
            XCTFail("A disconnected device must not return fresh data")
        } catch {
            XCTAssertEqual(error as? DeviceFailure, .notConnected)
        }
    }

    @MainActor
    func testRestartedDeviceSubscriptionStartsFromCurrentConnection() async {
        let mock = MockDeviceService()
        var first = mock.observeEvents().makeAsyncIterator()
        let initial = await first.next()
        XCTAssertEqual(initial, .connectionChanged(mock.connection))
        mock.connect()
        mock.finishConnection(generation: mock.connection.generation)
        var restarted = mock.observeEvents().makeAsyncIterator()
        let snapshot = await restarted.next()
        XCTAssertEqual(snapshot, .connectionChanged(mock.connection))
        mock.setReport(.success(.noData))
        let report = await restarted.next()
        XCTAssertEqual(report, .reportReady(generation: mock.connection.generation))
    }
}
