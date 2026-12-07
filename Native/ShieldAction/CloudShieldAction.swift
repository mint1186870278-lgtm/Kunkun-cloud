import ManagedSettings

final class CloudShieldAction: ShieldActionDelegate {
    override func handle(action: ShieldAction, for application: ApplicationToken,
                         completionHandler: @escaping (ShieldActionResponse) -> Void) {
        completionHandler(respond(action, target: application))
    }

    override func handle(action: ShieldAction, for category: ActivityCategoryToken,
                         completionHandler: @escaping (ShieldActionResponse) -> Void) {
        completionHandler(respond(action, target: nil))
    }

    private func respond(_ action: ShieldAction, target: ApplicationToken?) -> ShieldActionResponse {
        guard action == .primaryButtonPressed else { return .close }
        let service = NativeScreenTime()
        do {
            try service.requestUnlock(triggeringApp: target)
            return .none
        } catch {
            service.reportFailure(error, operation: "Shield 放行")
            return .defer
        }
    }
}
