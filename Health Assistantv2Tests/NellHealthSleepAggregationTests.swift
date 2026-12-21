import Foundation
import Testing
@testable import Health_Assistantv2

struct NellHealthSleepAggregationTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private let midnight = Date(timeIntervalSince1970: 86_400)

    private func interval(_ startHour: Double, _ endHour: Double) -> DateInterval {
        DateInterval(start: midnight.addingTimeInterval(startHour * 3600),
                     end: midnight.addingTimeInterval(endHour * 3600))
    }

    @Test func duplicateDevicesNestedAndChainedStagesCountOnceRegardlessOfOrder() {
        let night = [interval(-2, 1), interval(-2, 1), interval(-1, 0), interval(0, 3),
                     interval(4, 6), interval(2, 4), interval(13, 13.5)]
        let result = HealthSleepAggregation.hours(night, calendar: calendar)
        #expect(result == [midnight: 8.5])
        #expect(HealthSleepAggregation.hours(Array(night.reversed()), calendar: calendar) == result)
    }

    @Test func overlappingDevicesAreMergedBeforeAssigningWakeDay() {
        let samples = [interval(-4, -2), interval(-3, 5), interval(-1, 6), interval(22, 30)]
        let totals = HealthSleepAggregation.hours(samples, calendar: calendar)
        #expect(totals == [midnight: 10, midnight.addingTimeInterval(86_400): 8])
    }

    @Test func gapsAreExcludedAndZeroDurationDoesNotCreateARecord() {
        let samples = [interval(-1, 0), interval(2, 4), interval(5, 5), interval(6, 9)]
        #expect(HealthSleepAggregation.hours(samples, calendar: calendar) == [midnight: 6])
        #expect(HealthSleepAggregation.hours([interval(1, 1)], calendar: calendar).isEmpty)
        #expect(HealthSleepAggregation.hours([], calendar: calendar).isEmpty)
    }

    @Test func firstDayKeepsPreviousEveningStagesButExcludesEarlierWakesAndFutureSleep() {
        var batch = HealthSyncBatch(asOf: midnight.addingTimeInterval(12 * 3600))
        batch.merge(.asleep([interval(-12, -10), interval(-2, -1), interval(-1, 6), interval(11, 13)]),
                    for: .sleep, from: midnight, calendar: calendar)
        #expect(batch.imports.count == 1)
        #expect(batch.imports.first?.date == midnight && batch.imports.first?.sleepHours == 8)
        #expect(batch.receipt.outcomes[.sleep] == .records)
    }

    @Test func springForwardUsesElapsedTime() throws {
        var paris = calendar
        paris.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
        let day = try #require(paris.date(from: DateComponents(year: 2024, month: 3, day: 31)))
        let wake = try #require(paris.date(bySettingHour: 7, minute: 0, second: 0, of: day))
        let night = DateInterval(start: day.addingTimeInterval(-3600), end: wake)
        #expect(HealthSleepAggregation.hours([night, night], calendar: paris) == [day: 7])
    }
}
