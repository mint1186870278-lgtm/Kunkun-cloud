import FamilyControls
import KunkunCore

/// Host-side authorization is asynchronous. Extensions read the armed plan, not a
/// cached claim of authorization. iOS remains the authority on entitlement and access.
@MainActor
struct SystemScreenTimeService {
    let engine = NativeScreenTime()
    private let center = AuthorizationCenter.shared

    var authorization: FamilyControls.AuthorizationStatus { center.authorizationStatus }

    func requestAuthorization() async throws {
        try await center.requestAuthorization(for: .individual)
        guard authorization == .approved else { throw NativeControlError.authorizationRequired }
        try engine.recover(repairMissingNight: true)
    }

    func install(_ schedule: SleepSchedule, experiment: UnlockExperiment?) throws {
        guard authorization == .approved else { throw NativeControlError.authorizationRequired }
        try engine.recover(repairMissingNight: false)
        try engine.install(schedule, experiment: experiment)
    }

    func requestUnlock() throws {
        guard authorization == .approved else { throw NativeControlError.authorizationRequired }
        try engine.requestUnlock(triggeringApp: nil)
    }

    func refresh(clockChanged: Bool = false) throws {
        if authorization == .denied {
            try engine.safeStop()
        } else {
            try engine.recover(repairMissingNight: authorization == .approved, clockChanged: clockChanged)
        }
    }

    func revoke() async throws {
        let cleanup = Result { try engine.safeStop() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            center.revokeAuthorization { result in continuation.resume(with: result) }
        }
        guard authorization != .approved else { throw NativeControlError.staleOperation }
        try cleanup.get()
    }
}
