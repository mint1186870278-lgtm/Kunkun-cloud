package com.kunkuncloud.android

import java.time.Instant
import java.time.LocalTime
import java.time.ZoneOffset
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.*
import org.junit.Test

class CheckpointRegressionTest {
    private val zone = ZoneOffset.UTC
    private val night = SleepSchedule(LocalTime.of(23, 0), LocalTime.of(7, 0))
    private val bedtime = Instant.parse("2026-12-05T23:00:00Z")
    private val wake = Instant.parse("2026-12-06T07:00:00Z")
    private val original = SleepPlan(night, bedtime.minusSeconds(60), interventionEnabled = true)

    private inner class Fixture(initial: SleepPlan? = original) {
        var read = ClockReading(bedtime, zone, 1_000_000, 2)
        var stored = initial
        var guard = false
        var failWrite = false
        var failAlarm = false
        var canSchedule = true
        var guardWritable = true
        var failGuardClear = false
        var failCancellation = false
        var alarm: Boundary? = null
        var writes = 0
        var alarms = 0
        val controller = create()

        fun create() = PlanController(stored, { read }, { Access(true, canSchedule) }, {
            writes++
            if (failWrite) false else { stored = it; true }
        }, { boundary ->
            alarms++
            if (boundary == null && failCancellation) false else {
                alarm = if (failAlarm) null else boundary
                !failAlarm
            }
        }, {
            if (guardWritable && (it || !failGuardClear)) { guard = it; true } else false
        }, guard)

        fun advance(seconds: Long) {
            read = read.copy(now = read.now.plusSeconds(seconds), elapsedMillis = read.elapsedMillis + seconds * 1000)
        }
    }

    private class FakeReal : DeviceService {
        override val source = DeviceSource.Real
        override val event = MutableStateFlow<DeviceEvent>(DeviceEvent.ConnectionChanged(ConnectionState.NotConnected))
        var payload: SleepReport? = null
        var schedule: SleepSchedule? = null
        var discoveries = 0
        var connections = 0
        var reconnections = 0
        var allowed = true
        val events = mutableListOf<BedtimeEvent>()
        override suspend fun discover(): Boolean {
            discoveries++
            return allowed
        }
        override suspend fun reconnect() {
            reconnections++
            connect()
        }
        override suspend fun connect() {
            connections++
            event.value = DeviceEvent.ConnectionChanged(ConnectionState.Connected)
        }
        override fun disconnect() { event.value = DeviceEvent.ConnectionChanged(ConnectionState.Disconnected) }
        override suspend fun updateSchedule(schedule: SleepSchedule) { this.schedule = schedule }
        override suspend fun sendBedtimeEvent(event: BedtimeEvent) { events += event }
        override suspend fun readLatestReport() = payload
    }

    private suspend fun withSession(real: Fixture, device: DeviceService? = null,
                                    demoEnabled: Boolean = true, chinese: Boolean = false,
                                    block: suspend (ProductSession, Fixture) -> Unit) {
        val scope = CoroutineScope(kotlin.coroutines.coroutineContext + SupervisorJob())
        val demo = DemoClock()
        val mock = Fixture(null)
        val mockPlan = PlanController(null, demo::read, { Access(true, true) },
            { mock.stored = it; mock.writes++; true }, { true })
        real.controller.refresh()
        val demoMode = if (demoEnabled) ProductDemo(mockPlan, demo, MockDeviceService(0)) else null
        val session = ProductSession(real.controller, demoMode, device,
            scope, chinese, {}, { real.controller.refresh(); Unit }, real.controller::stop)
        try { block(session, mock) } finally { scope.cancel() }
    }

