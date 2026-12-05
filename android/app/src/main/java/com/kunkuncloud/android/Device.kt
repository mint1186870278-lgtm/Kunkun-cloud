package com.kunkuncloud.android

import java.time.Instant
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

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
    suspend fun connect()
    fun disconnect()
    suspend fun reconnect() = connect()
    suspend fun updateSchedule(schedule: SleepSchedule)
    suspend fun sendBedtimeEvent(event: BedtimeEvent)
    suspend fun readLatestReport(): SleepReport?
}

class DeviceSelector(private val real: DeviceService?, private val mock: DeviceService) {
    init {
        require(real == null || real.source == DeviceSource.Real)
        require(mock.source == DeviceSource.Mock)
    }

    fun source(demo: Boolean) = if (demo) DeviceSource.Mock else DeviceSource.Real
    fun select(demo: Boolean): DeviceService? = if (demo) mock else real
}

suspend fun DeviceService.readVerifiedReport(expected: DeviceSource): SleepReport? {
    if (source != expected) return null
    return readLatestReport()?.takeIf { it.source == expected }
}

class MockDeviceService(
    private val connectionDelay: Long = 1200,
    private val outcome: () -> Boolean = { true }
) : DeviceService {
    override val source = DeviceSource.Mock
    private val events = MutableStateFlow<DeviceEvent>(DeviceEvent.ConnectionChanged(ConnectionState.NotConnected))
    override val event = events.asStateFlow()
    private var state = ConnectionState.NotConnected
    private var generation = 0
    var schedule: SleepSchedule? = null
        private set
    var lastBedtimeEvent: BedtimeEvent? = null
        private set

    override suspend fun connect() {
        if (state == ConnectionState.Connecting || state == ConnectionState.Connected) return
        val attempt = ++generation
        publish(ConnectionState.Connecting)
        try { delay(connectionDelay) }
        catch (exception: kotlinx.coroutines.CancellationException) {
            if (attempt == generation) publish(ConnectionState.Disconnected)
            throw exception
        }
        if (attempt == generation) publish(if (outcome()) ConnectionState.Connected else ConnectionState.Failed)
    }

    override fun disconnect() {
        generation++
        publish(ConnectionState.Disconnected)
    }

    override suspend fun updateSchedule(schedule: SleepSchedule) { this.schedule = schedule }
    override suspend fun sendBedtimeEvent(event: BedtimeEvent) { lastBedtimeEvent = event }

    override suspend fun readLatestReport(): SleepReport? =
        if (state == ConnectionState.Connected) sampleReport() else null

    private fun publish(connection: ConnectionState) {
        state = connection
        events.value = DeviceEvent.ConnectionChanged(connection)
    }

    companion object {
        fun sampleReport(): SleepReport {
            val start = Instant.parse("2026-12-05T15:18:00Z")
            val end = Instant.parse("2026-12-05T22:42:00Z")
            return SleepReport("demo-night-01", DeviceSource.Mock, "Asia/Shanghai",
                SleepData(start, end, 26640, listOf(SleepSegment(start, end, true)),
                    SleepMetric("bpm", 62.0), SleepMetric("breaths/min", 15.0)))
        }
    }
}
