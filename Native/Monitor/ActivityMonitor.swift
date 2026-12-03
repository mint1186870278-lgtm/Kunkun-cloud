import DeviceActivity

final class ActivityMonitor: DeviceActivityMonitor {
    override func intervalDidStart(for activity: DeviceActivityName) {
        handle(activity, .start)
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        handle(activity, .end)
    }

    override func intervalWillEndWarning(for activity: DeviceActivityName) {
        handle(activity, .endWarning)
    }

    private func handle(_ activity: DeviceActivityName, _ callback: NativeScreenTime.Callback) {
        let service = NativeScreenTime()
        do { try service.reconcile(activity: activity, callback: callback) }
        catch { service.reportFailure(error, operation: "监控回调") }
    }
}