    @Test fun mockSetupInterventionReportAndExitLeaveRealPlanAndAlarmUnchanged() = runBlocking {
        val real = Fixture()
        withSession(real) { session, mock ->
            val snapshot = real.controller.state.value
            val alarm = real.alarm
            val alarms = real.alarms
            session.enterMock()
            val connected = withTimeout(1000) { session.state.first { it.page == Page.Connected } }
            assertTrue(connected.mock)
            assertNull(connected.system.plan)
            session.nextSetup()
            session.updateTime(true, TimeField.Minute, 17)
            session.save()
            assertEquals(17, mock.stored?.schedule?.bedtime?.minute)
            session.navigate(Page.Permissions)
            assertNotEquals(Page.Permissions, session.state.value.page)
            session.previewBedtime()
            assertEquals(Page.Reminder, session.state.value.page)
            session.previewUnlock()
            assertEquals(Page.Snoozed, session.state.value.page)
            session.previewExpiry()
            assertEquals(Page.SecondReminder, session.state.value.page)
            session.showReport()
            withTimeout(1000) { session.state.first { it.page == Page.Report } }
            session.closeReport()
            session.stop()
            session.refresh()
            assertEquals(snapshot, real.controller.state.value)
            assertEquals(original, real.stored)
            assertEquals(0, real.writes)
            assertEquals(alarm, real.alarm)
            assertEquals(alarms, real.alarms)
            session.exitMock()
            assertFalse(session.state.value.mock)
            assertFalse(session.isPreview)
            assertEquals(Page.Reminder, session.state.value.page)
        }
    }

    @Test fun downloadedAndPreinstalledKnownActivitiesAreBothEligible() {
        val downloaded = classifyWindow(safetyPackage = false, knownActivity = true, sameOrdinaryPackage = false)
        val preinstalled = classifyWindow(safetyPackage = false, knownActivity = true, sameOrdinaryPackage = false)
        assertEquals(WindowEvidence.OrdinaryActivity, downloaded)
        assertEquals(downloaded, preinstalled)
    }

    @Test fun safetySurfaceWinsEvenWhenActivityIsKnownAndUnknownFailsOpen() {
        assertEquals(WindowEvidence.SafetySurface, classifyWindow(true, true, false))
        assertEquals(WindowEvidence.Unknown, classifyWindow(false, false, false))
    }

    @Test fun transientWindowDoesNotLoseSameAppAcrossAlarmAndUnlockExpiry() {
        val foreground = ForegroundState()
        foreground.observe(WindowEvidence.OrdinaryActivity)
        foreground.observe(classifyWindow(false, false, true))
        val fixture = Fixture()
        fixture.controller.refresh()
        assertEquals(PlanResult.Success, fixture.controller.unlock())
        fixture.advance(300)
        fixture.controller.refresh(force = true)
        assertTrue(foreground.ordinary)
        assertEquals(Restriction.Restricted, fixture.controller.state.value.restriction)
        foreground.observe(WindowEvidence.SafetySurface)
        assertFalse(foreground.ordinary)
        foreground.observe(WindowEvidence.OrdinaryActivity)
        foreground.reset()
        assertFalse(foreground.ordinary)
        foreground.observe(WindowEvidence.Unknown)
        assertFalse(foreground.ordinary)
        foreground.observe(WindowEvidence.OrdinaryActivity)
        assertTrue(foreground.ordinary)
    }

    @Test fun consumedUnlockStaysExpiredAfterRollback() {
        val fixture = Fixture()
        fixture.controller.refresh()
        fixture.controller.unlock()
        fixture.advance(300)
        fixture.controller.refresh()
        assertNull(fixture.stored?.unlock)
        assertNotNull(fixture.stored?.expiredWindow)
        fixture.read = fixture.read.copy(now = bedtime.plusSeconds(120))
        fixture.controller.refresh()
        assertEquals(Restriction.Restricted, fixture.controller.state.value.restriction)
    }

    @Test fun elapsedDeadlineSurvivesProcessRestartAndWallRollback() {
        val fixture = Fixture()
        fixture.controller.refresh()
        fixture.controller.unlock()
        fixture.advance(301)
        fixture.read = fixture.read.copy(now = bedtime.plusSeconds(90))
        fixture.stored = PlanCodec.decode(PlanCodec.encode(requireNotNull(fixture.stored)))
        val restored = fixture.create()
        restored.refresh()
        assertEquals(Restriction.Restricted, restored.state.value.restriction)
        assertNull(fixture.stored?.unlock)
    }

