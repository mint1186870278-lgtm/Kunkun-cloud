package com.kunkuncloud.android

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import java.time.Instant
import java.time.LocalTime
import java.time.ZoneId
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

enum class Page {
    Welcome, Connect, Searching, Connected, Disconnected, Failed, Bedtime, Wake, Permissions,
    Monitoring, Reminder, Snoozed, SecondReminder, Report, NoData
}

data class ProductState(
    val page: Page,
    val chinese: Boolean,
    val bedtime: LocalTime = LocalTime.of(23, 0),
    val wakeTime: LocalTime = LocalTime.of(7, 0),
    val system: InterventionState = InterventionState(),
    val mock: Boolean = false,
    val demoAvailable: Boolean = false,
    val report: SleepReport? = null,
    val showingWake: Instant? = null,
    val error: PlanResult? = null
) {
    fun text(en: String, zh: String) = if (chinese) zh else en
}

enum class TimeField {
    Hour, Minute;
    fun merge(time: LocalTime, value: Int): LocalTime = when (this) {
        Hour -> time.withHour(Math.floorMod(value, 24))
        Minute -> time.withMinute(Math.floorMod(value, 60))
    }
}

class ProductModel(application: Application) : AndroidViewModel(application) {
    private val app = application as KunkunApplication
    private val real = app.intervention
    private val demo = createDemoMode { app }
    val session = ProductSession(real.controller, demo, app.createRealDevice(),
        viewModelScope, real.chinese, { real.chinese = it }, { real.refresh(force = true) }, real::stop)
}

class DemoClock {
    private var now = Instant.now()
    fun read() = ClockReading.simulation(now, ZoneId.systemDefault())
    fun move(to: Instant) { now = to }
}

class ProductDemo(val plan: PlanController, val clock: DemoClock, val device: DeviceService)

