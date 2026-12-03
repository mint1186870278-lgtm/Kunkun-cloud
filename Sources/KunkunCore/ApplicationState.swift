import Foundation

public enum SetupState: Equatable { case loading, needsAuthorization, needsSchedule, ready }

public enum ControlFailure: Equatable {
    case schedule(ScheduleIssue)
    case screenTime(ScreenTimeFailure)
    case storage(StorageError)
    case recoveryRequired
}

public enum ReconcileReason {
    case refresh
    case planEvent(version: UInt64)
    case clockChanged
    case resolveClockChange(ClockChangeResolution)
}

public struct ApplicationState: Equatable {
    public internal(set) var setup: SetupState = .loading
    public internal(set) var authorization: AuthorizationStatus
    public let screenTimeMode: ScreenTimeMode
    public internal(set) var plan: SchedulePlan?
    public internal(set) var schedule: ScheduleEvaluation?
    public internal(set) var restriction: RestrictionState = .unavailable
    public internal(set) var controlFailure: ControlFailure?
    public internal(set) var device: DeviceSnapshot
    public internal(set) var report: ReportAvailability

    public var isBedtimeWindow: Bool { schedule?.activeWindow != nil }
}

@MainActor
public final class ApplicationCoordinator {
    public private(set) var state: ApplicationState {
        didSet {
            if state != oldValue { stateUpdates?.yield(state) }
        }
    }

    private let screen: any ScreenTimeService
    private let device: any DeviceService
    private let storage: any LocalPersistence
    private let context: @MainActor () -> ScheduleContext
    private var control = ControlSnapshot()
    private var hasLoadedControl = false
    private var stateUpdates: AsyncStream<ApplicationState>.Continuation?
    private var authorizationInFlight = false
    private var authorizationRevision: UInt64 = 0
    private var reportReadRevision: UInt64 = 0
    private var invalidatedGrantID: UUID?

    public init(screen: any ScreenTimeService, device: any DeviceService, storage: any LocalPersistence,
                context: @escaping @MainActor () -> ScheduleContext) {
        self.screen = screen
        self.device = device
        self.storage = storage
        self.context = context
        state = ApplicationState(authorization: screen.authorization, screenTimeMode: screen.mode,
                                 device: device.connection, report: .notLoaded(device.source))
    }

    deinit { stateUpdates?.finish() }

    /// Subscribe once per view model. A new subscription replaces the previous one.
    public func observeStates() -> AsyncStream<ApplicationState> {
        stateUpdates?.finish()
        let pair = AsyncStream<ApplicationState>.makeStream(bufferingPolicy: .bufferingNewest(1))
        stateUpdates = pair.continuation
        pair.continuation.yield(state)
        return pair.stream
    }

    public func restore() { reconcile() }

    public func requestAuthorization() async {
        guard !authorizationInFlight else { return }
        authorizationInFlight = true
        defer { authorizationInFlight = false }
        let revision = authorizationRevision
        do {
            _ = try await screen.requestIndividualAuthorization()
            if revision != authorizationRevision, screen.authorization == .authorized {
                try screen.revokeAuthorization()
            }
            reconcile()
        } catch {
            reconcile()
            state.controlFailure = failure(for: error)
        }
    }

    public func revokeAuthorization() {
        authorizationRevision += 1
        do {
            try screen.revokeAuthorization()
            reconcile()
        } catch {
            reconcile()
            state.controlFailure = failure(for: error)
        }
    }

