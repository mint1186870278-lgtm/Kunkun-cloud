import Foundation
import XCTest
@testable import KunkunCore

final class SleepReportTests: XCTestCase {
    @MainActor
    func testPhaseZeroFixtureAndMissingOptionalMetrics() async throws {
        let fixture = try MockDeviceService.phaseZeroReport()
        XCTAssertEqual(fixture.source, .mock)
        XCTAssertEqual(fixture.totalSleepSeconds, 26640)
        XCTAssertEqual(fixture.heartRate?.average, 62)
        XCTAssertNil(fixture.heartRate?.samples)
        let partial = SleepReport(reportId: "partial", source: .device, reportTimeZone: "UTC",
                                  fellAsleepAt: instant("2026-12-05T23:00:00Z"),
                                  wokeUpAt: instant("2026-12-06T07:00:00Z"))
        XCTAssertNoThrow(try partial.validate(expectedSource: .device))
        XCTAssertNil(partial.totalSleepSeconds)
        XCTAssertNil(partial.heartRate)
        XCTAssertNil(partial.respiratoryRate)
    }

    func testInvalidTimestampsAndMetricUnitsAreRejected() throws {
        let start = instant("2026-12-05T23:00:00Z")
        let end = instant("2026-12-06T07:00:00Z")
        let reversed = SleepReport(reportId: "bad", source: .mock, reportTimeZone: "UTC",
                                   fellAsleepAt: end, wokeUpAt: start)
        XCTAssertThrowsError(try reversed.validate(expectedSource: .mock)) {
            XCTAssertEqual($0 as? ReportError, .invalidInterval)
        }
        let invalid = SleepReport(reportId: "bad", source: .mock, reportTimeZone: "UTC",
                                  wokeUpAt: Date(timeIntervalSinceReferenceDate: .infinity))
        XCTAssertThrowsError(try invalid.validate(expectedSource: .mock)) {
            XCTAssertEqual($0 as? ReportError, .invalidTimestamp)
        }
        let badUnit = SleepReport(reportId: "bad", source: .mock, reportTimeZone: "UTC",
                                  heartRate: SleepMetric(unit: "rpm", average: 62))
        XCTAssertThrowsError(try badUnit.validate(expectedSource: .mock)) {
            XCTAssertEqual($0 as? ReportError, .invalidUnit(expected: "bpm"))
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let invalidJSON = #"{"reportId":"bad","source":"mock","reportTimeZone":"UTC","wokeUpAt":"invalid"}"#
        XCTAssertThrowsError(try decoder.decode(SleepReport.self, from: Data(invalidJSON.utf8)))
    }

    func testTimelineAndSeriesStayWithinTheReport() throws {
        let start = instant("2026-12-05T23:00:00Z")
        let end = start.addingTimeInterval(600)
        let middle = start.addingTimeInterval(300)
        let valid = SleepReport(reportId: "series", source: .device, reportTimeZone: "UTC",
                                totalSleepSeconds: 300, fellAsleepAt: start, wokeUpAt: end,
                                timeline: [SleepSegment(start: start, end: middle, state: .asleep),
                                           SleepSegment(start: middle, end: end, state: .awake)],
                                respiratoryRate: SleepMetric(unit: "breaths/min", samples: [
                                    MetricSample(start: start, end: middle, value: 14),
                                    MetricSample(start: middle, value: 16)
                                ]))
        XCTAssertNoThrow(try valid.validate(expectedSource: .device))
        XCTAssertNil(valid.respiratoryRate?.average)
        let invalid = SleepReport(reportId: "bad-range", source: .device, reportTimeZone: "UTC",
                                  wokeUpAt: end, heartRate: SleepMetric(unit: "bpm", samples: [
                                    MetricSample(start: end, value: 60)
                                  ]))
        XCTAssertThrowsError(try invalid.validate(expectedSource: .device)) {
            XCTAssertEqual($0 as? ReportError, .invalidInterval)
        }
    }

    func testReportIdentitySourceAndMissingContent() throws {
        let invalidID = SleepReport(reportId: " ", source: .mock, reportTimeZone: "UTC", totalSleepSeconds: 10)
        XCTAssertThrowsError(try invalidID.validate(expectedSource: .mock)) {
            XCTAssertEqual($0 as? ReportError, .invalidID)
        }
        let empty = SleepReport(reportId: "empty", source: .device, reportTimeZone: "UTC")
        XCTAssertThrowsError(try empty.validate(expectedSource: .mock)) {
            XCTAssertEqual($0 as? ReportError, .sourceMismatch(expected: .mock))
        }
        XCTAssertThrowsError(try empty.validate(expectedSource: .device)) {
            XCTAssertEqual($0 as? ReportError, .missingContent)
        }
    }
}
