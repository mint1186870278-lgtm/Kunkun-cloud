import Foundation
import KunkunCore
import SwiftUI

enum ProductPage: String {
    case welcome, connect, finding, connected, bedtime, wake, monitoring
    case reminder, snoozed, secondReminder, disconnected, report, noData
}

@MainActor
final class ProductFlow: ObservableObject {
    let demo: Bool
    private let system: SystemScreenTimeService?
    private let device: (any DeviceService)?
    private let mockDevice: MockDeviceService?
    private let core: ApplicationCoordinator?
    private let clock: DemoClock
    @Published private(set) var page: ProductPage = .welcome
    @Published private(set) var restriction: RestrictionState = .unrestricted
    @Published private(set) var savedPlan: SleepSchedule?
    @Published private(set) var report: SleepReport?
    @Published private(set) var deadline: Date?
    @Published private(set) var authorizing = false
    @Published var message: ProductMessage?
    @Published var bedtime: Date
    @Published var wakeTime: Date
    private var acknowledgedWindow: SleepWindow?
    private var reconnecting = false
    private let testing: Bool
    private var lastSystemWindow: SleepWindow?

    private final class DemoClock {
        var now = Date(timeIntervalSince1970: 1_796_478_300)
    }

    init(demo: Bool, testing: Bool, actualDevice: (any DeviceService)? = nil) {
        self.demo = demo
        self.testing = testing
        let clock = DemoClock()
        self.clock = clock
        bedtime = Self.date(hour: 23, minute: 0)
        wakeTime = Self.date(hour: 7, minute: 0)
        let example = demo ? MockDeviceService() : nil
        mockDevice = example
        if let example { device = example }
        else { device = actualDevice?.source == .device ? actualDevice : nil }
        system = demo ? nil : SystemScreenTimeService()
        if let device {
            let context: @MainActor () -> ScheduleContext = {
                ScheduleContext(now: demo ? clock.now : .now, calendar: .current, timeZone: .current)
            }
            let testSession = ProcessInfo.processInfo.environment["KUNKUN_UI_TEST_SESSION"].flatMap(UUID.init(uuidString:))
            let root = testing ? URL.temporaryDirectory.appendingPathComponent((testSession ?? UUID()).uuidString)
                : URL.applicationSupportDirectory.appendingPathComponent(demo ? "ProductMock" : "Product")
            core = ApplicationCoordinator(screen: MockScreenTimeService(context: context),
                                          device: device, storage: FileLocalPersistence(directory: root), context: context)
        } else {
            core = nil
        }
        if demo {
            core?.restore()
            savedPlan = core?.state.plan?.schedule
        } else {
            savedPlan = try? system?.engine.snapshot.savedSchedule
        }
        if let savedPlan {
            use(schedule: savedPlan)
            page = .monitoring
        }
    }

    var showConnection: Bool { device != nil }
    var hasSystemPlan: Bool { (try? system?.engine.snapshot.night) != nil }

    func begin() { page = .connect }
    func skipConnection() { page = savedPlan == nil ? .bedtime : .monitoring }
    func edit() { page = .bedtime }
    func setBedtime() { page = .wake }
    func connectAgain() { reconnecting = true; page = .connect }
    func finishConnection() { skipConnection() }

    func observeDevice() async {
        guard let core else { return }
        async let events: Void = core.runDeviceEvents()
        for await state in core.observeStates() {
            if demo { restriction = state.restriction }
            switch state.device.connection {
            case .connected where page == .finding: page = .connected
            case .failed where page == .finding, .disconnected where page == .finding:
                page = .disconnected
            case .disconnected where page == .monitoring: page = .disconnected
            default: break
            }
        }
        _ = await events
    }

    func connect() async {
        guard let core else {
            message = .deviceUnavailable
            return
        }
        if case .connected = core.state.device.connection { page = .connected; return }
        page = .finding
        if reconnecting { core.reconnect() } else { core.connect() }
        reconnecting = false
        if let mockDevice {
            let generation = mockDevice.connection.generation
            do { try await Task.sleep(for: .milliseconds(testing ? 2400 : 1200)) } catch { return }
            mockDevice.finishConnection(generation: generation)
        }
    }

    func saveSchedule() async {
        guard !authorizing else { return }
        authorizing = true
        defer { authorizing = false }
        do {
            let schedule = try SleepSchedule(bedtime: Self.local(bedtime), wakeTime: Self.local(wakeTime))
            if demo, let core {
                // Start an explicit new demo run just before the chosen bedtime.
                let localBedtime = Self.date(hour: schedule.bedtime.hour, minute: schedule.bedtime.minute)
                clock.now = localBedtime.addingTimeInterval(-60)
                if core.state.authorization != .authorized { await core.requestAuthorization() }
                core.saveSchedule(schedule)
                guard core.state.controlFailure == nil else { message = .scheduleUnavailable; return }
                savedPlan = core.state.plan?.schedule
                restriction = core.state.restriction
            } else if let system {
                if system.authorization != .approved { try await system.requestAuthorization() }
                let experiment = try system.engine.snapshot.experiment
                try system.install(schedule, experiment: experiment)
                savedPlan = try system.engine.snapshot.savedSchedule
            }
            acknowledgedWindow = nil
            page = .monitoring
            refreshPresentation()
        } catch {
            message = .systemError(error.localizedDescription)
        }
    }

