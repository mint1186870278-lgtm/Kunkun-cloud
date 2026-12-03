import FamilyControls
import KunkunCore
import SwiftUI
import UIKit

@main
struct KunkunCloudApp: App {
    var body: some Scene {
        WindowGroup { ScreenTimeHarness() }
    }
}

@MainActor
private final class HarnessModel: ObservableObject {
    let system = SystemScreenTimeService()
    private let mock: ApplicationCoordinator
    @Published var systemSnapshot: NativeControlState?
    @Published var status = ""
    @Published var mockStatus = ""
    @Published var busy = false
    @Published private(set) var storedPolicy = ""

    init() {
        let clock: @MainActor () -> ScheduleContext = {
            ScheduleContext(now: .now, calendar: .current, timeZone: .current)
        }
        let directory = URL.applicationSupportDirectory.appendingPathComponent("ScreenTimeHarnessMock", isDirectory: true)
        mock = ApplicationCoordinator(screen: MockScreenTimeService(context: clock), device: MockDeviceService(),
                                      storage: FileLocalPersistence(directory: directory), context: clock)
        mock.restore()
        describeMock()
    }

    func systemOperation(_ operation: () throws -> Void) {
        do {
            try operation()
            status = ""
        } catch {
            status = String(describing: error.localizedDescription)
        }
        readSnapshot()
    }

    func systemAuthorization(revoke: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if revoke { try await system.revoke() }
            else { try await system.requestAuthorization() }
            status = ""
        } catch {
            status = error.localizedDescription
        }
        readSnapshot()
    }

    func readSnapshot() {
        storedPolicy = system.engine.storedPolicy
        do { systemSnapshot = try system.engine.snapshot }
        catch {
            systemSnapshot = nil
            if status.isEmpty { status = error.localizedDescription }
        }
    }

    func installMock(_ schedule: SleepSchedule) async {
        await mock.requestAuthorization()
        mock.saveSchedule(schedule)
        describeMock()
    }

    func unlockMock() {
        mock.requestTemporaryUnlock(id: UUID(), scope: .allRestrictedApps)
        describeMock()
    }

    func refreshMock() {
        mock.reconcile()
        describeMock()
    }

    func stopMock() {
        mock.revokeAuthorization()
        describeMock()
    }

    private func describeMock() {
        mockStatus = "\(mock.state.authorization) · \(mock.state.restriction)"
        if let failure = mock.state.controlFailure { mockStatus += " · \(failure)" }
    }
}

