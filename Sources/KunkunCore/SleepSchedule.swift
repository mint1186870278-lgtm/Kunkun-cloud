import Foundation

public enum ScheduleInputError: Error, Equatable {
    case invalidLocalTime(hour: Int, minute: Int)
}

public struct LocalTime: Codable, Comparable, Equatable {
    public let hour: Int
    public let minute: Int

    public init(hour: Int, minute: Int) throws {
        guard (0..<24).contains(hour), (0..<60).contains(minute) else {
            throw ScheduleInputError.invalidLocalTime(hour: hour, minute: minute)
        }
        self.hour = hour
        self.minute = minute
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.hour * 60 + lhs.minute < rhs.hour * 60 + rhs.minute
    }

    private enum CodingKeys: String, CodingKey { case hour, minute }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(hour: values.decode(Int.self, forKey: .hour),
                      minute: values.decode(Int.self, forKey: .minute))
    }
}

public struct SleepSchedule: Codable, Equatable {
    public let bedtime: LocalTime
    public let wakeTime: LocalTime

    public init(bedtime: LocalTime, wakeTime: LocalTime) {
        self.bedtime = bedtime
        self.wakeTime = wakeTime
    }

    public var nominalMinutes: Int {
        let difference = (wakeTime.hour - bedtime.hour) * 60 + wakeTime.minute - bedtime.minute
        return difference < 0 ? difference + 24 * 60 : difference
    }
}

public enum ScheduleIssue: Error, Equatable {
    case identicalTimes
    case shortWindowNeedsDecision(nominalMinutes: Int)
    case nonexistentTime(LocalTime, day: Date)
    case ambiguousTime(LocalTime, day: Date)
    case unresolvableDay
}

public struct SleepWindow: Codable, Equatable {
    public let start: Date
    public let end: Date
    public let timeZoneIdentifier: String

    public func contains(_ instant: Date) -> Bool {
        start <= instant && instant < end
    }

    public func unlockDeadline(from instant: Date) -> Date? {
        guard contains(instant) else { return nil }
        return min(instant.addingTimeInterval(5 * 60), end)
    }
}

public struct ScheduleEvaluation: Equatable {
    public let activeWindow: SleepWindow?
    public let nextBedtime: Result<Date, ScheduleIssue>
    public let nextWakeTime: Result<Date, ScheduleIssue>
}

public struct ScheduleContext {
    public let now: Date
    public let calendar: Calendar

    public init(now: Date, calendar: Calendar, timeZone: TimeZone) {
        var localCalendar = calendar
        localCalendar.timeZone = timeZone
        self.now = now
        self.calendar = localCalendar
    }
}

public enum SleepScheduleLogic {
    public static func inputIssue(for schedule: SleepSchedule) -> ScheduleIssue? {
        if schedule.nominalMinutes == 0 { return .identicalTimes }
        if schedule.nominalMinutes < 15 {
            return .shortWindowNeedsDecision(nominalMinutes: schedule.nominalMinutes)
        }
        return nil
    }

    // A short window has unambiguous math. The caller decides whether to register it.
    public static func evaluate(_ schedule: SleepSchedule, in context: ScheduleContext) throws -> ScheduleEvaluation {
        guard schedule.nominalMinutes != 0 else { throw ScheduleIssue.identicalTimes }
        let calendar = context.calendar
        guard let today = calendar.dateInterval(of: .day, for: context.now),
              let yesterdayDate = calendar.date(byAdding: .day, value: -1, to: today.start),
              let yesterday = calendar.dateInterval(of: .day, for: yesterdayDate),
              let tomorrow = calendar.dateInterval(of: .day, for: today.end) else {
            throw ScheduleIssue.unresolvableDay
        }
        let crossesMidnight = schedule.bedtime > schedule.wakeTime
        let activeToday = try window(schedule, bedDay: today, wakeDay: crossesMidnight ? tomorrow : today, in: context)
        let activeYesterday: SleepWindow?
        if crossesMidnight && activeToday == nil {
            activeYesterday = try window(schedule, bedDay: yesterday, wakeDay: today, in: context)
        } else {
            activeYesterday = nil
        }
        return ScheduleEvaluation(
            activeWindow: activeToday ?? activeYesterday,
            nextBedtime: next(schedule.bedtime, today: today, tomorrow: tomorrow, in: context),
            nextWakeTime: next(schedule.wakeTime, today: today, tomorrow: tomorrow, in: context)
        )
    }

    private struct Occurrence {
        let earliest: Date
        let latest: Date
        let result: Result<Date, ScheduleIssue>
    }

    private static func occurrence(_ time: LocalTime, day: DateInterval, calendar: Calendar) -> Occurrence {
        let beforeDay = day.start.addingTimeInterval(-1)
        let components = DateComponents(hour: time.hour, minute: time.minute, second: 0)
        func match(_ policy: Calendar.RepeatedTimePolicy) -> Date? {
            guard let result = calendar.nextDate(after: beforeDay, matching: components,
                                                 matchingPolicy: .strict, repeatedTimePolicy: policy),
                  result < day.end else { return nil }
            return result
        }
        guard let first = match(.first), let last = match(.last) else {
            // A gap has no valid instant. Its next valid match only bounds where the uncertainty starts.
            let edge = calendar.nextDate(after: beforeDay, matching: components, matchingPolicy: .nextTime)
            let bound = min(edge ?? day.end, day.end)
            return Occurrence(earliest: bound, latest: bound,
                              result: .failure(.nonexistentTime(time, day: day.start)))
        }
        let result: Result<Date, ScheduleIssue> = first == last
            ? .success(first) : .failure(.ambiguousTime(time, day: day.start))
        return Occurrence(earliest: first, latest: last, result: result)
    }

    private static func window(_ schedule: SleepSchedule, bedDay: DateInterval, wakeDay: DateInterval,
                               in context: ScheduleContext) throws -> SleepWindow? {
        let start = occurrence(schedule.bedtime, day: bedDay, calendar: context.calendar)
        let end = occurrence(schedule.wakeTime, day: wakeDay, calendar: context.calendar)
        guard start.earliest <= context.now, context.now < end.latest else { return nil }
        return SleepWindow(start: try start.result.get(), end: try end.result.get(),
                           timeZoneIdentifier: context.calendar.timeZone.identifier)
    }

    private static func next(_ time: LocalTime, today: DateInterval, tomorrow: DateInterval,
                             in context: ScheduleContext) -> Result<Date, ScheduleIssue> {
        let current = occurrence(time, day: today, calendar: context.calendar)
        if current.latest > context.now { return current.result }
        return occurrence(time, day: tomorrow, calendar: context.calendar).result
    }
}
