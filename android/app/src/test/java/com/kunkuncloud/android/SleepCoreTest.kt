package com.kunkuncloud.android

import java.time.Instant
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZoneOffset
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class SleepCoreTest {
    private val zone = ZoneOffset.UTC
    private val night = SleepSchedule(LocalTime.of(23, 0), LocalTime.of(7, 0))
    private val plan = SleepPlan(night, time("05T20:00"), true)
    private fun time(value: String) = Instant.parse("2026-12-${value}:00Z")

    @Test fun sameDayWindow() {
        val schedule = SleepSchedule(LocalTime.of(5, 0), LocalTime.of(7, 0))
        assertEquals(SleepWindow(time("06T05:00"), time("06T07:00")), schedule.evaluate(time("06T06:00"), zone).active)
    }

    @Test fun midnightWindowUsesPreviousBedtime() {
        assertEquals(SleepWindow(time("05T23:00"), time("06T07:00")), night.evaluate(time("06T01:00"), zone).active)
    }

    @Test fun bedtimeStartsRestriction() {
        assertEquals(Restriction.Inactive, plan.restriction(time("05T22:59"), zone, true))
        assertEquals(Restriction.Restricted, plan.restriction(time("05T23:00"), zone, true))
    }

    @Test fun wakeReleasesAtBoundary() {
        assertEquals(Restriction.Restricted, plan.restriction(time("06T06:59"), zone, true))
        assertEquals(Restriction.Inactive, plan.restriction(time("06T07:00"), zone, true))
    }

    @Test fun unlockAndExpiry() {
        val requested = time("06T01:00")
        val granted = plan.grant(requested, zone, true)
        assertEquals(time("06T01:05"), granted.unlock?.deadline)
        assertEquals(Restriction.TemporarilyUnlocked, granted.restriction(time("06T01:04"), zone, true))
        assertEquals(Restriction.Restricted, granted.restriction(time("06T01:05"), zone, true))
        assertEquals(granted, granted.grant(time("06T01:04"), zone, true))
    }

    @Test fun unlockNeverExtendsPastWake() {
        val granted = plan.grant(time("06T06:58"), zone, true)
        assertEquals(time("06T07:00"), granted.unlock?.deadline)
        assertEquals(Restriction.Inactive, granted.restriction(time("06T07:00"), zone, true))
    }

    @Test fun restartRestoresScheduleAndUnlockWithMinutePrecision() {
        val edited = plan.copy(schedule = SleepSchedule(LocalTime.of(23, 59), LocalTime.of(7, 1)))
            .grant(time("06T01:00"), zone, true)
        val restored = requireNotNull(PlanCodec.decode(PlanCodec.encode(edited)))
        assertEquals(edited, restored)
        assertEquals(Restriction.TemporarilyUnlocked, restored.restriction(time("06T01:03"), zone, true))
        assertEquals(Restriction.Restricted, restored.restriction(time("06T01:05"), zone, true))
    }

    @Test fun permissionRevocationAndManualStopRelease() {
        assertEquals(Restriction.Inactive, plan.restriction(time("06T01:00"), zone, false))
        assertEquals(plan, plan.grant(time("06T01:00"), zone, false))
        assertEquals(Restriction.Inactive, plan.copy(interventionEnabled = false).restriction(time("06T01:00"), zone, true))
    }

    @Test fun clockRollbackDoesNotReuseFutureGrant() {
        val granted = plan.grant(time("06T01:00"), zone, true)
        assertEquals(Restriction.Restricted, granted.restriction(time("06T00:59"), zone, true))
    }

    @Test fun noInterventionForUnresolvedDstWindow() {
        val schedule = SleepSchedule(LocalTime.of(2, 30), LocalTime.of(7, 0))
        val berlin = ZoneId.of("Europe/Berlin")
        assertNull(schedule.evaluate(Instant.parse("2026-03-29T04:00:00Z"), berlin).active)
        assertNull(schedule.evaluate(Instant.parse("2026-10-25T04:00:00Z"), berlin).active)
    }

    @Test fun wakeReportIsPendingUntilAcknowledged() {
        assertNull(plan.pendingWake(time("06T06:59"), zone))
        assertEquals(time("06T07:00"), plan.pendingWake(time("06T07:00"), zone))
        assertNull(plan.copy(seenWake = time("06T07:00")).pendingWake(time("06T07:01"), zone))
    }

    @Test fun noCorruptScheduleRestoration() {
        assertNull(PlanCodec.decode("corrupt"))
        assertNull(PlanCodec.decode(PlanCodec.encode(plan.copy(schedule = SleepSchedule(LocalTime.NOON, LocalTime.NOON)))))
    }

    @Test fun connectsDisconnectsAndReconnects() = runBlocking {
        val device = MockDeviceService(0)
        device.connect()
        assertEquals(DeviceEvent.ConnectionChanged(ConnectionState.Connected), device.event.value)
        device.updateSchedule(night)
        assertEquals(night, device.schedule)
        device.disconnect()
        assertEquals(DeviceEvent.ConnectionChanged(ConnectionState.Disconnected), device.event.value)
        device.reconnect()
        assertEquals(DeviceEvent.ConnectionChanged(ConnectionState.Connected), device.event.value)
    }

    @Test fun failedConnectionHasNoData() = runBlocking {
        val device = MockDeviceService(0) { false }
        device.connect()
        assertEquals(DeviceEvent.ConnectionChanged(ConnectionState.Failed), device.event.value)
        assertNull(device.readLatestReport())
    }

    @Test fun mockReportKeepsSourceMetricsAndTimeline() = runBlocking {
        val device = MockDeviceService(0)
        assertNull(device.readLatestReport())
        device.connect()
        val report = requireNotNull(device.readLatestReport())
        assertEquals(DeviceSource.Mock, report.source)
        assertEquals(26640L, report.data.seconds)
        assertEquals(62.0, report.data.heartRate.average, 0.0)
        assertEquals(15.0, report.data.respiratoryRate.average, 0.0)
        assertEquals(report.data.wokeUp, report.data.timeline.single().end)
    }
}
