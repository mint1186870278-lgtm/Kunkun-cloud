package com.kunkuncloud.android

import android.app.Application
import android.content.Context
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import java.time.Instant
import java.time.LocalTime
import java.time.ZoneId
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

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
    val hasDevice: Boolean = false,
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
    private val preferences = app.getSharedPreferences("mock-sleep-settings", Context.MODE_PRIVATE)
    private val simulation = DemoClock()
    private val mock = PlanController(
        PlanCodec.decode(preferences.getString("plan", null)), simulation::read,
        { Access(true, true) },
        { preferences.edit().putString("plan", PlanCodec.encode(it)).commit() },
        { true }
    )
    val session = ProductSession(real.controller, mock, simulation, app.createRealDevice(), MockDeviceService(),
        viewModelScope, real.chinese, { real.chinese = it }, { real.refresh(force = true) }, real::stop)
}

class DemoClock {
    private var now = Instant.now()
    fun read() = ClockReading.simulation(now, ZoneId.systemDefault())
    fun move(to: Instant) { now = to }
}

class ProductSession(
    private val real: PlanController,
    private val mock: PlanController,
    private val simulation: DemoClock,
    realDevice: DeviceService?,
    mockDevice: DeviceService,
    private val scope: CoroutineScope,
    chinese: Boolean,
    private val saveLanguage: (Boolean) -> Unit,
    private val refreshReal: () -> Unit,
    private val stopReal: () -> PlanResult
) {
    private val devices = DeviceSelector(realDevice, mockDevice)
    private var deviceJobs = mutableListOf<Job>()
    private var connection = ConnectionState.NotConnected
    private var modeGeneration = 0
    private var dismissed: Restriction? = null
    private var preview = false
    private var lastRestriction = Restriction.Inactive
    private val ui = MutableStateFlow(ProductState(Page.Welcome, chinese))
    val state = ui.asStateFlow()
    private val plan get() = if (ui.value.mock) mock else real

    init {
        restoreMode(false)
        scope.launch { real.state.collect { if (!ui.value.mock) observe(it) } }
        scope.launch { mock.state.collect { if (ui.value.mock) observe(it) } }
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
        modeGeneration++
        deviceJobs.forEach(Job::cancel)
        deviceJobs.clear()
        connection = ConnectionState.NotConnected
        preview = false
        dismissed = null
        val snapshot = (if (mockMode) mock else real).state.value
        val schedule = snapshot.plan?.schedule
        lastRestriction = snapshot.restriction
        ui.update {
            it.copy(mock = mockMode, hasDevice = devices.select(mockMode) != null, system = snapshot,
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
                        is DeviceEvent.ConnectionChanged -> {
                            connection = event.state
                            if (ui.value.page in connectionPages) {
                                when (connection) {
                                    ConnectionState.Connecting -> navigate(Page.Searching)
                                    ConnectionState.Connected -> if (ui.value.page != Page.Connect) navigate(Page.Connected)
                                    ConnectionState.Failed -> navigate(Page.Failed)
                                    ConnectionState.Disconnected -> navigate(Page.Disconnected)
                                    ConnectionState.NotConnected -> Unit
                                }
                            } else if (connection == ConnectionState.Disconnected && ui.value.page == Page.Monitoring) {
                                navigate(Page.Disconnected)
                            }
                        }
                        DeviceEvent.ReportReady -> plan.state.value.pendingWake?.let { wake ->
                            if (ui.value.showingWake == wake || ui.value.page in monitorPages) showReport(wake)
                        }
                    }
                }
            }
        }
        if (schedule != null) reconcile()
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
        if (!ui.value.mock) {
            mock.refresh()
            restoreMode(true)
        }
        connect()
    }

    fun exitMock() {
        if (!ui.value.mock) return
        if (preview) simulation.move(Instant.now())
        restoreMode(false)
    }

    fun connect() {
        val device = devices.select(ui.value.mock) ?: return
        if (connection == ConnectionState.Connected) { navigate(Page.Connected); return }
        navigate(Page.Searching)
        deviceJobs += scope.launch {
            try { device.reconnect() }
            catch (exception: kotlinx.coroutines.CancellationException) { throw exception }
            catch (_: Exception) { navigate(Page.Failed) }
        }
    }

    fun disconnectMock() {
        if (ui.value.mock) devices.select(true)?.disconnect()
    }

    fun save() {
        val schedule = SleepSchedule(ui.value.bedtime, ui.value.wakeTime)
        val result = plan.save(schedule)
        if (!accept(result)) return
        val device = devices.select(ui.value.mock)
        if (connection == ConnectionState.Connected && device != null) {
            deviceJobs += scope.launch {
                try { device.updateSchedule(schedule) }
                catch (exception: kotlinx.coroutines.CancellationException) { throw exception }
                catch (_: Exception) { /* A link failure does not undo the local plan. */ }
            }
        }
        if (ui.value.mock && plan.state.value.plan?.interventionEnabled != true && !accept(plan.enable())) return
        if (!ui.value.mock && plan.state.value.plan?.interventionEnabled != true) navigate(Page.Permissions)
        else returnToMonitoring()
    }

    fun enable() {
        if (accept(plan.enable())) returnToMonitoring()
    }

    fun stop() {
        val result = if (ui.value.mock) mock.stop() else stopReal()
        if (accept(result)) returnToMonitoring()
    }

    fun dismissReminder() {
        dismissed = plan.state.value.restriction
        sendEvent(BedtimeEvent.GoodNight)
        navigate(Page.Monitoring)
    }

    private fun sendEvent(event: BedtimeEvent) {
        val device = devices.select(ui.value.mock) ?: return
        if (connection == ConnectionState.Connected) deviceJobs += scope.launch {
            try { device.sendBedtimeEvent(event) }
            catch (exception: kotlinx.coroutines.CancellationException) { throw exception }
            catch (_: Exception) { /* Hardware is optional. */ }
        }
    }

    fun showReport(wake: Instant? = null, withData: Boolean = true) {
        val generation = modeGeneration
        val mode = ui.value.mock
        val device = devices.select(mode)
        ui.update { it.copy(showingWake = wake, page = Page.NoData, report = null, error = null) }
        if (withData && device != null && connection == ConnectionState.Connected) {
            deviceJobs += scope.launch {
                val report = try { device.readVerifiedReport(devices.source(mode)) }
                catch (exception: kotlinx.coroutines.CancellationException) { throw exception }
                catch (_: Exception) { null }
                if (generation == modeGeneration && ui.value.showingWake == wake &&
                    ui.value.page in reportPages && report != null) {
                    ui.update { it.copy(report = report, page = Page.Report) }
                }
            }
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
        val schedule = mock.state.value.plan?.schedule ?: return
        val read = simulation.read()
        val evaluation = schedule.evaluate(read.now, read.zone)
        val boundary = evaluation.active?.let { read.now }
            ?: evaluation.nextBoundary?.takeIf { schedule.evaluate(it, read.zone).active != null } ?: return
        preview = true
        dismissed = null
        simulation.move(boundary)
        if (mock.state.value.plan?.interventionEnabled != true) mock.enable()
        mock.refresh()
        returnToMonitoring()
    }

    fun previewUnlock() {
        if (isPreview && accept(mock.unlock())) returnToMonitoring()
    }

    fun previewExpiry() {
        if (!isPreview) return
        val deadline = mock.state.value.plan?.unlock?.deadline ?: return
        simulation.move(deadline)
        mock.refresh()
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
