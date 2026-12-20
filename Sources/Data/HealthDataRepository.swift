import Foundation
import SwiftData

/// The main read/write seam across modules. Views write through this (so an
/// `ActivityEvent` is recorded alongside the data, feeding rewards), and the
/// dashboard / future assistant read cross-module snapshots and trends through it.
///
/// It is a thin value wrapper around a `ModelContext`; construct it per view from
/// `@Environment(\.modelContext)`. Per-module history lists may still use SwiftData's
/// `@Query` for live updates — the repository is the *write* seam and the
/// *cross-module / trend read* seam, not a replacement for simple live queries.
///
/// Queries deliberately fetch-then-filter in Swift rather than using `#Predicate`.
/// Data volumes are tiny (one person) and this avoids the brittle predicate
/// compilation that is a common source of cryptic SwiftData errors.
@MainActor
struct HealthDataRepository {
    let context: ModelContext

    // A throwing pre-save hook lets tests fail after staging without replacing
    // SwiftData's real save on the successful path.
    let beforeWorkoutSave: (@MainActor (ModelContext) throws -> Void)?

    init(context: ModelContext, beforeWorkoutSave: (@MainActor (ModelContext) throws -> Void)? = nil) {
        self.context = context
        self.beforeWorkoutSave = beforeWorkoutSave
    }

    // MARK: - Writes (each also records an ActivityEvent)

    func addMeal(_ meal: Meal) {
        try? addMealChecked(meal)
    }

    /// The manual logging form must not claim success until its write succeeds.
    /// Commit the meal, activity event and its actual day's nutrition summary
    /// together. Restore only records touched by this action on failure.
    func addMealChecked(_ meal: Meal) throws {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: meal.timestamp)
        let priorMeals = try context.fetch(FetchDescriptor<Meal>())
            .filter { calendar.isDate($0.timestamp, inSameDayAs: day) }
        let existing = try context.fetch(FetchDescriptor<DailyRollup>())
            .first { calendar.isDate($0.date, inSameDayAs: day) }
        let rollup = existing ?? DailyRollup(date: day)
        let previous = (rollup.mealsLogged, rollup.totalCalories, rollup.summaryText, rollup.modelUsed)
        let event = ActivityEvent(type: .mealLogged, detail: meal.rawText)
        context.insert(meal)
        context.insert(event)
        if existing == nil { context.insert(rollup) }
        let dayMeals = priorMeals + [meal]
        rollup.mealsLogged = dayMeals.count
        rollup.totalCalories = Self.recordedCalories(dayMeals)
        rollup.summaryText = nil
        rollup.modelUsed = nil

