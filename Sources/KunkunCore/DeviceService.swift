import Foundation

public struct DeviceReference: Equatable {
    public let value: String

    public init(_ value: String) { self.value = value }
}

public enum DeviceFailure: Error, Equatable {
    case timeout, connectionFailed, linkLost, notConnected, invalidData, unavailable, unknown
}

public enum DeviceConnection: Equatable {
    case notConnected
    case connecting
    case connected(DeviceReference)
    case disconnected(DeviceFailure?)
    case failed(DeviceFailure)
}

public struct DeviceSnapshot: Equatable {
    public let generation: UInt64
    public let revision: UInt64
    public let connection: DeviceConnection

    public init(generation: UInt64, revision: UInt64, connection: DeviceConnection) {
        self.generation = generation
        self.revision = revision
        self.connection = connection
    }
}

public enum DeviceEvent: Equatable {
    case connectionChanged(DeviceSnapshot)
    case reportReady(generation: UInt64)
}

public enum DeviceReportResult: Equatable {
    case available(SleepReport)
    case noData
}

@MainActor
public protocol DeviceService: AnyObject {
    var source: ReportSource { get }
    var connection: DeviceSnapshot { get }
    func connect(to device: DeviceReference?)
    func disconnect()
    func reconnect()
    func observeEvents() -> AsyncStream<DeviceEvent>
    func readLatestReport() async throws -> DeviceReportResult
}

@MainActor
public final class MockDeviceService: DeviceService {
    public let source: ReportSource = .mock
    public private(set) var connection = DeviceSnapshot(generation: 0, revision: 0, connection: .notConnected)
    private var preferredDevice: DeviceReference?
    private var continuation: AsyncStream<DeviceEvent>.Continuation?
    private var report: Result<DeviceReportResult, DeviceFailure>

    public init(report: Result<DeviceReportResult, DeviceFailure> = .success(.noData)) {
        self.report = report
    }

    deinit { continuation?.finish() }

    public func connect(to device: DeviceReference? = nil) {
        switch connection.connection {
        case .connecting, .connected: return
        case .notConnected, .disconnected, .failed:
            if let device { preferredDevice = device }
            publish(.connecting, generation: connection.generation + 1)
        }
    }

    public func disconnect() {
        switch connection.connection {
        case .notConnected, .disconnected: return
        case .connecting, .connected, .failed:
            publish(.disconnected(nil), generation: connection.generation + 1)
        }
    }

    public func reconnect() { connect(to: preferredDevice) }

    // The demo or tests complete an attempt explicitly so the connecting state is repeatable.
    public func finishConnection(generation: UInt64, failure: DeviceFailure? = nil) {
        guard generation == connection.generation, connection.connection == .connecting else { return }
        if let failure {
            publish(.failed(failure), generation: generation)
        } else {
            publish(.connected(preferredDevice ?? DeviceReference("mock-device")), generation: generation)
        }
    }

    public func simulateLinkLoss(generation: UInt64) {
        guard generation == connection.generation, case .connected = connection.connection else { return }
        publish(.disconnected(.linkLost), generation: generation + 1)
    }

    // One subscription per coordinator. Restarting it gets the current state immediately.
    public func observeEvents() -> AsyncStream<DeviceEvent> {
        continuation?.finish()
        let pair = AsyncStream<DeviceEvent>.makeStream(bufferingPolicy: .bufferingNewest(16))
        continuation = pair.continuation
        pair.continuation.yield(.connectionChanged(connection))
        return pair.stream
    }

    public func setReport(_ report: Result<DeviceReportResult, DeviceFailure>, notify: Bool = true) {
        self.report = report
        if notify, case .connected = connection.connection {
            continuation?.yield(.reportReady(generation: connection.generation))
        }
    }

    public func readLatestReport() async throws -> DeviceReportResult {
        guard case .connected = connection.connection else { throw DeviceFailure.notConnected }
        return try report.get()
    }

    public static func phaseZeroReport() throws -> SleepReport {
        let json = """
        {
          "source": "mock",
          "reportId": "demo-night-01",
          "reportTimeZone": "Asia/Shanghai",
          "fellAsleepAt": "2026-12-05T23:18:00+08:00",
          "wokeUpAt": "2026-12-06T06:42:00+08:00",
          "totalSleepSeconds": 26640,
          "timeline": [{
            "start": "2026-12-05T23:18:00+08:00",
            "end": "2026-12-06T06:42:00+08:00",
            "state": "asleep"
          }],
          "heartRate": { "unit": "bpm", "average": 62 },
          "respiratoryRate": { "unit": "breaths/min", "average": 15 }
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let report = try decoder.decode(SleepReport.self, from: Data(json.utf8))
        try report.validate(expectedSource: .mock)
        return report
    }

    private func publish(_ state: DeviceConnection, generation: UInt64) {
        connection = DeviceSnapshot(generation: generation, revision: connection.revision + 1, connection: state)
        continuation?.yield(.connectionChanged(connection))
    }
}
