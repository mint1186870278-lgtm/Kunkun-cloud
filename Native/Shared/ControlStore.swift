import Darwin
import Foundation
import KunkunCore
import ManagedSettings
import OSLog

struct UnlockExperiment: Codable, Equatable {
    enum Scope: String, CaseIterable, Codable { case tappedApp, allApps }
    let candidate: RecoveryCandidate
    let scope: Scope
    let allowRepeat: Bool
}

struct RegisteredNight: Codable, Equatable {
    let version: UInt64
    let name: String
    let schedule: SleepSchedule
}

struct NativeGrant: Codable {
    let name: String
    let lease: RecoveryLease
    let candidate: RecoveryCandidate
    let target: ApplicationToken?
    var committed = false
}

struct ControlEvent: Codable, Identifiable {
    let id: UUID
    let date: Date
    let message: String

    init(date: Date, message: String) {
        id = UUID()
        self.date = date
        self.message = message
    }
}

struct NativeControlState: Codable {
    var schema = 1
    var version: UInt64 = 0
    var savedSchedule: SleepSchedule?
    var night: RegisteredNight?
    var pendingNight: RegisteredNight?
    var grant: NativeGrant?
    var lastGrantWindow: SleepWindow?
    var experiment: UnlockExperiment?
    var events: [ControlEvent] = []

    mutating func record(_ message: String) {
        events.append(ControlEvent(date: Date(), message: message))
        if events.count > 60 { events.removeFirst(events.count - 60) }
    }
}

enum NativeControlError: LocalizedError {
    case unavailableGroup, unavailableLock, invalidState
    case authorizationRequired, invalidInterval, noNight, staleOperation
    case experimentRequired, incompatibleScope, grantAlreadyUsed, grantInProgress, missingMonitor

    var errorDescription: String? {
        switch self {
        case .unavailableGroup: "App Group 容器不可用"
        case .unavailableLock: "共享控制状态无法加锁"
        case .invalidState: "共享控制状态不可读或版本不支持"
        case .authorizationRequired: "需要系统个人授权"
        case .invalidInterval: "系统解析的监控区间与预期不符"
        case .noNight: "当前不在已启用的限制窗口"
        case .staleOperation: "操作期间作息、授权或窗口已变化"
        case .experimentRequired: "请先在测试入口明确启用一组放行参数"
        case .incompatibleScope: "当前操作无法取得所需的 App token"
        case .grantAlreadyUsed: "本次实验未启用重复放行"
        case .grantInProgress: "放行已生效或正在建立，不执行续期"
        case .missingMonitor: "系统未返回所需的监控活动"
        }
    }
}

struct NativeControlStore {
    let log = Logger(subsystem: "KunkunCloud", category: "ScreenTime")

    // The lock file is stable. Atomic replacement applies only to the separate JSON file.
    // No startMonitoring or stopMonitoring calls are made while holding this lock.
    func access<T>(_ body: (inout NativeControlState, (NativeControlState) throws -> Void) throws -> T) throws -> T {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "KunkunAppGroup") as? String,
              let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            throw NativeControlError.unavailableGroup
        }
        let lock = root.appendingPathComponent("screentime.lock")
        let snapshot = root.appendingPathComponent("screentime.json")
        let descriptor = Darwin.open(lock.path, O_CREAT | O_RDWR, mode_t(S_IRUSR | S_IWUSR))
        guard descriptor >= 0 else { throw NativeControlError.unavailableLock }
        defer { Darwin.close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            if errno != EINTR { throw NativeControlError.unavailableLock }
        }
        defer { flock(descriptor, LOCK_UN) }
        var state: NativeControlState
        do {
            let data = try Data(contentsOf: snapshot)
            state = try JSONDecoder().decode(NativeControlState.self, from: data)
            guard state.schema == 1 else { throw NativeControlError.invalidState }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            state = NativeControlState()
        } catch {
            throw NativeControlError.invalidState
        }
        return try body(&state) { next in
            let encoded = try JSONEncoder().encode(next)
            try encoded.write(to: snapshot, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }
}
