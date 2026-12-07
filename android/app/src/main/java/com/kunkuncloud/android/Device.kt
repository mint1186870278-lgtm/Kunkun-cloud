package com.kunkuncloud.android

import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import kotlinx.coroutines.flow.StateFlow

enum class ConnectionState { NotConnected, Connecting, Connected, Failed, Disconnected }
enum class DeviceSource { Mock, Real }
enum class BedtimeEvent { WindowStarted, GoodNight, TemporaryUnlock, RestrictionResumed, Wake }

sealed interface DeviceEvent {
    data class ConnectionChanged(val state: ConnectionState) : DeviceEvent
    data object ReportReady : DeviceEvent
}

data class SleepSegment(val start: Instant, val end: Instant, val asleep: Boolean)
data class SleepMetric(val unit: String, val average: Double)
data class SleepData(val fellAsleep: Instant, val wokeUp: Instant, val seconds: Long,
                     val timeline: List<SleepSegment>, val heartRate: SleepMetric, val respiratoryRate: SleepMetric)
data class SleepReport(val id: String, val source: DeviceSource, val timeZone: String, val data: SleepData)

interface DeviceService {
    val source: DeviceSource
    val event: StateFlow<DeviceEvent>
    // True only when an eligible target has been resolved by the adapter.
    suspend fun discover(): Boolean
    // Emit Connected only after the transport has confirmed the device.
    suspend fun connect()
    fun disconnect()
    suspend fun reconnect() = connect()
    suspend fun updateSchedule(schedule: SleepSchedule)
    suspend fun sendBedtimeEvent(event: BedtimeEvent)
    suspend fun readLatestReport(): SleepReport?
}

class DeviceSelector(private val real: DeviceService?, private val mock: DeviceService?) {
    init {
        require(real == null || real.source == DeviceSource.Real)
        require(mock == null || mock.source == DeviceSource.Mock)
    }

    fun source(demo: Boolean) = if (demo) DeviceSource.Mock else DeviceSource.Real
    fun select(demo: Boolean): DeviceService? = if (demo) mock else real
}

suspend fun DeviceService.readVerifiedReport(expected: DeviceSource): SleepReport? {
    if (source != expected) return null
    return readLatestReport()?.takeIf {
        it.source == expected && (expected == DeviceSource.Mock || it.hasValidRealData())
    }
}

private fun SleepReport.hasValidRealData(): Boolean {
    if (id.isBlank() || runCatching { ZoneId.of(timeZone) }.isFailure) return false
    val sleep = data
    if (sleep.wokeUp <= sleep.fellAsleep ||
        sleep.seconds !in 1..Duration.between(sleep.fellAsleep, sleep.wokeUp).seconds) return false
    var previousEnd = sleep.fellAsleep
    for (segment in sleep.timeline) {
        if (segment.start < previousEnd || segment.end <= segment.start || segment.end > sleep.wokeUp) return false
        previousEnd = segment.end
    }
    return listOf(sleep.heartRate, sleep.respiratoryRate).all {
        it.unit.isNotBlank() && it.average.isFinite() && it.average > 0
    }
}
