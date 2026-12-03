import Foundation

public enum AuthorizationStatus: Equatable { case notDetermined, authorized, denied, revoked }
public enum ScreenTimeMode: Equatable { case mock, system }

public struct SchedulePlan: Codable, Equatable {
    public let version: UInt64
    public let schedule: SleepSchedule

    public init(version: UInt64, schedule: SleepSchedule) {
        self.version = version
        self.schedule = schedule
    }
}

public enum UnlockScope: Codable, Equatable {
    case triggeringApp(reference: String)
    case allRestrictedApps
}

public enum UnlockRepeatRule: Equatable { case oncePerWindow, afterExpiry, renew }
public enum ActiveUnlockOnScheduleChange: Equatable { case end, keepUntilDeadline }
public enum ClockChangeResolution: Equatable { case endUnlock, keepAbsoluteDeadline }

public struct TemporaryUnlock: Codable, Equatable {
    public let requestID: UUID
    public let scope: UnlockScope
    public let grantedAt: Date
    public let deadline: Date

    init(requestID: UUID, scope: UnlockScope, grantedAt: Date, deadline: Date) {
        self.requestID = requestID
        self.scope = scope
        self.grantedAt = grantedAt
        self.deadline = deadline
    }
}

public enum RestrictionState: Equatable {
    case unrestricted
    case restricted
    case temporarilyUnlocked(TemporaryUnlock)
    case unavailable
}

public enum ScreenTimeFailure: Error, Equatable {
    case unauthorized, registrationFailed, reconciliationFailed, authorizationFailed
    case noActiveWindow, duplicateRequest, repeatNotAllowed, unlockAlreadyActive
    case repeatRuleRequired, activeUnlockChangeRequired, clockChangeNeedsDecision, invalidUnlockScope
}

@MainActor
public protocol ScreenTimeService: AnyObject {
    var mode: ScreenTimeMode { get }
    var authorization: AuthorizationStatus { get }
    var registeredPlan: SchedulePlan? { get }
    func requestIndividualAuthorization() async throws -> AuthorizationStatus
    func revokeAuthorization() throws
    /// A failed replacement leaves the previously registered plan intact.
    func replaceSchedule(_ plan: SchedulePlan?) throws
    func reconcile(to desired: RestrictionState) throws -> RestrictionState
    /// A failed unlock keeps the existing restriction state.
    func requestTemporaryUnlock(_ unlock: TemporaryUnlock) throws -> RestrictionState
}

@MainActor
public final class MockScreenTimeService: ScreenTimeService {
    public let mode: ScreenTimeMode = .mock
    public private(set) var authorization: AuthorizationStatus = .notDetermined
    public private(set) var registeredPlan: SchedulePlan?
    public var authorizationResponse: Result<AuthorizationStatus, ScreenTimeFailure> = .success(.authorized)
    public var failNextRegistration = false
    public var failNextReconciliation = false

    private let context: @MainActor () -> ScheduleContext
    private var applied: RestrictionState = .unrestricted

    public init(authorization: AuthorizationStatus = .notDetermined,
                context: @escaping @MainActor () -> ScheduleContext) {
        self.authorization = authorization
        self.context = context
    }

    public var restriction: RestrictionState {
        guard authorization == .authorized, let registeredPlan else { return .unrestricted }
        let instant = context()
        do {
            guard try SleepScheduleLogic.evaluate(registeredPlan.schedule, in: instant).activeWindow != nil else {
                return .unrestricted
            }
            if case .temporarilyUnlocked(let grant) = applied, instant.now < grant.deadline {
                return .temporarilyUnlocked(grant)
            }
            return .restricted
        } catch {
            return .unavailable
        }
    }

    public func requestIndividualAuthorization() async throws -> AuthorizationStatus {
        let status = try authorizationResponse.get()
        authorization = status
        if status != .authorized { clearRestrictions() }
        return authorization
    }

    public func revokeAuthorization() throws {
        authorization = .revoked
        clearRestrictions()
    }

    public func replaceSchedule(_ plan: SchedulePlan?) throws {
        if failNextRegistration {
            failNextRegistration = false
            throw ScreenTimeFailure.registrationFailed
        }
        guard plan == nil || authorization == .authorized else { throw ScreenTimeFailure.unauthorized }
        registeredPlan = plan
    }

    public func reconcile(to desired: RestrictionState) throws -> RestrictionState {
        if failNextReconciliation {
            failNextReconciliation = false
            throw ScreenTimeFailure.reconciliationFailed
        }
        guard desired == .unrestricted || authorization == .authorized else {
            throw ScreenTimeFailure.unauthorized
        }
        applied = desired
        return restriction
    }

    public func requestTemporaryUnlock(_ unlock: TemporaryUnlock) throws -> RestrictionState {
        guard authorization == .authorized else { throw ScreenTimeFailure.unauthorized }
        guard registeredPlan != nil, context().now < unlock.deadline else { throw ScreenTimeFailure.noActiveWindow }
        return try reconcile(to: .temporarilyUnlocked(unlock))
    }

    private func clearRestrictions() {
        registeredPlan = nil
        applied = .unrestricted
    }
}