class ProductSession(
    private val real: PlanController,
    private val demo: ProductDemo?,
    realDevice: DeviceService?,
    private val scope: CoroutineScope,
    chinese: Boolean,
    private val saveLanguage: (Boolean) -> Unit,
    private val refreshReal: () -> Unit,
    private val stopReal: () -> PlanResult
) {
    private val devices = DeviceSelector(realDevice, demo?.device)
    private var deviceJobs = mutableListOf<Job>()
    private var connection = ConnectionState.NotConnected
    private var connectJob: Job? = null
    private var connectionEpoch = 0
    private var dismissed: Restriction? = null
    private var preview = false
    private var lastRestriction = Restriction.Inactive
    private val ui = MutableStateFlow(ProductState(Page.Welcome, chinese, demoAvailable = demo != null))
    val state = ui.asStateFlow()
    private val plan get() = if (ui.value.mock) requireNotNull(demo).plan else real

    init {
        restoreMode(false)
        scope.launch { real.state.collect { if (!ui.value.mock) observe(it) } }
        if (demo != null) scope.launch { demo.plan.state.collect { if (ui.value.mock) observe(it) } }
    }

    private fun observe(snapshot: InterventionState) {
        val previous = lastRestriction
        if (previous != snapshot.restriction) {
            lastRestriction = snapshot.restriction
            dismissed = null
            val event = when (snapshot.restriction) {
                Restriction.Inactive -> BedtimeEvent.Wake.takeIf { snapshot.pendingWake != null }
                Restriction.Restricted -> if (snapshot.resumedAfterUnlock) BedtimeEvent.RestrictionResumed else BedtimeEvent.WindowStarted
                Restriction.TemporarilyUnlocked -> BedtimeEvent.TemporaryUnlock
            }
            event?.let(::sendEvent)
        }
        ui.update { it.copy(system = snapshot) }
        if (ui.value.page in monitorPages) reconcile()
    }

    private fun restoreMode(mockMode: Boolean) {
        connectionEpoch++
        connectJob?.cancel()
        connectJob = null
        deviceJobs.forEach(Job::cancel)
        deviceJobs.clear()
        connection = ConnectionState.NotConnected
        preview = false
        dismissed = null
        val snapshot = (if (mockMode) requireNotNull(demo).plan else real).state.value
        val schedule = snapshot.plan?.schedule
        lastRestriction = snapshot.restriction
        ui.update {
            it.copy(mock = mockMode, system = snapshot,
                bedtime = schedule?.bedtime ?: LocalTime.of(23, 0),
                wakeTime = schedule?.wakeTime ?: LocalTime.of(7, 0),
                page = if (schedule == null) Page.Welcome else Page.Monitoring,
                report = null, showingWake = null, error = null)
        }
        val device = devices.select(mockMode)
        if (device != null) {
            deviceJobs += scope.launch {
                device.event.collect { event ->
                    when (event) {
                        is DeviceEvent.ConnectionChanged -> onConnectionChanged(event.state)
                        DeviceEvent.ReportReady -> plan.state.value.pendingWake?.let { wake ->
                            if (ui.value.showingWake == wake || ui.value.page in monitorPages) showReport(wake)
                        }
                    }
                }
            }
        }
        if (schedule != null) reconcile()
    }

    private fun onConnectionChanged(state: ConnectionState) {
        val previous = connection
        if (state == previous) return
        if (state == ConnectionState.Connected && previous != ConnectionState.Connecting) return
        // The collector may receive its initial snapshot after a local attempt has already started.
        if (state == ConnectionState.NotConnected && previous == ConnectionState.Connecting) return
        connection = state
        if (previous == ConnectionState.Connected) {
            connectionEpoch++
            if (ui.value.page == Page.Report) ui.update { it.copy(page = Page.NoData, report = null) }
        }
        if (state == ConnectionState.Connected && !ui.value.mock) {
            plan.state.value.plan?.schedule?.let { schedule -> withConnectedDevice { it.updateSchedule(schedule) } }
        }
        if (ui.value.page in connectionPages) {
            when (state) {
                ConnectionState.Connecting -> navigate(Page.Searching)
                ConnectionState.Connected -> if (ui.value.page != Page.Connect) navigate(Page.Connected)
                ConnectionState.Failed -> navigate(Page.Failed)
                ConnectionState.Disconnected -> navigate(Page.Disconnected)
                ConnectionState.NotConnected -> Unit
            }
        } else if (state == ConnectionState.Disconnected && ui.value.page == Page.Monitoring) {
            navigate(Page.Disconnected)
        }
    }

    fun refresh() {
        if (!ui.value.mock) {
            refreshReal()
            observe(real.state.value)
        }
    }

    fun navigate(page: Page) {
        if (page == Page.Permissions && ui.value.mock) return
        ui.update { it.copy(page = page, error = null) }
    }
    fun toggleLanguage() {
        val chinese = !ui.value.chinese
        saveLanguage(chinese)
        ui.update { it.copy(chinese = chinese) }
    }

    fun updateTime(bed: Boolean, field: TimeField, value: Int) {
        ui.update { if (bed) it.copy(bedtime = field.merge(it.bedtime, value))
            else it.copy(wakeTime = field.merge(it.wakeTime, value)) }
    }

    fun nextSetup() {
        if (plan.state.value.plan == null) navigate(Page.Bedtime) else returnToMonitoring()
    }

    fun enterMock() {
        val demo = demo ?: return
        if (!ui.value.mock) {
            demo.plan.refresh()
            restoreMode(true)
        }
        connect()
    }

    fun exitMock() {
        if (!ui.value.mock) return
        if (preview) demo?.clock?.move(Instant.now())
        restoreMode(false)
    }

    fun connect() {
        val device = devices.select(ui.value.mock)
        if (device == null) {
            onConnectionChanged(ConnectionState.Failed)
            if (ui.value.page != Page.Failed) navigate(Page.Failed)
            return
        }
        if (connection == ConnectionState.Connected) {
            navigate(Page.Connected)
            return
        }
        if (connectJob?.isActive == true) return
        val retry = connection == ConnectionState.Disconnected || connection == ConnectionState.Failed
        onConnectionChanged(ConnectionState.Connecting)
        navigate(Page.Searching)
        connectJob = scope.launch {
            try {
                val completed = withTimeoutOrNull(15_000) {
                    if (!device.discover()) return@withTimeoutOrNull false
                    if (retry) device.reconnect() else device.connect()
                    (device.event.value as? DeviceEvent.ConnectionChanged)?.state?.let(::onConnectionChanged)
                    connection == ConnectionState.Connected
                }
                if (completed != true && ui.value.page == Page.Searching) {
                    onConnectionChanged(ConnectionState.Failed)
                    if (ui.value.page == Page.Searching) navigate(Page.Failed)
                }
            } catch (exception: CancellationException) {
                throw exception
            } catch (_: Exception) {
                onConnectionChanged(ConnectionState.Failed)
                if (ui.value.page == Page.Searching) navigate(Page.Failed)
            }
        }
    }

    fun backFromConnection() {
        if (ui.value.page == Page.Connect) {
            if (plan.state.value.plan == null) navigate(Page.Welcome) else returnToMonitoring()
            return
        }
        if (ui.value.page == Page.Searching) disconnectDevice()
        navigate(Page.Connect)
    }

    fun disconnectDevice() {
        connectJob?.cancel()
        val device = devices.select(ui.value.mock) ?: return
        try {
            device.disconnect()
        } catch (_: Exception) {
            // The local session must release the link even if the adapter fails.
        }
        onConnectionChanged(ConnectionState.Disconnected)
    }

    fun save() {
        val schedule = SleepSchedule(ui.value.bedtime, ui.value.wakeTime)
        val result = plan.save(schedule)
        if (!accept(result)) return
        withConnectedDevice { it.updateSchedule(schedule) }
        if (ui.value.mock && plan.state.value.plan?.interventionEnabled != true && !accept(plan.enable())) return
        if (!ui.value.mock && plan.state.value.plan?.interventionEnabled != true) navigate(Page.Permissions)
        else returnToMonitoring()
    }

    fun enable() {
        if (accept(plan.enable())) returnToMonitoring()
    }

    fun stop() {
        val result = if (ui.value.mock) plan.stop() else stopReal()
        if (accept(result)) returnToMonitoring()
    }

    fun dismissReminder() {
        dismissed = plan.state.value.restriction
        if (ui.value.mock) sendEvent(BedtimeEvent.GoodNight)
        navigate(Page.Monitoring)
    }

    private fun sendEvent(event: BedtimeEvent) = withConnectedDevice { it.sendBedtimeEvent(event) }

    private fun withConnectedDevice(action: suspend (DeviceService) -> Unit) {
        val device = devices.select(ui.value.mock) ?: return
        if (connection != ConnectionState.Connected) return
        val epoch = connectionEpoch
        trackDeviceJob(scope.launch {
            if (epoch != connectionEpoch) return@launch
            try {
                action(device)
            } catch (exception: CancellationException) {
                throw exception
            } catch (_: Exception) {
                // Hardware failure does not affect the local bedtime plan.
            }
        })
    }

    private fun trackDeviceJob(job: Job) {
        deviceJobs.removeAll { it.isCompleted }
        deviceJobs += job
    }

    fun showReport(wake: Instant? = null, withData: Boolean = true) {
        val epoch = connectionEpoch
        val mode = ui.value.mock
        val device = devices.select(mode)
        ui.update { it.copy(showingWake = wake, page = Page.NoData, report = null, error = null) }
        if (withData && device != null && connection == ConnectionState.Connected) {
            trackDeviceJob(scope.launch {
                val report = try { device.readVerifiedReport(devices.source(mode)) }
                catch (exception: CancellationException) { throw exception }
                catch (_: Exception) { null }
                if (epoch == connectionEpoch && ui.value.showingWake == wake &&
                    ui.value.page in reportPages && report != null) {
                    ui.update { it.copy(report = report, page = Page.Report) }
                }
            })
        }
    }

    fun closeReport() {
        val wake = ui.value.showingWake
        if (wake != null && !accept(plan.acknowledge(wake))) return
        ui.update { it.copy(showingWake = null, report = null) }
        returnToMonitoring()
    }

    fun returnToMonitoring() {
        navigate(Page.Monitoring)
        reconcile()
    }

    private fun reconcile() {
        val snapshot = plan.state.value
        ui.update { it.copy(system = snapshot) }
        val wake = snapshot.pendingWake
        if (wake != null) { showReport(wake); return }
        val page = if (dismissed == snapshot.restriction) Page.Monitoring else when (snapshot.restriction) {
            Restriction.Inactive -> Page.Monitoring
            Restriction.TemporarilyUnlocked -> Page.Snoozed
            Restriction.Restricted -> if (snapshot.resumedAfterUnlock) Page.SecondReminder else Page.Reminder
        }
        if (ui.value.page != page) ui.update { it.copy(page = page) }
    }

    fun previewBedtime() {
        if (!ui.value.mock) return
        val demo = demo ?: return
        val schedule = demo.plan.state.value.plan?.schedule ?: return
        val read = demo.clock.read()
        val evaluation = schedule.evaluate(read.now, read.zone)
        val boundary = evaluation.active?.let { read.now }
            ?: evaluation.nextBoundary?.takeIf { schedule.evaluate(it, read.zone).active != null } ?: return
        preview = true
        dismissed = null
        demo.clock.move(boundary)
        if (demo.plan.state.value.plan?.interventionEnabled != true) demo.plan.enable()
        demo.plan.refresh()
        returnToMonitoring()
    }

    fun previewUnlock() {
        if (isPreview && accept(plan.unlock())) returnToMonitoring()
    }

    fun previewExpiry() {
        if (!isPreview) return
        val demo = demo ?: return
        val deadline = demo.plan.state.value.plan?.unlock?.deadline ?: return
        demo.clock.move(deadline)
        demo.plan.refresh()
        returnToMonitoring()
    }

    val isPreview: Boolean get() = ui.value.mock && preview

    private fun accept(result: PlanResult): Boolean {
        ui.update { it.copy(error = result.takeUnless { code -> code == PlanResult.Success }) }
        return result == PlanResult.Success
    }

    private companion object {
        val monitorPages = setOf(Page.Monitoring, Page.Reminder, Page.SecondReminder, Page.Snoozed)
        val connectionPages = setOf(Page.Connect, Page.Searching, Page.Connected, Page.Failed, Page.Disconnected)
        val reportPages = setOf(Page.Report, Page.NoData)
    }
}
