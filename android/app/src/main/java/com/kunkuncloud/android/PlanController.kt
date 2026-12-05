package com.kunkuncloud.android

import java.time.Instant
import java.time.ZoneId
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

data class ClockReading(val now: Instant, val zone: ZoneId, val elapsedMillis: Long, val boot: Int?) {
    companion object {
        fun simulation(now: Instant, zone: ZoneId) = ClockReading(now, zone, now.toEpochMilli(), 0)
    }
}

enum class PlanResult { Success, InvalidSchedule, PermissionUnavailable, StorageFailed, SchedulingFailed }
data class Access(val serviceConnected: Boolean, val exactAlarm: Boolean)
data class Boundary(val atMillis: Long, val elapsed: Boolean)
data class InterventionState(
    val plan: SleepPlan? = null,
    val serviceConnected: Boolean = false,
    val exactAlarm: Boolean = false,
    val restriction: Restriction = Restriction.Inactive,
    val pendingWake: Instant? = null,
    val resumedAfterUnlock: Boolean = false,
    val active: Boolean = false,
    val failure: PlanResult? = null,
    val alarmCleanupPending: Boolean = false
)

// Main-thread owner. The simulation supplies its own clock, store and no platform alarms.
class PlanController(
    initial: SleepPlan?,
    private val clock: () -> ClockReading,
    private val access: () -> Access,
    private val write: (SleepPlan) -> Boolean,
    private val replaceAlarm: (Boundary?) -> Boolean,
    private val stopGuard: (Boolean) -> Boolean = { true },
    stopped: Boolean = false
) {
    // Only the process that granted an unlock can prove it has not observed expiry.
    // A failed expiry write can leave a grant on disk even after the clock rolls back.
    private var plan = initial?.unlock?.let { initial.copy(unlock = null, expiredWindow = it.window) } ?: initial
    private var consumptionPending = initial?.unlock != null
    private val updates = MutableStateFlow(InterventionState(plan = plan))
    val state = updates.asStateFlow()
    private var scheduled: Boundary? = null
    private var alarmNeedsReconciliation = false
    private var manuallyStopped = stopped
    private var stopFailure = false

    fun save(schedule: SleepSchedule): PlanResult {
        if (schedule.nominalMinutes < 15) return PlanResult.InvalidSchedule
        if (plan?.schedule == schedule) return refresh()
        return persist(SleepPlan(schedule, clock().now, plan?.interventionEnabled == true && !manuallyStopped))
    }

    fun enable(): PlanResult {
        val current = plan ?: return PlanResult.InvalidSchedule
        val permissions = access()
        if (!permissions.serviceConnected || !permissions.exactAlarm) return PlanResult.PermissionUnavailable
        val read = clock()
        val boundary = current.schedule.evaluate(read.now, read.zone).nextBoundary
            ?.let { Boundary(it.toEpochMilli(), false) }
        if (boundary == null || !replaceAlarm(boundary)) {
            return failActivation(PlanResult.SchedulingFailed)
        }
        scheduled = boundary
        alarmNeedsReconciliation = false

        val next = current.copy(interventionEnabled = true, unlock = null)
        // For a new activation, keep the durable stop guard set until the last commit.
        // Even an uncertain plan write or a failed guard clear then leaves activation gated.
        if (!current.interventionEnabled || manuallyStopped) {
            if (!stopGuard(true)) return failActivation(PlanResult.StorageFailed)
            manuallyStopped = true
        }
        if (!write(next)) return failActivation(PlanResult.StorageFailed)
        if (manuallyStopped && !stopGuard(false)) return failActivation(PlanResult.StorageFailed)

        plan = next
        consumptionPending = false
        manuallyStopped = false
        stopFailure = false
        return reconcile(read, permissions, force = false)
    }

    private fun failActivation(result: PlanResult): PlanResult {
        // A failed replacement can leave an alarm behind. Cancel it and retry cleanup
        // on refresh if cancellation fails. Alarm callbacks still check the plan and guard.
        alarmNeedsReconciliation = !replaceAlarm(null)
        scheduled = null
        updates.value = updates.value.copy(
            active = false, restriction = Restriction.Inactive, resumedAfterUnlock = false,
            failure = result, alarmCleanupPending = alarmNeedsReconciliation
        )
        return result
    }

    fun stop(): PlanResult {
        manuallyStopped = true
        updates.value = updates.value.copy(active = false, restriction = Restriction.Inactive)
        val guarded = stopGuard(true)
        val stoppedPlan = plan?.copy(interventionEnabled = false, unlock = null)
        val persisted = stoppedPlan == null || write(stoppedPlan)
        plan = stoppedPlan
        if (persisted) consumptionPending = false
        stopFailure = !persisted && !guarded
        val result = refresh(force = true)
        return if (!persisted) PlanResult.StorageFailed else result
    }

    fun requiresServiceDisable(): Boolean = stopFailure

    fun unlock(): PlanResult {
        if (!state.value.active) return PlanResult.PermissionUnavailable
        val old = plan ?: return PlanResult.InvalidSchedule
        val next = old.grant(clock(), true)
        if (old == next) return PlanResult.PermissionUnavailable
        return persist(next)
    }

    fun acknowledge(wake: Instant): PlanResult {
        val next = plan?.copy(seenWake = wake) ?: return PlanResult.InvalidSchedule
        if (!write(next)) return PlanResult.StorageFailed
        plan = next
        consumptionPending = false
        // Publish scheduling or permission failures independently of report confirmation.
        refresh()
        return PlanResult.Success
    }

    fun refresh(force: Boolean = false): PlanResult = reconcile(clock(), access(), force)

    private fun reconcile(read: ClockReading, permissions: Access, force: Boolean): PlanResult {
        val existing = plan
        val current = existing?.consumeExpired(read)
        consumptionPending = consumptionPending || existing != current
        plan = current
        if (consumptionPending && current != null) consumptionPending = !write(current)
        val evaluation = current?.schedule?.evaluate(read.now, read.zone)
        val enabled = current?.interventionEnabled == true && !manuallyStopped && permissions.serviceConnected && permissions.exactAlarm
        val unlock = current?.unlock?.takeIf { it.applies(read, evaluation?.active) }
        val wall = listOfNotNull(evaluation?.nextBoundary, unlock?.deadline).minOrNull()
            ?.let { Boundary(it.toEpochMilli(), false) }
        val elapsed = unlock?.elapsedDeadline?.let { Boundary(it, true) }
        val next = if (!enabled) null else if (elapsed != null &&
            (wall == null || elapsed.atMillis - read.elapsedMillis <= wall.atMillis - read.now.toEpochMilli())) elapsed else wall
        val alarmOk = if (force || alarmNeedsReconciliation || next != scheduled) replaceAlarm(next) else true
        alarmNeedsReconciliation = !alarmOk
        scheduled = if (alarmOk) next else null
        val active = enabled && next != null && alarmOk
        val result = when {
            consumptionPending || stopFailure -> PlanResult.StorageFailed
            !alarmOk || (enabled && next == null) -> PlanResult.SchedulingFailed
            current?.interventionEnabled == true && !manuallyStopped && !enabled -> PlanResult.PermissionUnavailable
            else -> PlanResult.Success
        }
        updates.value = InterventionState(
            current, permissions.serviceConnected, permissions.exactAlarm,
            if (active) current?.restriction(read, true) ?: Restriction.Inactive else Restriction.Inactive,
            current?.pendingWake(read.now, read.zone),
            active && evaluation?.active != null && current?.expiredWindow == evaluation.active,
            active, result.takeUnless { it == PlanResult.Success },
            alarmCleanupPending = !alarmOk && next == null
        )
        return result
    }

    private fun persist(next: SleepPlan): PlanResult {
        if (!write(next)) return PlanResult.StorageFailed
        plan = next
        consumptionPending = false
        return refresh()
    }
}
