import Foundation
import SwiftData
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellDailyRollupTests {
    private func calendar(_ zone: String = "Europe/Paris") throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: zone))
        return calendar
    }

    private func midnight(_ calendar: Calendar, month: Int = 3, day: Int = 31) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: 2024, month: month, day: day)))
    }

    @Test func viewingEmptyDayDoesNotWriteOrBorrowEarlierSleep() throws {
        let c = try calendar()
        let date = try midnight(c)
        let container = PersistenceController(inMemory: true).container
        let context = ModelContext(container)
        let repo = HealthDataRepository(context: context, calendar: c)
        let previous = date.addingTimeInterval(-1)
        try repo.addSleepChecked(SleepEntry(date: previous, perceivedQuality: 4))
        let source = repo.dailyRollup(on: date)
        #expect(!source.hasRecords && source.stored == nil)
        #expect(source.snapshot.sleepQuality == nil && source.snapshot.totalCalories == nil)
        #expect(repo.todayContext(asOf: date).sleepSummary == nil)
        #expect(repo.recentRollupSnapshots(days: 1, endingOn: date).isEmpty)
        #expect(!context.hasChanges)
        #expect(try context.fetchCount(FetchDescriptor<DailyRollup>()) == 1)
    }

    @Test func latestCheckInWinsEvenAfterBackfillAndMissingValuesClear() throws {
        let c = try calendar()
        let day = try midnight(c)
        let container = PersistenceController(inMemory: true).container
        let context = ModelContext(container)
        let repo = HealthDataRepository(context: context, calendar: c)
        try repo.addCheckInChecked(DailyCheckIn(date: day, energy: 2, mood: 5))
        let row = try #require(repo.dailyRollup(on: day).stored)
        row.summaryText = "Out of date"
        row.modelUsed = "prior"
        try context.save()
        try repo.addCheckInChecked(DailyCheckIn(date: day.addingTimeInterval(120), mood: 1, note: "Newest"))
        #expect(row.energy == nil && row.mood == 1)
        #expect(row.summaryText == nil && row.modelUsed == nil)
        try repo.addCheckInChecked(DailyCheckIn(date: day.addingTimeInterval(60), energy: 3))
        #expect(row.energy == nil && row.mood == 1)
        #expect(repo.todayContext(asOf: day.addingTimeInterval(180)).checkInNote == "Newest")
        #expect(try context.fetchCount(FetchDescriptor<DailyRollup>()) == 1)
    }

    @Test func sleepUsesWakeDayEvenForLegacySubmissionDatesAndDST() throws {
        let c = try calendar()
        let day = try midnight(c)
        let range = try #require(c.reportingRange(endingOn: day))
        #expect(range.upperBound.timeIntervalSince(day) == 23 * 3600)
        let fall = try midnight(c, month: 10, day: 27)
        let autumn = try #require(c.reportingRange(endingOn: fall))
        #expect(autumn.upperBound.timeIntervalSince(fall) == 25 * 3600)
        let container = PersistenceController(inMemory: true).container
        let context = ModelContext(container)
        let repo = HealthDataRepository(context: context, calendar: c)
        let wake = day.addingTimeInterval(6 * 3600)
        let draft = NellSleepDraft(bedtime: day.addingTimeInterval(-3600), wakeTime: wake, quality: 4)
        let entry = try draft.record(now: range.upperBound)
        #expect(entry.date == wake)
        try repo.addSleepChecked(entry)
        #expect(repo.dailyRollup(on: day).snapshot.sleepHours == 7)
        #expect(repo.dailyRollup(on: day.addingTimeInterval(-1)).sleep == nil)
        let legacy = SleepEntry(date: range.upperBound, bedtime: day, wakeTime: wake.addingTimeInterval(3600))
        context.insert(legacy)
        try context.save()
        #expect(repo.dailyRollup(on: day).sleep?.date == range.upperBound)
        #expect(repo.dailyRollup(on: range.upperBound).sleep == nil)
        let rating = try NellSleepDraft(ratingDate: wake.addingTimeInterval(7200), quality: 2)
            .record(now: range.upperBound)
        try repo.addSleepChecked(rating)
        let row = try #require(repo.dailyRollup(on: day).stored)
        #expect(row.sleepQuality == 2 && row.sleepHours == nil)
    }

    @Test func sparseWeekIncludesFirstMidnightAndExcludesBothNeighbors() throws {
        let c = try calendar()
        let end = try midnight(c, month: 4, day: 1)
        let first = try midnight(c, day: 26)
        let next = try midnight(c, month: 4, day: 2)
        let container = PersistenceController(inMemory: true).container
        let context = ModelContext(container)
        let repo = HealthDataRepository(context: context, calendar: c)
        for date in [first.addingTimeInterval(-1), first, next] {
            let meal = Meal(timestamp: date, rawText: "Meal")
            meal.calories = date == first ? 0 : 100
            try repo.addMealChecked(meal)
        }
        try repo.addWorkoutChecked(WorkoutSession(date: next.addingTimeInterval(-1), type: "Walk"))
        let history = repo.recentRollupSnapshots(days: 7, endingOn: end)
        #expect(history.map(\.date) == [end, first])
        #expect(c.reportingDateFormatter.string(from: first) == "2024-03-26")
        #expect(history.first?.workoutType == "Walk")
        #expect(history.last?.totalCalories == 0 && history.last?.calorieRecordsCount == 1)
        #expect(repo.recentRollups(days: 7, endingOn: end).map(\.date) == [end, first])
        #expect(repo.recentRollupSnapshots(days: 0, endingOn: end).isEmpty)
        #expect(repo.recentEvents().allSatisfy { $0.timestamp > next })
    }

    @Test func travelRegroupsRawMealsWithoutMovingImportedTotals() throws {
        let paris = try calendar()
        let utc = try calendar("UTC")
        let day = try midnight(paris)
        let container = PersistenceController(inMemory: true).container
        let context = ModelContext(container)
        let local = HealthDataRepository(context: context, calendar: paris)
        try local.addMealChecked(Meal(timestamp: day, rawText: "Midnight snack"))
        let row = try #require(local.dailyRollup(on: day).stored)
        try local.applyHealthImports([HealthKitDailyImport(date: day, stepCount: 100, calendar: paris)])
        #expect(row.healthStepCount == 100)
        let away = HealthDataRepository(context: context, calendar: utc)
        let history = away.recentRollupSnapshots(days: 1, endingOn: day)
        #expect(history.count == 1 && history.first?.date == utc.startOfDay(for: day))
        #expect(history.first?.mealsLogged == 1 && history.first?.healthStepCount == nil)
        #expect(away.recentRollupSnapshots(days: 1, endingOn: day.addingTimeInterval(3600)).isEmpty)
        #expect(local.dailyRollup(on: day).snapshot.healthStepCount == 100)
    }

    @Test func rebuildClearsStaleFieldsAndChangedImportsInvalidateNarrative() throws {
        let c = try calendar()
        let day = try midnight(c)
        let row = DailyRollup(date: day, sleepHours: 9, sleepQuality: 4, energy: 1,
                              healthStepCount: 123, summaryText: "Old", modelUsed: "Old")
        let source = NellDailyRollupBuilder(on: day, calendar: c, meals: [], workouts: [],
                                            sleeps: [], checkIns: [], rollups: [row])
        #expect(source.currentSummary == nil)
        source.rebuild(row)
        #expect(row.sleepHours == nil && row.sleepQuality == nil && row.energy == nil)
        #expect(row.healthStepCount == 123 && row.summaryText == nil && row.modelUsed == nil)
        row.summaryText = "Current"
        row.modelUsed = "Model"
        HealthKitImportMerger.apply(HealthKitDailyImport(date: day, stepCount: 123), to: row)
        #expect(row.summaryText == "Current")
        HealthKitImportMerger.apply(HealthKitDailyImport(date: day, stepCount: 124), to: row)
        #expect(row.summaryText == nil && row.modelUsed == nil)
    }

    @Test func staleSummaryCannotOverwriteLaterLogsOrCrossMidnight() throws {
        let c = try calendar()
        let date = try midnight(c)
        let next = try midnight(c, month: 4, day: 1)
        let container = PersistenceController(inMemory: true).container
        let context = ModelContext(container)
        let repo = HealthDataRepository(context: context, calendar: c)
        let original = repo.todayContext(asOf: date)
        try repo.addCheckInChecked(DailyCheckIn(date: date, mood: 3))
        let result = DailySummaryResult(text: "Generated", modelUsed: "Model")
        repo.saveTodaySummary(result, for: original, asOf: date)
        #expect(repo.dailyRollup(on: date).currentSummary == nil)
        let current = repo.todayContext(asOf: date)
        repo.saveTodaySummary(result, for: current, asOf: next)
        #expect(repo.dailyRollup(on: next).stored == nil)
        repo.saveTodaySummary(result, for: current, asOf: date)
        #expect(repo.dailyRollup(on: date).currentSummary == result.text)
    }

    @Test func loggingStreakCountsActionsOncePerLocalDateAcrossDST() throws {
        let c = try calendar()
        let now = try midnight(c, month: 4, day: 1)
        let events = [now, now, try midnight(c), try midnight(c, day: 30)].map {
            ActivityEvent(timestamp: $0, type: .mealLogged)
        }
        #expect(RewardsEngine().headlineStreak(in: events, asOf: now, calendar: c) == 3)
    }
}