    public func saveSchedule(_ schedule: SleepSchedule, activeUnlock: ActiveUnlockOnScheduleChange? = nil) {
        guard loadControl() else { return }
        if let issue = SleepScheduleLogic.inputIssue(for: schedule) {
            state.controlFailure = .schedule(issue)
            return
        }
        guard control.plan?.schedule != schedule else {
            reconcile()
            return
        }
        let version = (control.plan?.version ?? 0).addingReportingOverflow(1)
        guard !version.overflow else {
            state.controlFailure = .recoveryRequired
            return
        }
        let currentContext = context()
        let plan = SchedulePlan(version: version.partialValue, schedule: schedule)
        var candidate = ControlSnapshot(plan: plan)
        let priorRegistration = screen.registeredPlan
        do {
            let evaluation = try SleepScheduleLogic.evaluate(schedule, in: currentContext)
            candidate.activeWindow = evaluation.activeWindow
            if let grant = control.unlock, grant.requestID != invalidatedGrantID,
               screen.authorization == .authorized, currentContext.now < grant.deadline {
                guard let activeUnlock else { throw ScreenTimeFailure.activeUnlockChangeRequired }
                if activeUnlock == .keepUntilDeadline, let window = candidate.activeWindow,
                   let retained = clipped(grant, to: window, now: currentContext.now) {
                    candidate.unlock = retained
                    candidate.acceptedUnlockIDs = control.acceptedUnlockIDs
                    candidate.unlockClockStatus = control.unlockClockStatus
                }
            }
            if candidate.activeWindow != nil, candidate.activeWindow == control.activeWindow {
                candidate.acceptedUnlockIDs = control.acceptedUnlockIDs
            }
            let registration = screen.authorization == .authorized ? plan : nil
            if priorRegistration != registration { try screen.replaceSchedule(registration) }
            do {
                try persist(candidate)
            } catch {
                if screen.registeredPlan != priorRegistration {
                    do { try screen.replaceSchedule(priorRegistration) }
                    catch {
                        state.restriction = .unavailable
                        state.controlFailure = .recoveryRequired
                        return
                    }
                }
                throw error
            }
            reconcile()
        } catch {
            state.controlFailure = failure(for: error)
        }
    }

    public func reconcile(_ reason: ReconcileReason = .refresh) {
        guard loadControl() else { return }
        if case .planEvent(let version) = reason, control.plan?.version != version { return }
        state.controlFailure = nil
        state.authorization = screen.authorization
        updateSetup()
        let currentContext = context()
        var candidate = control
        if state.authorization != .authorized || candidate.unlock?.requestID == invalidatedGrantID {
            candidate.clearUnlock()
        }

        let evaluation: ScheduleEvaluation?
        do {
            evaluation = try candidate.plan.map { try SleepScheduleLogic.evaluate($0.schedule, in: currentContext) }
            state.schedule = evaluation
        } catch {
            state.schedule = nil
            state.restriction = state.authorization == .authorized ? .unavailable : .unrestricted
            state.controlFailure = failure(for: error)
            rememberDiscardedGrant(in: candidate)
            tryPersist(candidate)
            return
        }

        let window = evaluation?.activeWindow
        let awaitingClockDecision = updateWindow(window, candidate: &candidate, now: currentContext.now, reason: reason)
        rememberDiscardedGrant(in: candidate)
        tryPersist(candidate)

        do {
            let registration = state.authorization == .authorized ? candidate.plan : nil
            if screen.registeredPlan != registration { try screen.replaceSchedule(registration) }
            if awaitingClockDecision {
                state.restriction = .unavailable
                if state.controlFailure == nil {
                    state.controlFailure = .screenTime(.clockChangeNeedsDecision)
                }
                return
            }
            let desired: RestrictionState
            if state.authorization != .authorized || window == nil {
                desired = .unrestricted
            } else if let grant = candidate.unlock {
                desired = .temporarilyUnlocked(grant)
            } else {
                desired = .restricted
            }
            state.restriction = try screen.reconcile(to: desired)
        } catch {
            state.restriction = state.authorization == .authorized ? .unavailable : .unrestricted
            if state.controlFailure == nil { state.controlFailure = failure(for: error) }
        }
    }