    @Test fun timeChangesAndRebootCannotExtendGrant() {
        val fixture = Fixture()
        fixture.controller.refresh()
        fixture.controller.unlock()
        fixture.advance(90)
        fixture.read = fixture.read.copy(now = bedtime.plusSeconds(30))
        fixture.controller.refresh(force = true)
        assertEquals(Restriction.TemporarilyUnlocked, fixture.controller.state.value.restriction)
        assertEquals(Boundary(1_300_000, true), fixture.alarm)
        fixture.read = fixture.read.copy(boot = 3, elapsedMillis = 10)
        val rebooted = fixture.create()
        rebooted.refresh()
        assertEquals(Restriction.Restricted, rebooted.state.value.restriction)
        assertNull(fixture.stored?.unlock)
    }

    @Test fun forwardClockChangeAndWakeEndAuthorization() {
        val fixture = Fixture()
        fixture.read = fixture.read.copy(now = wake.minusSeconds(90))
        fixture.controller.refresh()
        fixture.controller.unlock()
        assertEquals(wake, fixture.stored?.unlock?.deadline)
        fixture.read = fixture.read.copy(now = wake)
        fixture.controller.refresh(force = true)
        assertEquals(Restriction.Inactive, fixture.controller.state.value.restriction)
        assertNull(fixture.stored?.unlock)
    }

    @Test fun failedExpiryWriteAndWallRollbackCannotRestoreUnlockOnSameBoot() {
        val fixture = Fixture()
        fixture.controller.refresh()
        assertEquals(PlanResult.Success, fixture.controller.unlock())
        fixture.advance(30)
        fixture.read = fixture.read.copy(now = bedtime.plusSeconds(301))
        fixture.failWrite = true
        assertEquals(PlanResult.StorageFailed, fixture.controller.refresh(force = true))
        assertEquals(Restriction.Restricted, fixture.controller.state.value.restriction)
        assertNotNull(fixture.stored?.unlock)
        fixture.read = fixture.read.copy(now = bedtime.plusSeconds(60))
        fixture.stored = PlanCodec.decode(PlanCodec.encode(requireNotNull(fixture.stored)))
        val restarted = fixture.create()
        val result = restarted.refresh()
        assertEquals(Restriction.Restricted, restarted.state.value.restriction)
        assertEquals(PlanResult.StorageFailed, result)
        fixture.failWrite = false
        assertEquals(PlanResult.Success, restarted.refresh())
        assertNull(fixture.stored?.unlock)
    }

    @Test fun failedInitialActivationCannotActivateAfterRefreshOrRestartButCanRetry() {
        val fixture = Fixture(original.copy(interventionEnabled = false))
        fixture.failAlarm = true
        assertEquals(PlanResult.SchedulingFailed, fixture.controller.enable())
        assertFalse(fixture.controller.state.value.active)
        assertNull(fixture.alarm)
        val enabledOnDiskAfterFailure = fixture.stored?.interventionEnabled
        fixture.failAlarm = false
        assertEquals(PlanResult.Success, fixture.controller.refresh())
        val activeAfterRefresh = fixture.controller.state.value.active
        val alarmAfterRefresh = fixture.alarm
        val restarted = fixture.create()
        assertEquals(PlanResult.Success, restarted.refresh())
        assertEquals(listOf(false, false, null, false, null),
            listOf(enabledOnDiskAfterFailure, activeAfterRefresh, alarmAfterRefresh,
                restarted.state.value.active, fixture.alarm))
        assertEquals(PlanResult.Success, restarted.enable())
        assertTrue(restarted.state.value.active)
        assertEquals(true, fixture.stored?.interventionEnabled)
        assertEquals(Boundary(wake.toEpochMilli(), false), fixture.alarm)
    }

