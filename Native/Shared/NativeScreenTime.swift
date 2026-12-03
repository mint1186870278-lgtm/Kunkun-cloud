import DeviceActivity
import Foundation
import KunkunCore
import ManagedSettings

struct NativeScreenTime {
    private static let prefix = "kunkuncloud."
    private let disk = NativeControlStore()
    private let center = DeviceActivityCenter()
    private let settings = ManagedSettingsStore(named: .init("KunkunCloud"))

    var snapshot: NativeControlState { get throws { try disk.access { state, _ in state } } }

    var storedPolicy: String {
        switch settings.shield.applicationCategories {
        case .some(.all(let exceptions)):
            exceptions.isEmpty ? "全部系统可限制 App" : "全部系统可限制 App，含临时放行"
        case nil, .some(.none): "未设置"
        default: "其他策略"
        }
    }

    private var context: ScheduleContext {
        ScheduleContext(now: Date(), calendar: .current, timeZone: .current)
    }

    private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func install(_ schedule: SleepSchedule, experiment: UnlockExperiment?) throws {
        if let issue = SleepScheduleLogic.inputIssue(for: schedule) { throw issue }
        let pending = try disk.access { state, save in
            guard state.pendingNight == nil, state.grant == nil else { throw NativeControlError.grantInProgress }
            guard state.version < UInt64.max else { throw NativeControlError.invalidState }
            state.version += 1
            let plan = RegisteredNight(version: state.version, name: Self.prefix + "night." + UUID().uuidString,
                                       schedule: schedule)
            state.pendingNight = plan
            try save(state)
            return plan
        }
        do {
            try registerNight(pending)
            let previous = try disk.access { state, save in
                guard state.pendingNight == pending, isRegistered(pending.name) else {
                    throw NativeControlError.staleOperation
                }
                let previous = state.night
                state.night = pending
                state.pendingNight = nil
                state.savedSchedule = schedule
                state.experiment = experiment
                state.lastGrantWindow = nil
                state.record("已注册作息 v\(pending.version)")
                try save(state)
                return previous
            }
            if let previous { stop([previous.name]) }
        } catch {
            stop([pending.name])
            try? disk.access { state, save in
                guard state.pendingNight == pending else { return }
                state.pendingNight = nil
                state.record("作息注册未提交")
                try save(state)
            }
            throw error
        }
        try reconcile()
    }

    // Called after the host regains foreground. Extensions only reconcile existing activities.
    func recover(repairMissingNight: Bool, clockChanged: Bool = false) throws {
        if clockChanged { try reconcile(discardGrant: true) }
        let existing = ownedActivities
        let plan = try disk.access { state, _ in
            (state.night, state.pendingNight, state.grant)
        }
        let used = Set([plan.0?.name, plan.1?.name, plan.2?.name].compactMap { $0 })
        stop(existing.filter { !used.contains($0) })
        if let pending = plan.1 {
            // The host owns night installation; a persisted pending night at activation was interrupted.
            try disk.access { state, save in
                guard state.pendingNight == pending else { return }
                state.pendingNight = nil
                state.record("清理中断的作息安装")
                try save(state)
            }
            stop([pending.name])
        }
        if repairMissingNight, let night = plan.0, clockChanged || !isRegistered(night.name) {
            // A missing registration must not leave an old shield applied if repair throws.
            try reconcile()
            try registerNight(night)
            if try snapshot.night != night { stop([night.name]) }
        }
        try reconcile()
    }

    func requestUnlock(triggeringApp: ApplicationToken?) throws {
        try reconcile()
        let existingRecovery = ownedActivities.filter { $0.hasPrefix(Self.prefix + "recover.") }
        let prepared = try disk.access { state, save in
            let now = context
            guard let night = state.night, state.pendingNight == nil, isRegistered(night.name),
                  let window = try SleepScheduleLogic.evaluate(night.schedule, in: now).activeWindow else {
                throw NativeControlError.noNight
            }
            guard let experiment = state.experiment else { throw NativeControlError.experimentRequired }
            guard state.grant == nil else { throw NativeControlError.grantInProgress }
            guard experiment.allowRepeat || state.lastGrantWindow != window else { throw NativeControlError.grantAlreadyUsed }
            if experiment.scope == .tappedApp, triggeringApp == nil { throw NativeControlError.incompatibleScope }
            let id = UUID()
            guard let lease = RecoveryLease(id: id, planVersion: night.version, window: window,
                                            issued: now.now, uptime: uptime) else { throw NativeControlError.noNight }
            let grant = NativeGrant(name: Self.prefix + "recover." + id.uuidString, lease: lease,
                                    candidate: experiment.candidate,
                                    target: experiment.scope == .tappedApp ? triggeringApp : nil)
            state.grant = grant
            state.record("开始注册放行恢复 · \(grant.candidate.rawValue)")
            try save(state)
            return grant
        }
        do {
            // Names were captured before reserving this grant. None can be reused by a newer grant.
            stop(existingRecovery)
            try registerRecovery(prepared)
            try disk.access { state, save in
                let now = context
                guard var grant = state.grant, grant.lease.id == prepared.lease.id,
                      let plan = state.night, state.pendingNight == nil, isRegistered(plan.name),
                      let window = try SleepScheduleLogic.evaluate(plan.schedule, in: now).activeWindow,
                      grant.lease.isCurrent(planVersion: plan.version, window: window, now: now.now, uptime: uptime),
                      isRegistered(grant.name) else { throw NativeControlError.staleOperation }
                grant.committed = true
                state.grant = grant
                state.lastGrantWindow = window
                state.record("恢复活动已注册，提交放行 · 截止 \(grant.lease.deadline.ISO8601Format())")
                // A crash before this write leaves the shield intact. The recovery activity
                // is already registered when this write completes, before touching ManagedSettings.
                try save(state)
                apply(grant)
            }
        } catch {
            stop([prepared.name])
            try? disk.access { state, save in
                guard state.grant?.lease.id == prepared.lease.id else { return }
                state.grant = nil
                state.record("放行未提交，保留限制")
                try save(state)
            }
            throw error
        }
    }

