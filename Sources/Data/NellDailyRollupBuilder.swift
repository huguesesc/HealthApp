import Foundation

extension Calendar {
    /// Keep a local midnight from being encoded as yesterday in UTC.
    /// The coach only needs the calendar date for daily totals and comparisons.
    var reportingDateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    /// Local civil dates, inclusive of the first day and exclusive of the next midnight.
    /// Use the actual end of the last day even when midnight is skipped.
    func reportingRange(days: Int = 1, endingOn date: Date) -> Range<Date>? {
        guard days > 0, let last = dateInterval(of: .day, for: date),
              let first = self.date(byAdding: .day, value: 1 - days, to: last.start),
              first < last.end else { return nil }
        return startOfDay(for: first)..<last.end
    }
}

extension SleepEntry {
    // Older manual logs sometimes stored the submission time in date.
    var reportingDate: Date { wakeTime ?? date }

    var recordedHours: Double? {
        guard let bedtime, let wakeTime else { return nil }
        let seconds = wakeTime.timeIntervalSince(bedtime)
        return seconds.isFinite && seconds > 0 ? seconds / 3600 : nil
    }
}

extension DailyRollup {
    var hasHealthImports: Bool {
        healthStepCount != nil || healthActiveEnergyKcal != nil || healthExerciseMinutes != nil ||
            healthWorkoutCount != nil || healthWorkoutSummary != nil || healthSleepHours != nil || healthRestingHeartRate != nil
    }
}

/// A read-only local day. Raw timestamps can be regrouped after travel, but
/// imported aggregates and narratives only belong to their original day key.
@MainActor
struct NellDailyRollupBuilder {
    let day: Date
    let meals: [Meal]
    let workouts: [WorkoutSession]
    let sleep: SleepEntry?
    let checkIn: DailyCheckIn?
    let stored: DailyRollup?

    init(on date: Date, calendar: Calendar, meals: [Meal], workouts: [WorkoutSession],
         sleeps: [SleepEntry], checkIns: [DailyCheckIn], rollups: [DailyRollup]) {
        let start = calendar.startOfDay(for: date)
        let range = calendar.reportingRange(endingOn: date) ?? (start..<start)
        day = start
        self.meals = meals.filter { range.contains($0.timestamp) }.sorted { $0.timestamp > $1.timestamp }
        self.workouts = workouts.filter { range.contains($0.date) }.sorted { $0.date > $1.date }
        sleep = sleeps.filter { range.contains($0.reportingDate) }.max { $0.reportingDate < $1.reportingDate }
        checkIn = checkIns.filter { range.contains($0.date) }.max { $0.date < $1.date }
        stored = rollups.first { $0.date == start }
    }

    var hasRecords: Bool {
        !meals.isEmpty || !workouts.isEmpty || sleep != nil || checkIn != nil ||
            stored?.hasHealthImports == true || stored?.screenTimeExceeded != nil
    }

    static func recordedCalories(_ meals: [Meal]) -> Int? {
        let values = meals.compactMap(\.calories).filter { $0 >= 0 }
        guard !values.isEmpty else { return nil }
        var sum = 0
        for value in values {
            let (next, overflow) = sum.addingReportingOverflow(value)
            guard !overflow else { return nil }
            sum = next
        }
        return sum
    }

    var snapshot: RollupSnapshot {
        RollupSnapshot(
            date: day, mealsLogged: meals.count, totalCalories: Self.recordedCalories(meals),
            workoutType: workouts.first?.type, sleepQuality: sleep?.perceivedQuality,
            energy: checkIn?.energy, mood: checkIn?.mood,
            healthStepCount: stored?.healthStepCount, healthActiveEnergyKcal: stored?.healthActiveEnergyKcal,
            healthExerciseMinutes: stored?.healthExerciseMinutes, healthWorkoutCount: stored?.healthWorkoutCount,
            healthWorkoutSummary: stored?.healthWorkoutSummary, healthSleepHours: stored?.healthSleepHours,
            healthRestingHeartRate: stored?.healthRestingHeartRate, screenTimeExceeded: stored?.screenTimeExceeded,
            healthImportsMayBeStale: stored?.hasHealthImports == true ? true : nil,
            calorieRecordsCount: meals.filter { ($0.calories ?? -1) >= 0 }.count,
            sleepHours: sleep?.recordedHours
        )
    }

    var currentSummary: String? {
        guard let stored, stored.summaryText != nil else { return nil }
        let values = snapshot
        guard stored.mealsLogged == values.mealsLogged, stored.totalCalories == values.totalCalories,
              stored.workoutCompleted == !workouts.isEmpty, stored.workoutType == values.workoutType,
              stored.sleepQuality == values.sleepQuality, stored.sleepHours == values.sleepHours,
              stored.energy == values.energy, stored.mood == values.mood else { return nil }
        return stored.summaryText
    }

    func rebuild(_ row: DailyRollup) {
        if currentSummary == nil {
            row.invalidateSummary()
        }
        let values = snapshot
        row.mealsLogged = values.mealsLogged
        row.totalCalories = values.totalCalories
        row.workoutCompleted = !workouts.isEmpty
        row.workoutType = values.workoutType
        row.sleepQuality = values.sleepQuality
        row.sleepHours = values.sleepHours
        row.energy = values.energy
        row.mood = values.mood
    }
}