    @Test fun acknowledgedMorningReportClosesWithoutExactAlarmPermission() = runBlocking {
        val fixture = Fixture()
        fixture.read = fixture.read.copy(now = wake)
        fixture.canSchedule = false
        withSession(fixture) { session, _ ->
            assertEquals(Page.NoData, session.state.value.page)
            session.closeReport()
            assertEquals(wake, fixture.stored?.seenWake)
            assertEquals(Page.Monitoring, session.state.value.page)
            assertEquals(PlanResult.PermissionUnavailable, session.state.value.system.failure)
        }
    }

    @Test fun acknowledgedMorningReportClosesWhenAlarmRegistrationFails() = runBlocking {
        val fixture = Fixture()
        fixture.read = fixture.read.copy(now = wake)
        fixture.failAlarm = true
        withSession(fixture) { session, _ ->
            assertEquals(Page.NoData, session.state.value.page)
            session.closeReport()
            assertEquals(wake, fixture.stored?.seenWake)
            assertEquals(Page.Monitoring, session.state.value.page)
            assertEquals(PlanResult.SchedulingFailed, session.state.value.system.failure)
        }
    }

    @Test fun activationWriteFailureSurfacesFailedAlarmCancellationAndRefreshRetriesIt() {
        val fixture = Fixture(original.copy(interventionEnabled = false))
        fixture.failWrite = true
        fixture.failCancellation = true
        assertEquals(PlanResult.StorageFailed, fixture.controller.enable())
        assertEquals(PlanResult.StorageFailed, fixture.controller.state.value.failure)
        assertTrue(fixture.controller.state.value.alarmCleanupPending)
        assertFalse(fixture.controller.state.value.active)
        assertEquals(false, fixture.stored?.interventionEnabled)
        assertNotNull(fixture.alarm)
        assertTrue(fixture.guard)

        fixture.failCancellation = false
        fixture.failWrite = false
        assertEquals(PlanResult.Success, fixture.controller.refresh())
        assertFalse(fixture.controller.state.value.alarmCleanupPending)
        assertNull(fixture.alarm)
        assertFalse(fixture.controller.state.value.active)
        val restarted = fixture.create()
        assertEquals(PlanResult.Success, restarted.refresh())
        assertFalse(restarted.state.value.active)
        assertEquals(PlanResult.Success, restarted.enable())
        assertTrue(restarted.state.value.active)
    }

    @Test fun failedActivationGuardClearKeepsCandidateDisabledAcrossRestart() {
        val fixture = Fixture(original.copy(interventionEnabled = false))
        fixture.failGuardClear = true
        assertEquals(PlanResult.StorageFailed, fixture.controller.enable())
        assertEquals(true, fixture.stored?.interventionEnabled)
        assertTrue(fixture.guard)
        assertNull(fixture.alarm)
        assertFalse(fixture.controller.state.value.active)
        fixture.failGuardClear = false
        assertEquals(PlanResult.Success, fixture.controller.refresh())
        assertFalse(fixture.controller.state.value.active)

        val restarted = fixture.create()
        assertEquals(PlanResult.Success, restarted.refresh())
        assertFalse(restarted.state.value.active)
        assertNull(fixture.alarm)
        assertEquals(PlanResult.Success, restarted.enable())
        assertFalse(fixture.guard)
        assertTrue(restarted.state.value.active)
        assertNotNull(fixture.alarm)
    }

    @Test fun activationDoesNotSucceedWhenAlarmRegistrationFails() {
        val fixture = Fixture(original.copy(interventionEnabled = false))
        fixture.failAlarm = true
        assertEquals(PlanResult.SchedulingFailed, fixture.controller.enable())
        assertFalse(fixture.controller.state.value.active)
    }

    @Test fun deactivationStorageFailureStopsOverlayAndPreventsRestartReactivation() {
        val fixture = Fixture()
        fixture.controller.refresh()
        fixture.failWrite = true
        assertEquals(PlanResult.StorageFailed, fixture.controller.stop())
        assertFalse(fixture.controller.state.value.active)
        assertNull(fixture.alarm)
        assertTrue(fixture.guard)
        assertTrue(requireNotNull(fixture.stored).interventionEnabled)
        val restarted = fixture.create()
        restarted.refresh()
        assertFalse(restarted.state.value.active)
    }