        do {
            try context.save()
        } catch {
            context.delete(event)
            context.delete(meal)
            if existing == nil {
                context.delete(rollup)
            } else {
                rollup.mealsLogged = previous.0
                rollup.totalCalories = previous.1
                rollup.summaryText = previous.2
                rollup.modelUsed = previous.3
            }
            throw error
        }
    }

    func addWorkout(_ session: WorkoutSession) {
        context.insert(session)
        insertEvent(.workoutCompleted, detail: session.type)
        persist()
    }

    /// The caller can distinguish a committed log from a failed save.
    func addWorkoutChecked(_ session: WorkoutSession) throws {
        try insertChecked(session, event: .workoutCompleted, detail: session.type)
    }

    func addSleepChecked(_ entry: SleepEntry) throws {
        try insertChecked(entry, event: .sleepLogged)
    }

    func addCheckInChecked(_ checkIn: DailyCheckIn) throws {
        try insertChecked(checkIn, event: .checkInCompleted)
    }

    private func insertChecked<Record: PersistentModel>(
        _ record: Record, event: ActivityEventType, detail: String? = nil
    ) throws {
        guard !context.hasChanges else { throw NellCheckedWriteError.pendingChanges }
        context.insert(record)
        insertEvent(event, detail: detail)
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    /// Record an event that isn't tied to one of the add* helpers (e.g. a
    /// screen-time override).
    func logEvent(_ type: ActivityEventType, detail: String? = nil) {
        insertEvent(type, detail: detail)
        persist()
    }

    // MARK: - Reads

    func allMeals() -> [Meal] { fetch(sortedBy: \Meal.timestamp) }
    func mealsToday() -> [Meal] { allMeals().filter { isToday($0.timestamp) } }

    func allWorkouts() -> [WorkoutSession] { fetch(sortedBy: \WorkoutSession.date) }
    func workoutsToday() -> [WorkoutSession] { allWorkouts().filter { isToday($0.date) } }

    func latestSleep() -> SleepEntry? { fetch(sortedBy: \SleepEntry.date).first }

    func checkInToday() -> DailyCheckIn? {
        fetch(sortedBy: \DailyCheckIn.date).first { isToday($0.date) }
    }

    func recentEvents(limit: Int = 365) -> [ActivityEvent] {
        Array(fetch(sortedBy: \ActivityEvent.timestamp).prefix(limit))
    }

    func recentRollups(days: Int = 14) -> [DailyRollup] {
        Array(fetch(sortedBy: \DailyRollup.date).prefix(days))
    }

    // MARK: - Daily rollup (cheap history layer)

    func applyHealthImports(_ imports: [HealthKitDailyImport]) {
        guard !imports.isEmpty else { return }
        for imported in imports {
            let day = Calendar.current.startOfDay(for: imported.date)
            let existing = rollup(for: day)
            let rollup = existing ?? DailyRollup(date: day)
            HealthKitImportMerger.apply(imported, to: rollup)
            if existing == nil { context.insert(rollup) }
        }
        persist()
    }

    /// Recompute today's rollup from raw data and upsert it. Cheap; safe to call on
    /// dashboard appearance.
    @discardableResult
    func refreshTodayRollup() -> DailyRollup {
        let today = Calendar.current.startOfDay(for: .now)
        let existing = fetch(sortedBy: \DailyRollup.date)
            .first { Calendar.current.isDate($0.date, inSameDayAs: today) }
        let rollup = existing ?? DailyRollup(date: today)

        let meals = mealsToday()
        rollup.mealsLogged = meals.count
        rollup.totalCalories = Self.recordedCalories(meals)

        let workouts = workoutsToday()
        rollup.workoutCompleted = !workouts.isEmpty
        rollup.workoutType = workouts.first?.type

        if let sleep = latestSleep() {
            rollup.sleepQuality = sleep.perceivedQuality
            rollup.sleepHours = sleepHours(sleep)
        }

        if let checkIn = checkInToday() {
            rollup.energy = checkIn.energy
            rollup.mood = checkIn.mood
        }

        if existing == nil { context.insert(rollup) }
        persist()
        return rollup
    }

    /// Compact, Codable snapshots for the AI assistant's context window.
    func recentRollupSnapshots(days: Int = 14) -> [RollupSnapshot] {
        let calendar = Calendar.current
        let mealsByDay = Dictionary(grouping: allMeals()) { calendar.startOfDay(for: $0.timestamp) }
        return recentRollups(days: days).map { rollup in
            let dayMeals = mealsByDay[calendar.startOfDay(for: rollup.date)] ?? []
            let calorieCount = dayMeals.filter { $0.calories.map { $0 >= 0 } == true }.count
            return RollupSnapshot(
                date: rollup.date,
                mealsLogged: rollup.mealsLogged,
                totalCalories: rollup.totalCalories,
                workoutType: rollup.workoutCompleted ? rollup.workoutType : nil,
                sleepQuality: rollup.sleepQuality,
                energy: rollup.energy,
                mood: rollup.mood,
                healthStepCount: rollup.healthStepCount,
                healthActiveEnergyKcal: rollup.healthActiveEnergyKcal,
                healthExerciseMinutes: rollup.healthExerciseMinutes,
                healthWorkoutCount: rollup.healthWorkoutCount,
                healthWorkoutSummary: rollup.healthWorkoutSummary,
                healthSleepHours: rollup.healthSleepHours,
                healthRestingHeartRate: rollup.healthRestingHeartRate,
                screenTimeExceeded: rollup.screenTimeExceeded,
                calorieRecordsCount: calorieCount
            )
        }
    }

    /// Assemble today's cross-module context for `summarizeDay`. Substantive on
    /// purpose: macros, workout detail, sleep quality, the check-in note and the
    /// streak all go in so the summary has something real to comment on.
    func todayContext() -> DailyContext {
        var checkInValues: [String: Int] = [:]
        var checkInNote: String?
        if let checkIn = checkInToday() {
            if let value = checkIn.energy { checkInValues["energy"] = value }
            if let value = checkIn.mood { checkInValues["mood"] = value }
            if let value = checkIn.hunger { checkInValues["hunger"] = value }
            if let value = checkIn.soreness { checkInValues["soreness"] = value }
            if let value = checkIn.focus { checkInValues["focus"] = value }
            if let value = checkIn.stress { checkInValues["stress"] = value }
            checkInNote = checkIn.note
        }

        let meals = mealsToday()
        let calories = meals.compactMap(\.calories)
        let protein = meals.compactMap(\.proteinGrams)
        let carbs = meals.compactMap(\.carbsGrams)
        let fat = meals.compactMap(\.fatGrams)

        let streak = RewardsEngine().headlineStreak(in: recentEvents())
        let todayRollup = rollup(for: Calendar.current.startOfDay(for: .now))

        return DailyContext(
            date: Calendar.current.startOfDay(for: .now),
            meals: meals.map(mealDescription),
            totalCalories: calories.isEmpty ? nil : calories.reduce(0, +),
            proteinGrams: protein.isEmpty ? nil : protein.reduce(0, +),
            carbsGrams: carbs.isEmpty ? nil : carbs.reduce(0, +),
            fatGrams: fat.isEmpty ? nil : fat.reduce(0, +),
            workoutSummary: workoutsToday().first.map(workoutDescription),
            sleepSummary: latestSleep().map(sleepDescription),
            healthSummary: todayRollup.flatMap(healthDescription),
            checkIn: checkInValues,
            checkInNote: checkInNote,
            streakDays: streak > 0 ? streak : nil,
            screenTimeExceededLimit: nil
        )
    }

    private func mealDescription(_ meal: Meal) -> String {
        var parts: [String] = []
        if let calories = meal.calories { parts.append("~\(calories) kcal") }
        var macros: [String] = []
        if let protein = meal.proteinGrams { macros.append("P \(Int(protein))") }
        if let carbs = meal.carbsGrams { macros.append("C \(Int(carbs))") }
        if let fat = meal.fatGrams { macros.append("F \(Int(fat))") }
        if !macros.isEmpty { parts.append(macros.joined(separator: "/")) }
        return parts.isEmpty ? meal.rawText : "\(meal.rawText) (\(parts.joined(separator: ", ")))"
    }

    private func workoutDescription(_ session: WorkoutSession) -> String {
        var parts = [session.type]
        if !session.sets.isEmpty { parts.append("\(session.sets.count) set(s)") }
        if let effort = session.perceivedEffort { parts.append("effort \(effort)/10") }
        if let minutes = session.durationMinutes { parts.append("\(minutes) min") }
        return parts.joined(separator: ", ")
    }

    private func sleepDescription(_ entry: SleepEntry) -> String {
        var parts: [String] = []
        if let hours = sleepHours(entry) { parts.append(String(format: "%.1f h", hours)) }
        if let quality = entry.perceivedQuality { parts.append("quality \(quality)/5") }
        if let tiredness = entry.tiredness { parts.append("woke tired \(tiredness)/5") }
        return parts.isEmpty ? "logged" : parts.joined(separator: ", ")
    }

    private func healthDescription(_ rollup: DailyRollup) -> String? {
        var parts: [String] = []
        if let steps = rollup.healthStepCount { parts.append("\(steps) steps") }
        if let activeEnergy = rollup.healthActiveEnergyKcal {
            parts.append("\(activeEnergy) active kcal")
        }
        if let exercise = rollup.healthExerciseMinutes {
            parts.append("\(exercise) exercise min")
        }
        if let workouts = rollup.healthWorkoutCount, workouts > 0 {
            let summary = rollup.healthWorkoutSummary ?? "\(workouts) Health workout(s)"
            parts.append(summary)
        }
        if let sleep = rollup.healthSleepHours {
            parts.append(String(format: "%.1f h Health sleep", sleep))
        }
        if let resting = rollup.healthRestingHeartRate {
            parts.append("\(resting) bpm resting HR")
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// Attach an AI-generated summary to today's rollup (upserting it first), and
    /// record which model produced it. Called after `summarizeDay` succeeds.
    func saveTodaySummary(_ result: DailySummaryResult) {
        let rollup = refreshTodayRollup()
        rollup.summaryText = result.text
        rollup.modelUsed = result.modelUsed
        persist()
    }

    // MARK: - Helpers

    private static func recordedCalories(_ meals: [Meal]) -> Int? {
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

    private func insertEvent(_ type: ActivityEventType, detail: String? = nil) {
        context.insert(ActivityEvent(type: type, detail: detail))
    }

    private func persist() {
        try? context.save()
    }

    private func isToday(_ date: Date) -> Bool {
        Calendar.current.isDateInToday(date)
    }

    private func rollup(for day: Date) -> DailyRollup? {
        let normalized = Calendar.current.startOfDay(for: day)
        return fetch(sortedBy: \DailyRollup.date)
            .first { Calendar.current.isDate($0.date, inSameDayAs: normalized) }
    }

    private func sleepHours(_ entry: SleepEntry) -> Double? {
        guard let bedtime = entry.bedtime, let wake = entry.wakeTime else { return nil }
        let seconds = wake.timeIntervalSince(bedtime)
        return seconds > 0 ? seconds / 3600 : nil
    }

    private func fetch<T: PersistentModel>(
        sortedBy keyPath: KeyPath<T, Date>,
        order: SortOrder = .reverse
    ) -> [T] {
        let descriptor = FetchDescriptor<T>(sortBy: [SortDescriptor(keyPath, order: order)])
        return (try? context.fetch(descriptor)) ?? []
    }
}

/// Plain Codable mirror of a `DailyRollup`, used to hand cheap history to the AI
/// layer without leaking SwiftData models into it.
struct RollupSnapshot: Codable, Equatable {
    var date: Date
    var mealsLogged: Int
    var totalCalories: Int?
    var workoutType: String?
    var sleepQuality: Int?
    var energy: Int?
    var mood: Int?
    var healthStepCount: Int?
    var healthActiveEnergyKcal: Int?
    var healthExerciseMinutes: Int?
    var healthWorkoutCount: Int?
    var healthWorkoutSummary: String?
    var healthSleepHours: Double?
    var healthRestingHeartRate: Int?
    var screenTimeExceeded: Bool?
    /// Coverage among logged meals, not coverage of total food intake.
    var calorieRecordsCount: Int? = nil
}
