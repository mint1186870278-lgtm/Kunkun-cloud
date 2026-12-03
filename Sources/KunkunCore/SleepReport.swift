import Foundation

public enum ReportSource: String, Codable, CaseIterable { case mock, device }

public enum SleepState: String, Codable { case asleep, awake }

public struct SleepSegment: Codable, Equatable {
    public let start: Date
    public let end: Date
    public let state: SleepState

    public init(start: Date, end: Date, state: SleepState) {
        self.start = start
        self.end = end
        self.state = state
    }
}

public struct MetricSample: Codable, Equatable {
    public let start: Date
    public let end: Date?
    public let value: Double

    public init(start: Date, end: Date? = nil, value: Double) {
        self.start = start
        self.end = end
        self.value = value
    }
}

public struct SleepMetric: Codable, Equatable {
    public let unit: String
    public let average: Double?
    public let samples: [MetricSample]?

    public init(unit: String, average: Double? = nil, samples: [MetricSample]? = nil) {
        self.unit = unit
        self.average = average
        self.samples = samples
    }
}

public enum ReportError: Error, Equatable {
    case invalidID, invalidTimeZone, invalidTimestamp, invalidInterval, invalidDuration
    case invalidUnit(expected: String), invalidMetricValue, missingContent
    case sourceMismatch(expected: ReportSource)
    case conflictingReportID(String)
}

public struct SleepReport: Codable, Equatable {
    public let reportId: String
    public let source: ReportSource
    public let reportTimeZone: String
    public let totalSleepSeconds: Int?
    public let fellAsleepAt: Date?
    public let wokeUpAt: Date?
    public let timeline: [SleepSegment]?
    public let heartRate: SleepMetric?
    public let respiratoryRate: SleepMetric?

    public init(reportId: String, source: ReportSource, reportTimeZone: String,
                totalSleepSeconds: Int? = nil, fellAsleepAt: Date? = nil, wokeUpAt: Date? = nil,
                timeline: [SleepSegment]? = nil, heartRate: SleepMetric? = nil, respiratoryRate: SleepMetric? = nil) {
        self.reportId = reportId
        self.source = source
        self.reportTimeZone = reportTimeZone
        self.totalSleepSeconds = totalSleepSeconds
        self.fellAsleepAt = fellAsleepAt
        self.wokeUpAt = wokeUpAt
        self.timeline = timeline
        self.heartRate = heartRate
        self.respiratoryRate = respiratoryRate
    }

    public func validate(expectedSource: ReportSource) throws {
        guard source == expectedSource else { throw ReportError.sourceMismatch(expected: expectedSource) }
        guard !reportId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ReportError.invalidID }
        guard TimeZone(identifier: reportTimeZone) != nil else { throw ReportError.invalidTimeZone }
        guard [fellAsleepAt, wokeUpAt].compactMap({ $0 }).allSatisfy({ $0.timeIntervalSinceReferenceDate.isFinite }) else {
            throw ReportError.invalidTimestamp
        }
        if let start = fellAsleepAt, let end = wokeUpAt, start >= end {
            throw ReportError.invalidInterval
        }
        if let duration = totalSleepSeconds {
            guard duration >= 0 else { throw ReportError.invalidDuration }
            if let start = fellAsleepAt, let end = wokeUpAt, Double(duration) > end.timeIntervalSince(start) {
                throw ReportError.invalidDuration
            }
        }
        guard totalSleepSeconds != nil || fellAsleepAt != nil || wokeUpAt != nil ||
                !(timeline ?? []).isEmpty || heartRate != nil || respiratoryRate != nil else {
            throw ReportError.missingContent
        }
        var previousEnd: Date?
        for segment in timeline ?? [] {
            try validateInterval(start: segment.start, end: segment.end, previousEnd: previousEnd)
            previousEnd = segment.end
        }
        try validateMetric(heartRate, unit: "bpm")
        try validateMetric(respiratoryRate, unit: "breaths/min")
    }

    // Available timestamps order reports when both reports contain them.
    var latestTimestamp: Date? {
        let timelineEnd = timeline?.last?.end
        let heartSample = heartRate?.samples?.last
        let respiratorySample = respiratoryRate?.samples?.last
        return [wokeUpAt, fellAsleepAt, timelineEnd, heartSample?.end ?? heartSample?.start,
                respiratorySample?.end ?? respiratorySample?.start].compactMap { $0 }.max()
    }

    private func validateMetric(_ metric: SleepMetric?, unit: String) throws {
        guard let metric else { return }
        guard metric.unit == unit else { throw ReportError.invalidUnit(expected: unit) }
        if let average = metric.average, !average.isFinite || average <= 0 {
            throw ReportError.invalidMetricValue
        }
        let samples = metric.samples ?? []
        guard metric.average != nil || !samples.isEmpty else { throw ReportError.missingContent }
        var previousEnd: Date?
        var previousStart: Date?
        for sample in samples {
            guard sample.value.isFinite, sample.value > 0 else { throw ReportError.invalidMetricValue }
            try validateInterval(start: sample.start, end: sample.end, previousEnd: previousEnd)
            if let previousStart, sample.start <= previousStart { throw ReportError.invalidInterval }
            previousStart = sample.start
            previousEnd = sample.end ?? sample.start
        }
    }

    private func validateInterval(start: Date, end: Date?, previousEnd: Date?) throws {
        guard start.timeIntervalSinceReferenceDate.isFinite,
              (end ?? start).timeIntervalSinceReferenceDate.isFinite else { throw ReportError.invalidTimestamp }
        if let end, start >= end { throw ReportError.invalidInterval }
        if let previousEnd, start < previousEnd { throw ReportError.invalidInterval }
        if let fellAsleepAt, start < fellAsleepAt { throw ReportError.invalidInterval }
        if let wokeUpAt, start >= wokeUpAt || (end ?? start) > wokeUpAt { throw ReportError.invalidInterval }
    }
}

public enum ReportAvailability: Equatable {
    case notLoaded(ReportSource)
    case noData(ReportSource)
    case available(SleepReport)
    case failed(ReportSource, ReportFailure)

    public var source: ReportSource {
        switch self {
        case .notLoaded(let source), .noData(let source), .failed(let source, _): return source
        case .available(let report): return report.source
        }
    }
}

public enum ReportFailure: Equatable {
    case device(DeviceFailure)
    case validation(ReportError)
    case storage(StorageError)
}