    @Test fun stopRequestsOsFallbackWhenBothDurableWritesFail() {
        val fixture = Fixture()
        fixture.controller.refresh()
        fixture.failWrite = true
        fixture.guardWritable = false
        assertEquals(PlanResult.StorageFailed, fixture.controller.stop())
        assertTrue(fixture.controller.requiresServiceDisable())
        assertFalse(fixture.controller.state.value.active)
    }

    @Test fun permissionUnavailableReleasesAndCanRecoverOnlyWhenAvailable() {
        val fixture = Fixture()
        fixture.controller.refresh()
        fixture.canSchedule = false
        assertEquals(PlanResult.PermissionUnavailable, fixture.controller.refresh())
        assertNull(fixture.alarm)
        assertFalse(fixture.controller.state.value.active)
        fixture.canSchedule = true
        assertEquals(PlanResult.Success, fixture.controller.refresh())
        assertTrue(fixture.controller.state.value.active)
    }

    @Test fun morningAcknowledgmentAndScheduleEditImmediatelyReconcile() = runBlocking {
        val fixture = Fixture()
        fixture.read = fixture.read.copy(now = wake)
        withSession(fixture) { session, _ ->
            assertEquals(Page.NoData, session.state.value.page)
            assertEquals(wake, session.state.value.showingWake)
            session.closeReport()
            assertEquals(Page.Monitoring, session.state.value.page)
            assertEquals(wake, fixture.stored?.seenWake)
            session.navigate(Page.Bedtime)
            session.updateTime(true, TimeField.Hour, 6)
            session.updateTime(false, TimeField.Hour, 9)
            session.navigate(Page.Wake)
            session.save()
            assertEquals(Page.Reminder, session.state.value.page)
        }
    }

    @Test fun realAdapterConnectsAndRejectsMockProvenance() = runBlocking {
        val fixture = Fixture(null)
        val adapter = FakeReal()
        val mockSample = MockDeviceService.sampleReport()
        withSession(fixture, adapter) { session, _ ->
            session.navigate(Page.Connect)
            session.connect()
            withTimeout(1000) { session.state.first { it.page == Page.Connected } }
            assertEquals(1, adapter.connections)
            session.nextSetup()
            session.save()
            withTimeout(1000) {
                while (adapter.schedule == null) kotlinx.coroutines.yield()
            }
            adapter.payload = mockSample
            assertNull(adapter.readVerifiedReport(DeviceSource.Real))
            session.showReport()
            assertEquals(Page.NoData, session.state.value.page)
            val reportStart = bedtime.minusSeconds(28800)
            val valid = SleepReport("device-night", DeviceSource.Real, "UTC",
                SleepData(reportStart, bedtime, 28000, listOf(SleepSegment(reportStart, bedtime, true)),
                    SleepMetric("bpm", 64.0), SleepMetric("breaths/min", 16.0)))
            adapter.payload = valid.copy(data = valid.data.copy(seconds = -1))
            assertNull(adapter.readVerifiedReport(DeviceSource.Real))
            adapter.payload = valid
            session.showReport()
            val report = withTimeout(1000) { session.state.first { it.page == Page.Report } }.report
            assertEquals(DeviceSource.Real, report?.source)
        }
    }

    @Test fun releaseDemoFactoryNeverRequestsAndroidContext() {
        if (!BuildConfig.DEBUG) {
            assertNull(createDemoMode { error("Release must not open demo storage") })
        }
    }