    enum Callback: String { case start, end, endWarning }

    func reconcile(activity: DeviceActivityName? = nil, callback: Callback? = nil, discardGrant: Bool = false) throws {
        let retired: String? = try disk.access { state, save in
            if let name = activity?.rawValue {
                guard state.night?.name == name || state.grant?.name == name else { return nil }
                if state.grant?.name == name, let callback,
                   callback != .end,
                   callback != (state.grant?.candidate == .endWarning ? .endWarning : .start) {
                    return nil
                }
                state.record("\(state.night?.name == name ? "夜窗" : "恢复")回调 · \(callback?.rawValue ?? "unknown")")
            }
            let now = context
            let active = state.night.flatMap { night in
                isRegistered(night.name)
                    ? (try? SleepScheduleLogic.evaluate(night.schedule, in: now))?.activeWindow : nil
            }
            let grant = state.grant
            let disposition: RecoveryLease.Disposition
            if !discardGrant, let grant, let active, let night = state.night {
                disposition = grant.lease.disposition(
                    planVersion: night.version, window: active, now: now.now, uptime: uptime,
                    committed: grant.committed, recoveryRegistered: grant.committed && isRegistered(grant.name))
            } else {
                disposition = .discard
            }
            let retired = disposition == .discard ? grant?.name : nil
            if retired != nil {
                state.grant = nil
                state.record("放行到期、窗口变化或恢复活动缺失")
            }
            // Re-shielding or releasing at wake must still run if an expiry/log write fails.
            if active == nil { settings.clearAllSettings() }
            else if disposition == .usable, let grant { apply(grant) }
            else { apply(nil) }
            if retired != nil || activity != nil { try save(state) }
            return retired
        }
        // Avoid calling the scheduler synchronously from its Monitor callbacks.
        if activity == nil, let retired { stop([retired]) }
    }

    func safeStop() throws {
        do {
            try disk.access { state, save in
                state.night = nil
                state.pendingNight = nil
                state.grant = nil
                state.lastGrantWindow = nil
                state.experiment = nil
                state.record("安全退出，保留已保存的作息")
                try save(state)
                settings.clearAllSettings()
            }
        } catch {
            stop(ownedActivities)
            settings.clearAllSettings()
            throw error
        }
        stop(ownedActivities)
    }

    func reportFailure(_ error: Error, operation: String) {
        disk.log.error("\(operation, privacy: .public): \(String(describing: error), privacy: .private)")
        try? disk.access { state, save in
            state.record("\(operation)失败")
            try save(state)
        }
    }

    private func apply(_ grant: NativeGrant?) {
        if let grant {
            if let target = grant.target {
                settings.shield.applicationCategories = .all(except: [target])
            } else {
                settings.clearAllSettings()
            }
        } else {
            settings.shield.applicationCategories = .all(except: [])
        }
    }

    private func registerNight(_ plan: RegisteredNight) throws {
        let now = context
        let evaluation = try SleepScheduleLogic.evaluate(plan.schedule, in: now)
        let expected: SleepWindow?
        if let active = evaluation.activeWindow {
            expected = active
        } else {
            let bedtime = try evaluation.nextBedtime.get()
            let boundary = ScheduleContext(now: bedtime, calendar: now.calendar, timeZone: now.calendar.timeZone)
            expected = try SleepScheduleLogic.evaluate(plan.schedule, in: boundary).activeWindow
        }
        let schedule = DeviceActivitySchedule(
            intervalStart: DateComponents(hour: plan.schedule.bedtime.hour, minute: plan.schedule.bedtime.minute),
            intervalEnd: DateComponents(hour: plan.schedule.wakeTime.hour, minute: plan.schedule.wakeTime.minute),
            repeats: true)
        guard let expected, let interval = schedule.nextInterval,
              interval.start == expected.start, interval.end == expected.end, interval.duration >= 15 * 60 else {
            throw NativeControlError.invalidInterval
        }
        try center.startMonitoring(DeviceActivityName(plan.name), during: schedule)
    }

    private func registerRecovery(_ grant: NativeGrant) throws {
        let timing = grant.candidate.timing(for: grant.lease.deadline)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        func components(_ time: Date) -> DateComponents {
            var parts = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: time)
            parts.calendar = utc
            parts.timeZone = utc.timeZone
            return parts
        }
        let warning = timing.warningLead > 0 ? DateComponents(minute: Int(timing.warningLead / 60)) : nil
        let schedule = DeviceActivitySchedule(intervalStart: components(timing.start), intervalEnd: components(timing.end),
                                              repeats: false, warningTime: warning)
        guard let interval = schedule.nextInterval, timing.matches(interval) else { throw NativeControlError.invalidInterval }
        try center.startMonitoring(DeviceActivityName(grant.name), during: schedule)
        guard isRegistered(grant.name) else { throw NativeControlError.missingMonitor }
    }

    private var ownedActivities: [String] {
        center.activities.map(\.rawValue).filter { $0.hasPrefix(Self.prefix) }
    }

    private func isRegistered(_ name: String) -> Bool {
        center.activities.contains(DeviceActivityName(name))
    }

    private func stop(_ names: [String]) {
        let owned = names.filter { $0.hasPrefix(Self.prefix) }.map { DeviceActivityName($0) }
        if !owned.isEmpty { center.stopMonitoring(owned) }
    }
}