private struct ScreenTimeHarness: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var authorization = AuthorizationCenter.shared
    @StateObject private var model = HarnessModel()
    @State private var useSystem = false
    @State private var bedtime = Date()
    @State private var wakeTime = Date().addingTimeInterval(30 * 60)
    @State private var enableExperiment = false
    @State private var candidate = RecoveryCandidate.intervalStart
    @State private var scope = UnlockExperiment.Scope.tappedApp
    @State private var repeatAfterExpiry = false
    @State private var didLoadSchedule = false
    @State private var observedApproval = false

    var body: some View {
        NavigationStack {
            Form {
                Picker("模式", selection: $useSystem) {
                    Text("Mock").tag(false)
                    Text("System").tag(true)
                }.pickerStyle(.segmented)
                Section("测试作息") {
                    DatePicker("睡觉", selection: $bedtime, displayedComponents: .hourAndMinute)
                    DatePicker("起床", selection: $wakeTime, displayedComponents: .hourAndMinute)
                }
                if useSystem { systemSections } else { mockSections }
            }
            .navigationTitle("困困云技术验证")
            .disabled(model.busy)
        }
        .onChange(of: useSystem) { system in
            if system { refreshSystem() } else { model.refreshMock() }
        }
        .onChange(of: scenePhase) { phase in
            guard phase == .active else { return }
            if useSystem { refreshSystem() } else { model.readSnapshot() }
        }
        .onReceive(authorization.$authorizationStatus) { value in
            if value == .denied || (observedApproval && value != .approved) {
                model.systemOperation { try model.system.engine.safeStop() }
            }
            observedApproval = value == .approved
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            model.systemOperation { try model.system.refresh(clockChanged: true) }
        }
    }

    @ViewBuilder private var systemSections: some View {
        Section("System · 开发签名真机") {
            Text("系统授权 · \(String(describing: authorization.authorizationStatus))")
            Button("申请或重新核对个人授权") { Task { await model.systemAuthorization(revoke: false) } }
            Toggle("启用五分钟实验", isOn: $enableExperiment)
            if enableExperiment {
                Picker("恢复策略", selection: $candidate) {
                    Text("A · 区间开始").tag(RecoveryCandidate.intervalStart)
                    Text("B · 结束预警").tag(RecoveryCandidate.endWarning)
                }
                Picker("放行范围", selection: $scope) {
                    Text("触发 Shield 的 App").tag(UnlockExperiment.Scope.tappedApp)
                    Text("困困云全部限制").tag(UnlockExperiment.Scope.allApps)
                }
                Toggle("允许到期后再次试验", isOn: $repeatAfterExpiry)
            }
            Button("注册并启用作息") {
                model.systemOperation {
                    let experiment = enableExperiment
                        ? UnlockExperiment(candidate: candidate, scope: scope, allowRepeat: repeatAfterExpiry) : nil
                    try model.system.install(schedule(), experiment: experiment)
                }
            }
            Button("测试整组放行") { model.systemOperation { try model.system.requestUnlock() } }
                .disabled(model.systemSnapshot?.experiment?.scope != .allApps)
            Button("刷新与重算（会触发补偿）") { refreshSystem() }
            Button("安全退出并停用作息", role: .destructive) {
                model.systemOperation { try model.system.engine.safeStop() }
            }
            Button("撤销系统授权", role: .destructive) { Task { await model.systemAuthorization(revoke: true) } }
            Text("启动状态 · " + (model.systemSnapshot?.night.map { "已注册版本 \($0.version)" } ?? "未启用"))
            Text("困困云 named store · \(model.storedPolicy)")
            if let night = model.systemSnapshot?.night {
                let active = (try? SleepScheduleLogic.evaluate(night.schedule, in: ScheduleContext(
                    now: .now, calendar: .current, timeZone: .current)))?.activeWindow != nil
                Text(active ? "窗口计算 · 当前应限制" : "窗口计算 · 当前应解除")
            }
            if let grant = model.systemSnapshot?.grant {
                Text("放行 · \(grant.committed ? "已提交" : "待提交") · \(grant.lease.deadline.formatted())")
            }
            if !model.status.isEmpty { Text(model.status).foregroundStyle(.red) }
        }
        Section("共享事件 · 最新在前") {
            ForEach((model.systemSnapshot?.events ?? []).reversed()) { entry in
                VStack(alignment: .leading) {
                    Text(entry.message)
                    Text(entry.date, style: .time).font(.caption)
                }
            }
        }
    }

    private var mockSections: some View {
        Section("Mock · 仅计算") {
            Text(model.mockStatus)
            Button("保存 Mock 作息") {
                Task {
                    if let plan = try? schedule() { await model.installMock(plan) }
                }
            }
            Button("模拟五分钟放行") { model.unlockMock() }
            Button("刷新 Mock") { model.refreshMock() }
            Button("停止 Mock") { model.stopMock() }
        }
    }

    private func refreshSystem() {
        model.systemOperation { try model.system.refresh() }
        if !didLoadSchedule, let schedule = model.systemSnapshot?.savedSchedule {
            bedtime = date(for: schedule.bedtime) ?? bedtime
            wakeTime = date(for: schedule.wakeTime) ?? wakeTime
        }
        didLoadSchedule = true
    }

    private func date(for time: LocalTime) -> Date? {
        Calendar.current.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: .now)
    }

    private func schedule() throws -> SleepSchedule {
        func local(_ date: Date) throws -> LocalTime {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            return try LocalTime(hour: parts.hour ?? -1, minute: parts.minute ?? -1)
        }
        return try SleepSchedule(bedtime: local(bedtime), wakeTime: local(wakeTime))
    }
}