    public func requestTemporaryUnlock(id: UUID, scope: UnlockScope, repeatRule: UnlockRepeatRule? = nil) {
        reconcile()
        guard state.controlFailure == nil else { return }
        do {
            guard state.authorization == .authorized else { throw ScreenTimeFailure.unauthorized }
            let now = context().now
            guard let window = control.activeWindow, let deadline = window.unlockDeadline(from: now) else {
                throw ScreenTimeFailure.noActiveWindow
            }
            if case .triggeringApp(let reference) = scope, reference.isEmpty {
                throw ScreenTimeFailure.invalidUnlockScope
            }
            if control.acceptedUnlockIDs.contains(id) {
                guard control.unlock?.requestID == id, control.unlock?.scope == scope else {
                    throw ScreenTimeFailure.duplicateRequest
                }
                return
            }
            if !control.acceptedUnlockIDs.isEmpty {
                guard let repeatRule else { throw ScreenTimeFailure.repeatRuleRequired }
                if repeatRule == .oncePerWindow { throw ScreenTimeFailure.repeatNotAllowed }
                if control.unlock != nil, repeatRule != .renew { throw ScreenTimeFailure.unlockAlreadyActive }
            }
            let grant = TemporaryUnlock(requestID: id, scope: scope, grantedAt: now, deadline: deadline)
            var candidate = control
            candidate.unlock = grant
            candidate.acceptedUnlockIDs.insert(id)
            candidate.unlockClockStatus = .unchanged
            let previous = state.restriction
            let applied = try screen.requestTemporaryUnlock(grant)
            guard applied == .temporarilyUnlocked(grant) else {
                reconcile()
                if state.controlFailure == nil { state.controlFailure = .screenTime(.reconciliationFailed) }
                return
            }
            do {
                try persist(candidate)
                state.restriction = applied
            } catch {
                do { state.restriction = try screen.reconcile(to: previous) }
                catch {
                    state.restriction = .unavailable
                    state.controlFailure = .recoveryRequired
                    return
                }
                throw error
            }
        } catch {
            state.controlFailure = failure(for: error)
        }
    }

    public func connect(to reference: DeviceReference? = nil) {
        device.connect(to: reference)
        acceptDeviceSnapshot(device.connection)
    }

    public func disconnect() {
        device.disconnect()
        acceptDeviceSnapshot(device.connection)
    }

    public func reconnect() {
        device.reconnect()
        acceptDeviceSnapshot(device.connection)
    }

    public func runDeviceEvents() async {
        for await event in device.observeEvents() {
            await handleDeviceEvent(event)
        }
    }

    public func handleDeviceEvent(_ event: DeviceEvent) async {
        switch event {
        case .connectionChanged(let snapshot):
            acceptDeviceSnapshot(snapshot)
        case .reportReady(let generation):
            guard generation == device.connection.generation,
                  case .connected = device.connection.connection else { return }
            await refreshLatestReport()
        }
    }

    public func loadCachedReport() {
        reportReadRevision += 1
        let source = device.source
        do {
            if let cached = try storage.loadLatestReport(source: source) {
                try cached.validate(expectedSource: source)
                state.report = .available(cached)
            } else {
                state.report = .noData(source)
            }
        } catch let error as ReportError {
            state.report = .failed(source, .validation(error))
        } catch {
            state.report = .failed(source, .storage(error as? StorageError ?? .readFailed))
        }
    }

    public func refreshLatestReport() async {
        acceptDeviceSnapshot(device.connection)
        reportReadRevision += 1
        let revision = reportReadRevision
        let connection = device.connection
        let source = device.source
        let result: Result<DeviceReportResult, DeviceFailure>
        do { result = .success(try await device.readLatestReport()) }
        catch { result = .failure(error as? DeviceFailure ?? .unknown) }
        guard reportReadRevision == revision, connection.generation == device.connection.generation else { return }
        switch result {
        case .success(.available(let report)): acceptReport(report, source: source)
        case .success(.noData): state.report = .noData(source)
        case .failure(let error): state.report = .failed(source, .device(error))
        }
    }

