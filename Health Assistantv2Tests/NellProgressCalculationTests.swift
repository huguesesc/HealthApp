import Foundation
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellProgressCalculationTests {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        c.timeZone = TimeZone(identifier: "Europe/Paris")!
        return c
    }

    private func set(_ reps: Int, _ weight: Double?, _ individual: Bool?) -> ExerciseSet {
        let row = ExerciseSet(exerciseName: "Custom press", reps: reps, weightKilograms: weight)
        row.individuallyRecorded = individual
        return row
    }

    @Test func mondayMidnightBelongsOnlyToNewWeekAcrossDST() throws {
        let start = try #require(calendar.date(from: DateComponents(year: 2024, month: 4, day: 1)))
        let next = try #require(calendar.date(byAdding: .day, value: 7, to: start))
        let previous = try #require(calendar.date(byAdding: .day, value: -7, to: start))
        let sessions = [previous, start.addingTimeInterval(-1), start, next].map {
            WorkoutSession(date: $0, type: "Walk")
        }
        let current = NellProgressCalculation.week(sessions, containing: start, calendar: calendar)
        let prior = NellProgressCalculation.week(sessions, containing: start, calendar: calendar, previous: true)
        #expect(current.map(\.date) == [start])
        #expect(prior.map(\.date) == [previous, start.addingTimeInterval(-1)])
        let days = NellProgressCalculation.lastSeven(sessions, endingOn: start, calendar: calendar)
        let first = try #require(calendar.date(byAdding: .day, value: -6, to: start))
        #expect(days.first?.date == first && days.last?.date == start)
        #expect(days.map(\.count) == [0, 0, 0, 0, 0, 1, 1])
    }

    @Test func reconstructedOnlyHasNoPerformanceVolumeOrDuration() {
        let summary = NellWorkoutSummary([WorkoutSession(type: "Plan", sets: [set(10, 65, false)])])
        #expect(summary.sets.included == 0 && summary.sets.reconstructed == 1)
        #expect(summary.sets.volume == nil && summary.sets.weightedCount == 0)
        #expect(summary.duration == nil && summary.timedCount == 0)
    }

    @Test func individualAndLegacyContributeWithExplicitCoverage() {
        let summary = NellWorkoutSummary([
            WorkoutSession(type: "Mixed", durationMinutes: 12, sets: [
                set(5, 1.5, true), set(3, 10, nil), set(6, nil, nil), set(20, 200, false)
            ]),
            WorkoutSession(type: "Walk")
        ])
        #expect(summary.sets.individual == 1 && summary.sets.legacy == 2)
        #expect(summary.sets.reconstructed == 1 && summary.sets.included == 3)
        #expect(summary.sets.volume == 37.5 && summary.sets.weightedCount == 2)
        #expect(summary.duration == 12 && summary.timedCount == 1 && summary.count == 2)
    }

    @Test func invalidHistoricalValuesCannotPoisonTotalsOrCreateZeros() {
        let invalid = WorkoutSession(type: "Legacy", durationMinutes: -1, sets: [
            set(10, .nan, true), set(2, .infinity, nil), set(2, -4, true),
            set(-4, 10, nil), set(Int.max, .greatestFiniteMagnitude, true)
        ])
        let missing = NellWorkoutSummary([invalid, WorkoutSession(type: "Run", durationMinutes: Int.max)])
        #expect(missing.duration == nil && missing.sets.volume == nil)
        let zero = WorkoutSession(type: "Test", durationMinutes: 0, sets: [set(5, 0, true)])
        let partial = NellWorkoutSummary([invalid, zero])
        #expect(partial.duration == 0 && partial.timedCount == 1)
        #expect(partial.sets.volume == 0 && partial.sets.weightedCount == 1)
    }
}