    func refreshPresentation() {
        if demo {
            core?.reconcile()
            if let value = core?.state.restriction { restriction = value }
        }
        guard page == .monitoring, let savedPlan,
              let window = try? SleepScheduleLogic.evaluate(savedPlan, in: context).activeWindow,
              window != acknowledgedWindow,
              demo || hasSystemPlan else { return }
        page = .reminder
    }

    func refreshAtSystemBoundaries() async {
        guard !demo else { return }
        if hasSystemPlan, let system {
            do { try system.refresh() }
            catch { message = .systemError(error.localizedDescription) }
        }
        while !Task.isCancelled {
            if let window = lastSystemWindow, Date.now >= window.end,
               [.monitoring, .reminder].contains(page) {
                lastSystemWindow = nil
                await showMorningReport()
            }
            refreshPresentation()
            guard let savedPlan,
                  let result = try? SleepScheduleLogic.evaluate(savedPlan, in: context) else { return }
            if let window = result.activeWindow, hasSystemPlan { lastSystemWindow = window }
            let boundaries = [try? result.nextBedtime.get(), try? result.nextWakeTime.get()].compactMap { $0 }
            guard let next = boundaries.min() else { return }
            do { try await Task.sleep(for: .seconds(max(1, next.timeIntervalSinceNow))) } catch { return }
        }
    }

    func dismissReminder() {
        if let savedPlan { acknowledgedWindow = try? SleepScheduleLogic.evaluate(savedPlan, in: context).activeWindow }
        page = .monitoring
    }

    func snooze() {
        guard demo, let core else { message = .snoozePending; return }
        core.requestTemporaryUnlock(id: UUID(), scope: .allRestrictedApps, repeatRule: .afterExpiry)
        guard case .temporarilyUnlocked(let grant) = core.state.restriction else {
            message = .demoUnlockUnavailable
            return
        }
        restriction = core.state.restriction
        deadline = grant.deadline
        page = .snoozed
    }

    func advanceToBedtime() {
        guard demo, let core, let boundary = try? core.state.schedule?.nextBedtime.get() else { return }
        clock.now = boundary
        acknowledgedWindow = nil
        page = .monitoring
        refreshPresentation()
    }

    func advanceToExpiry() {
        guard demo, let deadline, page == .snoozed else { return }
        clock.now = deadline
        core?.reconcile()
        guard let core else { return }
        restriction = core.state.restriction
        page = restriction == .restricted ? .secondReminder : .monitoring
    }

    func advanceToMorning(withData: Bool) async {
        guard demo, let core, let mockDevice, let boundary = try? core.state.schedule?.nextWakeTime.get() else { return }
        clock.now = boundary
        core.reconcile()
        restriction = core.state.restriction
        if withData, let sample = try? MockDeviceService.phaseZeroReport() {
            mockDevice.setReport(.success(.available(sample)), notify: false)
        } else {
            mockDevice.setReport(.success(.noData), notify: false)
        }
        await showMorningReport()
    }

    func showMorningReport() async {
        guard let core else { report = nil; page = .noData; return }
        if case .connected = core.state.device.connection {
            await core.refreshLatestReport()
        } else {
            report = nil
            page = .noData
            return
        }
        switch core.state.report {
        case .available(let value):
            report = value
            page = .report
        case .failed:
            report = nil
            page = .noData
            message = .reportUnavailable
        case .noData, .notLoaded:
            report = nil
            page = .noData
        }
    }

    func disconnectDemo() {
        guard let mockDevice else { return }
        guard case .connected = mockDevice.connection.connection else { return }
        mockDevice.simulateLinkLoss(generation: mockDevice.connection.generation)
        page = .disconnected
    }

    func stopSystem(revoke: Bool) async {
        guard let system else { return }
        do {
            if revoke { try await system.revoke() }
            else { try system.engine.safeStop() }
            objectWillChange.send()
        } catch { message = .systemError(error.localizedDescription) }
    }

    private var context: ScheduleContext {
        ScheduleContext(now: demo ? clock.now : .now, calendar: .current, timeZone: .current)
    }

    private func use(schedule: SleepSchedule) {
        bedtime = Self.date(hour: schedule.bedtime.hour, minute: schedule.bedtime.minute)
        wakeTime = Self.date(hour: schedule.wakeTime.hour, minute: schedule.wakeTime.minute)
    }

    private static func date(hour: Int, minute: Int) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: .now) ?? .now
    }

    private static func local(_ date: Date) throws -> LocalTime {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return try LocalTime(hour: parts.hour ?? -1, minute: parts.minute ?? -1)
    }
}

enum ProductMessage: Identifiable {
    case deviceUnavailable, scheduleUnavailable, snoozePending, demoUnlockUnavailable, reportUnavailable
    case systemError(String)
    var id: String { String(describing: self) }
}