    private func acceptReport(_ report: SleepReport, source: ReportSource) {
        do {
            try report.validate(expectedSource: source)
            let cached: SleepReport?
            do { cached = try storage.loadLatestReport(source: source) }
            catch StorageError.corruptData { cached = nil }
            if let cached {
                if cached.reportId == report.reportId {
                    guard cached == report else { throw ReportError.conflictingReportID(report.reportId) }
                    state.report = .available(cached)
                    return
                }
                if let old = cached.latestTimestamp, let new = report.latestTimestamp, new < old {
                    state.report = .available(cached)
                    return
                }
            }
            try storage.saveLatestReport(report)
            state.report = .available(report)
        } catch let error as ReportError {
            state.report = .failed(source, .validation(error))
        } catch {
            state.report = .failed(source, .storage(error as? StorageError ?? .writeFailed))
        }
    }

    private func acceptDeviceSnapshot(_ snapshot: DeviceSnapshot) {
        // A buffered event must not roll the UI back behind the adapter's current state.
        guard snapshot.generation == device.connection.generation,
              snapshot.revision == device.connection.revision,
              snapshot.revision > state.device.revision else { return }
        state.device = snapshot
    }

    private func updateWindow(_ window: SleepWindow?, candidate: inout ControlSnapshot,
                              now: Date, reason: ReconcileReason) -> Bool {
        guard let grant = candidate.unlock, let window, let retained = clipped(grant, to: window, now: now) else {
            candidate.moveToWindow(window)
            candidate.clearUnlock()
            return false
        }
        if case .resolveClockChange(let resolution) = reason {
            candidate.moveToWindow(window)
            if resolution == .keepAbsoluteDeadline {
                candidate.unlock = retained
                candidate.acceptedUnlockIDs.insert(retained.requestID)
                candidate.unlockClockStatus = .keepAbsoluteDeadline
            } else {
                candidate.clearUnlock()
            }
            return false
        }
        if case .clockChanged = reason { candidate.unlockClockStatus = .needsDecision }
        if candidate.activeWindow != window || (now < grant.grantedAt && candidate.unlockClockStatus != .keepAbsoluteDeadline) {
            candidate.unlockClockStatus = .needsDecision
        }
        return candidate.unlockClockStatus == .needsDecision
    }

    private func clipped(_ grant: TemporaryUnlock, to window: SleepWindow, now: Date) -> TemporaryUnlock? {
        let deadline = min(grant.deadline, window.end)
        guard deadline > now, deadline > grant.grantedAt else { return nil }
        return TemporaryUnlock(requestID: grant.requestID, scope: grant.scope,
                               grantedAt: grant.grantedAt, deadline: deadline)
    }

    private func loadControl() -> Bool {
        if hasLoadedControl { return true }
        do {
            control = try storage.loadControl() ?? ControlSnapshot()
            try control.validate()
            hasLoadedControl = true
            updateSetup()
            return true
        } catch {
            state.controlFailure = failure(for: error)
            return false
        }
    }

    private func persist(_ candidate: ControlSnapshot) throws {
        guard candidate != control else { return }
        try storage.saveControl(candidate)
        control = candidate
        updateSetup()
    }

    private func tryPersist(_ candidate: ControlSnapshot) {
        do { try persist(candidate) }
        catch { if state.controlFailure == nil { state.controlFailure = failure(for: error) } }
    }

    private func rememberDiscardedGrant(in candidate: ControlSnapshot) {
        if candidate.unlock == nil, let previous = control.unlock {
            // A failed cleanup write must not resurrect a revoked or expired grant in this process.
            invalidatedGrantID = previous.requestID
        }
    }

    private func updateSetup() {
        state.plan = control.plan
        if state.authorization != .authorized {
            state.setup = .needsAuthorization
        } else {
            state.setup = control.plan == nil ? .needsSchedule : .ready
        }
    }

    private func failure(for error: Error) -> ControlFailure {
        if let error = error as? StorageError { return .storage(error) }
        if let error = error as? ScheduleIssue { return .schedule(error) }
        return .screenTime(error as? ScreenTimeFailure ?? .authorizationFailed)
    }
}
