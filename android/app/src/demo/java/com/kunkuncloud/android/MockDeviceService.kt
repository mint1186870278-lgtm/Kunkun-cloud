package com.kunkuncloud.android

import java.time.Instant
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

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

    override suspend fun discover() = true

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
