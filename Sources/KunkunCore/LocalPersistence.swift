import Foundation

public enum StorageError: Error, Equatable {
    case readFailed, corruptData, unsupportedVersion(Int), writeFailed
}

enum UnlockClockStatus: String, Codable { case unchanged, needsDecision, keepAbsoluteDeadline }

public struct ControlSnapshot: Codable, Equatable {
    public static let currentSchemaVersion = 1
    public internal(set) var schemaVersion: Int
    public internal(set) var plan: SchedulePlan?
    public internal(set) var activeWindow: SleepWindow?
    public internal(set) var unlock: TemporaryUnlock?
    var acceptedUnlockIDs: Set<UUID>
    var unlockClockStatus: UnlockClockStatus

    public init(plan: SchedulePlan? = nil) {
        schemaVersion = Self.currentSchemaVersion
        self.plan = plan
        activeWindow = nil
        unlock = nil
        acceptedUnlockIDs = []
        unlockClockStatus = .unchanged
    }

    mutating func clearUnlock() {
        unlock = nil
        unlockClockStatus = .unchanged
    }

    mutating func moveToWindow(_ window: SleepWindow?) {
        if window != activeWindow {
            clearUnlock()
            acceptedUnlockIDs = []
            activeWindow = window
        }
    }

    func validate() throws {
        guard schemaVersion == Self.currentSchemaVersion else { throw StorageError.unsupportedVersion(schemaVersion) }
        if let plan, plan.version == 0 || plan.schedule.nominalMinutes == 0 { throw StorageError.corruptData }
        if let window = activeWindow {
            guard plan != nil, window.start < window.end, TimeZone(identifier: window.timeZoneIdentifier) != nil else {
                throw StorageError.corruptData
            }
        } else if unlock != nil || !acceptedUnlockIDs.isEmpty {
            throw StorageError.corruptData
        }
        if let unlock {
            let length = unlock.deadline.timeIntervalSince(unlock.grantedAt)
            guard let window = activeWindow, length > 0, length <= 5 * 60,
                  unlock.deadline > window.start, unlock.deadline <= window.end,
                  acceptedUnlockIDs.contains(unlock.requestID) else { throw StorageError.corruptData }
        } else if unlockClockStatus != .unchanged {
            throw StorageError.corruptData
        }
    }
}

@MainActor
public protocol LocalPersistence: AnyObject {
    func loadControl() throws -> ControlSnapshot?
    func saveControl(_ snapshot: ControlSnapshot) throws
    func loadLatestReport(source: ReportSource) throws -> SleepReport?
    func saveLatestReport(_ report: SleepReport) throws
}

@MainActor
public final class FileLocalPersistence: LocalPersistence {
    private let directory: URL

    public init(directory: URL) { self.directory = directory }

    public func loadControl() throws -> ControlSnapshot? {
        guard let snapshot = try read(ControlSnapshot.self, name: "control.json") else { return nil }
        try snapshot.validate()
        return snapshot
    }

    public func saveControl(_ snapshot: ControlSnapshot) throws {
        try snapshot.validate()
        try write(snapshot, name: "control.json")
    }

    public func loadLatestReport(source: ReportSource) throws -> SleepReport? {
        guard let report = try read(SleepReport.self, name: reportName(source)) else { return nil }
        do { try report.validate(expectedSource: source) }
        catch { throw StorageError.corruptData }
        return report
    }

    public func saveLatestReport(_ report: SleepReport) throws {
        do { try report.validate(expectedSource: report.source) }
        catch { throw StorageError.corruptData }
        try write(report, name: reportName(report.source))
    }

    private func reportName(_ source: ReportSource) -> String { "latest-\(source.rawValue).json" }

    private func read<T: Decodable>(_ type: T.Type, name: String) throws -> T? {
        let data: Data
        do {
            data = try Data(contentsOf: directory.appendingPathComponent(name))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        } catch {
            throw StorageError.readFailed
        }
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw StorageError.corruptData }
    }

    private func write<T: Encodable>(_ value: T, name: String) throws {
        do {
            let data = try JSONEncoder().encode(value)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent(name), options: .atomic)
        } catch {
            throw StorageError.writeFailed
        }
    }
}