    @Test fun productionStartsInSystemModeAndKeepsExistingSettings() = runBlocking {
        val fixture = Fixture()
        withSession(fixture, demoEnabled = false, chinese = true) { session, _ ->
            session.enterMock()
            assertFalse(session.state.value.demoAvailable)
            assertFalse(session.state.value.mock)
            assertTrue(session.state.value.chinese)
            assertEquals(original, session.state.value.system.plan)
            assertEquals(0, fixture.writes)
            session.navigate(Page.Connect)
            session.connect()
            assertEquals(Page.Failed, session.state.value.page)
            session.returnToMonitoring()
            assertEquals(Page.Reminder, session.state.value.page)
            assertEquals(PlanResult.Success, fixture.controller.unlock())
            session.refresh()
            assertEquals(Page.Snoozed, session.state.value.page)
            fixture.advance(300)
            session.refresh()
            assertEquals(Page.SecondReminder, session.state.value.page)
            session.showReport()
            assertEquals(Page.NoData, session.state.value.page)
            assertNull(session.state.value.report)
        }
    }

    @Test fun unavailableConnectionCanBeSkippedAndLocalScheduleSaved() = runBlocking {
        val fixture = Fixture(null)
        withSession(fixture, demoEnabled = false) { session, _ ->
            session.navigate(Page.Connect)
            session.connect()
            assertEquals(Page.Failed, session.state.value.page)
            session.connect()
            assertEquals(Page.Failed, session.state.value.page)
            session.backFromConnection()
            assertEquals(Page.Connect, session.state.value.page)
            session.nextSetup()
            assertEquals(Page.Bedtime, session.state.value.page)
            session.save()
            assertEquals(night, fixture.stored?.schedule)
            assertEquals(Page.Permissions, session.state.value.page)
        }
    }

    @Test fun realDiscoveryRetrySyncAndEventsUseInjectedAdapter() = runBlocking {
        val fixture = Fixture()
        fixture.advance(-60)
        val adapter = FakeReal().apply { allowed = false }
        withSession(fixture, adapter, demoEnabled = false) { session, _ ->
            suspend fun awaitEvent(event: BedtimeEvent) = withTimeout(1000) {
                while (event !in adapter.events) kotlinx.coroutines.yield()
            }
            session.navigate(Page.Connect)
            session.connect()
            withTimeout(1000) { session.state.first { it.page == Page.Failed } }
            assertEquals(1, adapter.discoveries)
            assertEquals(0, adapter.connections)
            adapter.allowed = true
            session.connect()
            withTimeout(1000) { session.state.first { it.page == Page.Connected } }
            withTimeout(1000) { while (adapter.schedule == null) kotlinx.coroutines.yield() }
            assertEquals(2, adapter.discoveries)
            assertEquals(1, adapter.reconnections)
            assertEquals(night, adapter.schedule)
            session.returnToMonitoring()
            fixture.advance(60)
            session.refresh()
            awaitEvent(BedtimeEvent.WindowStarted)
            session.dismissReminder()
            assertEquals(PlanResult.Success, fixture.controller.unlock())
            session.refresh()
            awaitEvent(BedtimeEvent.TemporaryUnlock)
            fixture.advance(300)
            session.refresh()
            awaitEvent(BedtimeEvent.RestrictionResumed)
            fixture.advance(8 * 3600 - 300L)
            session.refresh()
            awaitEvent(BedtimeEvent.Wake)
            assertFalse(BedtimeEvent.GoodNight in adapter.events)
            session.disconnectDevice()
            assertEquals(DeviceEvent.ConnectionChanged(ConnectionState.Disconnected), adapter.event.value)
        }
    }

    @Test fun alternatingWheelFieldsWrapAndSaveUsingLatestValues() = runBlocking {
        val fixture = Fixture(null)
        withSession(fixture) { session, _ ->
            session.nextSetup()
            session.updateTime(true, TimeField.Hour, 24)
            session.updateTime(true, TimeField.Minute, -1)
            session.updateTime(true, TimeField.Hour, -1)
            session.updateTime(true, TimeField.Minute, 61)
            assertEquals(LocalTime.of(23, 1), session.state.value.bedtime)
            session.save()
            val encoded = PlanCodec.encode(requireNotNull(fixture.stored))
            assertEquals(LocalTime.of(23, 1), PlanCodec.decode(encoded)?.schedule?.bedtime)
        }
    }
}
