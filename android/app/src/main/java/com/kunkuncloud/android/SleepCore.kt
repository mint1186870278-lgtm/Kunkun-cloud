package com.kunkuncloud.android

import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId

data class SleepSchedule(val bedtime: LocalTime, val wakeTime: LocalTime) {
    val nominalMinutes: Int get() = Math.floorMod(
        wakeTime.toSecondOfDay() / 60 - bedtime.toSecondOfDay() / 60, 1440
    )

    fun evaluate(now: Instant, zone: ZoneId): ScheduleEvaluation {
        val today = now.atZone(zone).toLocalDate()
        val crossesMidnight = bedtime > wakeTime
        fun window(day: LocalDate): SleepWindow? {
            val start = occurrence(day, bedtime, zone) ?: return null
            val end = occurrence(if (crossesMidnight) day.plusDays(1) else day, wakeTime, zone)
                ?: return null
            return SleepWindow(start, end)
        }

        val windows = if (nominalMinutes < 15) emptyList() else
            (-2L..2L).mapNotNull { window(today.plusDays(it)) }
        val active = windows.firstOrNull { now >= it.start && now < it.end }
        return ScheduleEvaluation(
            active,
            windows.flatMap { listOf(it.start, it.end) }.filter { it > now }.minOrNull(),
            windows.map { it.end }.filter { it <= now }.maxOrNull()
        )
    }

    // The iOS contract leaves ambiguous and nonexistent wall times unresolved.
    private fun occurrence(day: LocalDate, time: LocalTime, zone: ZoneId): Instant? {
        val local = day.atTime(time)
        return zone.rules.getValidOffsets(local).singleOrNull()?.let(local::toInstant)
    }
}

data class SleepWindow(val start: Instant, val end: Instant)
data class ScheduleEvaluation(val active: SleepWindow?, val nextBoundary: Instant?, val latestWake: Instant?)
enum class Restriction { Inactive, Restricted, TemporarilyUnlocked }

data class Unlock(
    val window: SleepWindow,
    val granted: Instant,
    val deadline: Instant,
    val elapsedDeadline: Long,
    val boot: Int
) {
    fun applies(read: ClockReading, active: SleepWindow?) =
        window == active && read.boot == boot && read.now >= granted && read.now < deadline &&
            read.elapsedMillis < elapsedDeadline
}

data class SleepPlan(
    val schedule: SleepSchedule,
    val savedAt: Instant,
    val interventionEnabled: Boolean = false,
    val unlock: Unlock? = null,
    val seenWake: Instant? = null,
    val expiredWindow: SleepWindow? = null
) {
    fun restriction(now: Instant, zone: ZoneId, permission: Boolean) =
        restriction(ClockReading.simulation(now, zone), permission)

    fun restriction(read: ClockReading, permission: Boolean): Restriction {
        if (!interventionEnabled || !permission) return Restriction.Inactive
        val active = schedule.evaluate(read.now, read.zone).active ?: return Restriction.Inactive
        return if (unlock?.applies(read, active) == true) Restriction.TemporarilyUnlocked
        else Restriction.Restricted
    }

    fun grant(now: Instant, zone: ZoneId, permission: Boolean) =
        grant(ClockReading.simulation(now, zone), permission)

    fun grant(read: ClockReading, permission: Boolean): SleepPlan {
        if (restriction(read, permission) != Restriction.Restricted) return this
        val boot = read.boot ?: return this
        val window = schedule.evaluate(read.now, read.zone).active ?: return this
        val deadline = minOf(read.now.plusSeconds(300), window.end)
        val duration = java.time.Duration.between(read.now, deadline).toMillis()
        return copy(unlock = Unlock(window, read.now, deadline, read.elapsedMillis + duration, boot),
            expiredWindow = null)
    }

    fun consumeExpired(read: ClockReading): SleepPlan {
        val grant = unlock ?: return this
        val active = schedule.evaluate(read.now, read.zone).active
        return if (grant.applies(read, active)) this
        else copy(unlock = null, expiredWindow = grant.window)
    }

    fun pendingWake(now: Instant, zone: ZoneId): Instant? = schedule.evaluate(now, zone).latestWake
        ?.takeIf { it > savedAt && (seenWake == null || it > seenWake) }
}

// One atomic preference entry, shared by the Activity, receiver and accessibility service.
object PlanCodec {
    fun encode(plan: SleepPlan): String = listOf(
        plan.schedule.bedtime, plan.schedule.wakeTime, plan.savedAt, plan.interventionEnabled,
        plan.unlock?.window?.start, plan.unlock?.window?.end, plan.unlock?.granted,
        plan.unlock?.deadline, plan.seenWake, plan.unlock?.elapsedDeadline, plan.unlock?.boot,
        plan.expiredWindow?.start, plan.expiredWindow?.end
    ).joinToString("|") { it?.toString().orEmpty() }

    fun decode(value: String?): SleepPlan? = runCatching {
        val fields = requireNotNull(value).split('|')
        fun instant(index: Int) = fields[index].takeIf(String::isNotEmpty)?.let(Instant::parse)
        val schedule = SleepSchedule(LocalTime.parse(fields[0]), LocalTime.parse(fields[1]))
        require(schedule.nominalMinutes >= 15)
        // Legacy grants had no boot identity or elapsed deadline. Restore the plan only.
        val elapsed = fields.getOrNull(9)?.toLongOrNull()
        val boot = fields.getOrNull(10)?.toIntOrNull()
        val unlock = if (fields[4].isEmpty() || elapsed == null || boot == null) null else Unlock(
            SleepWindow(requireNotNull(instant(4)), requireNotNull(instant(5))),
            requireNotNull(instant(6)), requireNotNull(instant(7)), elapsed, boot
        )
        val expired = if (fields.getOrNull(11).isNullOrEmpty()) null else
            SleepWindow(requireNotNull(instant(11)), requireNotNull(instant(12)))
        SleepPlan(schedule, requireNotNull(instant(2)), fields[3].toBooleanStrict(), unlock, instant(8), expired)
    }.getOrNull()
}
