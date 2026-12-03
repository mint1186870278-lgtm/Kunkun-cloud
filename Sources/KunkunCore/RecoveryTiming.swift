import Foundation

public enum RecoveryCandidate: String, CaseIterable, Codable {
    case intervalStart, endWarning

    public func timing(for deadline: Date) -> RecoveryTiming {
        // Date components expose whole seconds. Never schedule restoration before the logical deadline.
        let callback = Date(timeIntervalSinceReferenceDate: ceil(deadline.timeIntervalSinceReferenceDate))
        let lead: TimeInterval = self == .endWarning ? 15 * 60 : 0
        let start = self == .endWarning ? callback.addingTimeInterval(-5 * 60) : callback
        return RecoveryTiming(start: start, end: callback.addingTimeInterval(15 * 60),
                              callback: callback, warningLead: lead)
    }
}

public struct RecoveryTiming: Equatable {
    public let start: Date
    public let end: Date
    public let callback: Date
    public let warningLead: TimeInterval

    public func matches(_ interval: DateInterval) -> Bool {
        interval.start == start && interval.end == end && interval.duration >= 15 * 60
    }
}

public struct RecoveryLease: Codable, Equatable {
    public let id: UUID
    public let planVersion: UInt64
    public let window: SleepWindow
    public let issued: Date
    public let deadline: Date
    public let uptimeAtIssue: TimeInterval

    public init?(id: UUID, planVersion: UInt64, window: SleepWindow, issued: Date, uptime: TimeInterval) {
        guard let deadline = window.unlockDeadline(from: issued) else { return nil }
        self.id = id
        self.planVersion = planVersion
        self.window = window
        self.issued = issued
        self.deadline = deadline
        uptimeAtIssue = uptime
    }

    public func isCurrent(planVersion: UInt64, window: SleepWindow, now: Date, uptime: TimeInterval) -> Bool {
        self.planVersion == planVersion && self.window == window &&
        window.contains(now) && issued <= now && now < deadline && deadline <= window.end &&
        uptime >= uptimeAtIssue && uptime - uptimeAtIssue < deadline.timeIntervalSince(issued)
    }

    public enum Disposition: Equatable { case preparing, usable, discard }

    public func disposition(planVersion: UInt64, window: SleepWindow, now: Date, uptime: TimeInterval,
                            committed: Bool, recoveryRegistered: Bool) -> Disposition {
        guard isCurrent(planVersion: planVersion, window: window, now: now, uptime: uptime) else { return .discard }
        if !committed { return .preparing }
        return recoveryRegistered ? .usable : .discard
    }
}
