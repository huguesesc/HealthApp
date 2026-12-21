import Foundation
import SwiftData

/// Keep the original values on the very instances held by views. A fresh fetch
/// can return the same mutated object, and editor drafts normalize stored values.
@MainActor
final class CheckedWriteRollback {
    private var detachments: [() -> Void] = []
    private var restorations: [() -> Void] = []

    func capture<Model: PersistentModel, Value: Equatable>(
        _ model: Model, _ fields: ReferenceWritableKeyPath<Model, Value>...
    ) {
        for field in fields {
            let original = model[keyPath: field]
            restorations.append {
                if model[keyPath: field] != original {
                    model[keyPath: field] = original
                }
            }
        }
    }

    /// Retain the original children across deletion and restore both ends of
    /// the relationship, including removing any newly inserted children.
    func captureChildren<Parent: PersistentModel, Child: PersistentModel>(
        _ parent: Parent, _ children: ReferenceWritableKeyPath<Parent, [Child]>,
        inverse: ReferenceWritableKeyPath<Child, Parent?>
    ) {
        let original = parent[keyPath: children]
        // Unlink new rows while they are still valid. SwiftData can invalidate
        // their backing data as soon as the insertion is rolled back.
        detachments.append {
            for child in parent[keyPath: children] where !original.contains(where: { $0 === child }) {
                child[keyPath: inverse] = nil
            }
        }
        for child in original {
            capture(child, inverse)
        }
        restorations.append {
            if !parent[keyPath: children].elementsEqual(original, by: { $0 === $1 }) {
                parent[keyPath: children] = original
            }
        }
    }

    fileprivate func detachInsertedChildren() {
        for detach in detachments.reversed() { detach() }
    }

    fileprivate func restore() {
        for restore in restorations.reversed() { restore() }
    }
}

/// The main read/write seam across modules. Views write through this (so an
/// `ActivityEvent` is recorded alongside the data, feeding rewards), and the
/// dashboard / future assistant read cross-module snapshots and trends through it.
///
/// It is a thin value wrapper around a `ModelContext`; construct it per view from
/// `@Environment(\.modelContext)`. Per-module history lists may still use SwiftData's
/// `@Query` for live updates — the repository is the *write* seam and the
/// *cross-module / trend read* seam, not a replacement for simple live queries.
///
/// Calendar-bound reads use half-open date predicates to limit the source rows.
@MainActor
struct HealthDataRepository {
    let context: ModelContext
    let calendar: Calendar

    // A throwing pre-save hook lets tests fail after staging without replacing
    // SwiftData's real save on the successful path.
    let beforeCheckedSave: (@MainActor (ModelContext) throws -> Void)?

    init(context: ModelContext, calendar: Calendar = .autoupdatingCurrent,
         beforeCheckedSave: (@MainActor (ModelContext) throws -> Void)? = nil) {
        self.context = context
        self.calendar = calendar
        self.beforeCheckedSave = beforeCheckedSave
    }

    // MARK: - Writes (each also records an ActivityEvent)

    // Never suspend between checking the shared context and saving. SwiftData
    // saves and rolls back the entire context, including unrelated changes.
    func checkedWrite<T>(_ stage: (CheckedWriteRollback) throws -> T) throws -> T {
        guard !context.hasChanges else { throw NellCheckedWriteError.pendingChanges }
        let rollback = CheckedWriteRollback()
        let autosave = context.autosaveEnabled
        context.autosaveEnabled = false
        defer { context.autosaveEnabled = autosave }
        do {
            let result = try stage(rollback)
            // Coalesce pending edits for the hook, even for update-only writes.
            context.processPendingChanges()
            try beforeCheckedSave?(context)
            try context.save()
            return result
        } catch {
            rollback.detachInsertedChildren()
            // Reinstate deleted children before repairing live references.
            // On iOS 18 registered objects can still expose staged values.
            context.rollback()
            rollback.restore()
            // Restoring via model setters can itself mark the context dirty.
            if context.hasChanges { context.rollback() }
            throw error
        }
    }

    func addMealChecked(_ meal: Meal) throws {
        try checkedWrite { rollback in
            guard meal.modelContext == nil, !meal.rawText.trimmed.isEmpty,
                  NellMealRepeatDraft.validNutrition(calories: meal.calories,
                      grams: [meal.proteinGrams, meal.carbsGrams, meal.fatGrams]) else {
                throw NellDraftError("Review the meal description and nutrition values.")
            }
            guard let range = calendar.reportingRange(endingOn: meal.timestamp) else {
                throw NellDraftError("Review the meal date.")
            }
            let meals = try self.meals(in: range) + [meal]
            let rollup = try stageRollup(on: meal.timestamp, rollback: rollback)
            rollup.mealsLogged = meals.count
            rollup.totalCalories = NellDailyRollupBuilder.recordedCalories(meals)
            context.insert(meal)
            try insertLoggingEvent(.mealLogged, detail: meal.rawText, rollback: rollback)
        }
    }

    func addWorkoutChecked(_ session: WorkoutSession) throws {
        try checkedWrite { rollback in
            let proposal = WorkoutProposal(type: session.type, perceivedEffort: session.perceivedEffort,
                durationMinutes: session.durationMinutes, sets: session.sets.map {
                    WorkoutSetProposal(exercise: $0.exerciseName, reps: $0.reps, weightKilograms: $0.weightKilograms)
                })
            guard session.modelContext == nil, NellCoachProposalValidation.workout(proposal) else {
                throw NellDraftError("Review the workout type, duration, effort and sets.")
            }
            try stageWorkoutRollup(for: session, rollback: rollback)
            context.insert(session)
            try insertLoggingEvent(.workoutCompleted, detail: session.type, rollback: rollback)
        }
    }

    func addSleepChecked(_ entry: SleepEntry) throws {
        try checkedWrite { rollback in
            try NellSleepDraft.validate(entry, calendar: calendar)
            guard let range = calendar.reportingRange(endingOn: entry.reportingDate) else {
                throw NellDraftError("Review the sleep date.")
            }
            let rollup = try stageRollup(on: entry.reportingDate, rollback: rollback)
            let latest = try sleeps(in: range).filter { $0.reportingDate > entry.reportingDate }
                .max { $0.reportingDate < $1.reportingDate } ?? entry
            rollup.sleepQuality = latest.perceivedQuality
            rollup.sleepHours = latest.recordedHours
            context.insert(entry)
            try insertLoggingEvent(.sleepLogged, rollback: rollback)
        }
    }

    func addCheckInChecked(_ checkIn: DailyCheckIn) throws {
        try checkedWrite { rollback in
            try NellCheckInDraft.validate(checkIn)
            guard let range = calendar.reportingRange(endingOn: checkIn.date) else {
                throw NellDraftError("Review the check-in date.")
            }
            let rollup = try stageRollup(on: checkIn.date, rollback: rollback)
            let latest = try checkIns(in: range).first { $0.date > checkIn.date } ?? checkIn
            rollup.energy = latest.energy
            rollup.mood = latest.mood
            context.insert(checkIn)
            try insertLoggingEvent(.checkInCompleted, rollback: rollback)
        }
    }

    // Only invalidate the day's narrative and the fields owned by this write.
    func stageRollup(on date: Date, rollback: CheckedWriteRollback) throws -> DailyRollup {
        let day = calendar.startOfDay(for: date)
        let existing = try context.fetch(FetchDescriptor<DailyRollup>(
            predicate: #Predicate { $0.date == day })).first
        let rollup = existing ?? DailyRollup(date: day)
        if let existing {
            rollback.capture(existing, \.summaryText, \.modelUsed, \.workoutType)
            rollback.capture(existing, \.mealsLogged)
            rollback.capture(existing, \.totalCalories, \.sleepQuality, \.energy, \.mood)
            rollback.capture(existing, \.sleepHours)
            rollback.capture(existing, \.workoutCompleted)
        } else {
            context.insert(rollup)
        }
        rollup.invalidateSummary()
        return rollup
    }

    /// Record an event that isn't tied to one of the add* helpers (e.g. a
    /// screen-time override).
    func logEvent(_ type: ActivityEventType, detail: String? = nil) {
        context.insert(ActivityEvent(type: type, detail: detail))
        persist()
    }

    // MARK: - Reads

    func allMeals() -> [Meal] { fetch(sortedBy: \Meal.timestamp) }
    func allWorkouts() -> [WorkoutSession] { fetch(sortedBy: \WorkoutSession.date) }

    func mealsToday() -> [Meal] {
        guard let range = calendar.reportingRange(endingOn: .now) else { return [] }
        return (try? meals(in: range)) ?? []
    }

    func workoutsToday() -> [WorkoutSession] {
        guard let range = calendar.reportingRange(endingOn: .now) else { return [] }
        return (try? workouts(in: range)) ?? []
    }

    func checkInToday() -> DailyCheckIn? {
        guard let range = calendar.reportingRange(endingOn: .now) else { return nil }
        return try? checkIns(in: range).first
    }

    func recentEvents(limit: Int = 365) -> [ActivityEvent] {
        Array(fetch(sortedBy: \ActivityEvent.timestamp).prefix(limit))
    }

    /// Live stored rows for cache maintenance. Reporting uses rebuilt snapshots below.
    func recentRollups(days: Int = 14, endingOn date: Date = .now) -> [DailyRollup] {
        guard let range = calendar.reportingRange(days: days, endingOn: date) else { return [] }
        let start = range.lowerBound, end = range.upperBound
        let query = FetchDescriptor<DailyRollup>(
            predicate: #Predicate { $0.date >= start && $0.date < end },
            sortBy: [SortDescriptor(\DailyRollup.date, order: .reverse)])
        return ((try? context.fetch(query)) ?? []).filter { calendar.startOfDay(for: $0.date) == $0.date }
    }

    // MARK: - Daily rollup (cheap history layer)

    func applyHealthImports(_ imports: [HealthKitDailyImport]) throws {
        guard !imports.isEmpty else { return }
        try checkedWrite { rollback in
            for imported in imports {
                // Keep the absolute midnight chosen by the query calendar, even
                // if the device time zone changed while HealthKit was reading.
                let day = imported.date
                if imported.hasRollupValues {
                    let existing = try context.fetch(FetchDescriptor<DailyRollup>(
                        predicate: #Predicate { $0.date == day })).first
                    let row = existing ?? DailyRollup(date: day)
                    if let existing { captureHealthFields(existing, rollback: rollback) }
                    HealthKitImportMerger.apply(imported, to: row)
                    if existing == nil { context.insert(row) }
                }
                if imported.weightKilograms != nil || imported.heightCentimeters != nil {
                    let source = BodyMetricSource.healthKit.rawValue
                    let existing = try context.fetch(FetchDescriptor<BodyMetricEntry>(
                        predicate: #Predicate { $0.timestamp == day && $0.sourceRaw == source })).first
                    let entry = existing ?? BodyMetricEntry(timestamp: day, source: .healthKit)
                    if let existing { rollback.capture(existing, \.weightKilograms, \.heightCentimeters) }
                    if let weight = imported.weightKilograms, entry.weightKilograms != weight {
                        entry.weightKilograms = weight
                    }
                    if let height = imported.heightCentimeters, entry.heightCentimeters != height {
                        entry.heightCentimeters = height
                    }
                    if existing == nil { context.insert(entry) }
                }
            }
        }
    }

    /// Explicit local removal only. Do not delete shared rollups, manual
    /// measurements, sessions, events, or any records in the Health store.
    func removeHealthImports() throws {
        try checkedWrite { rollback in
            for row in try context.fetch(FetchDescriptor<DailyRollup>()) where row.hasHealthImports {
                captureHealthFields(row, rollback: rollback)
                row.healthStepCount = nil
                row.healthActiveEnergyKcal = nil
                row.healthExerciseMinutes = nil
                row.healthRestingHeartRate = nil
                row.healthSleepHours = nil
                row.healthWorkoutCount = nil
                row.healthWorkoutSummary = nil
                row.invalidateSummary()
            }
            let source = BodyMetricSource.healthKit.rawValue
            for entry in try context.fetch(FetchDescriptor<BodyMetricEntry>(
                predicate: #Predicate { $0.sourceRaw == source })) {
                context.delete(entry)
            }
        }
    }

    private func captureHealthFields(_ row: DailyRollup, rollback: CheckedWriteRollback) {
        rollback.capture(row, \.healthStepCount, \.healthActiveEnergyKcal, \.healthExerciseMinutes,
                         \.healthWorkoutCount, \.healthRestingHeartRate)
        rollback.capture(row, \.healthSleepHours)
        rollback.capture(row, \.healthWorkoutSummary, \.summaryText, \.modelUsed)
    }

    private func meals(in range: Range<Date>) throws -> [Meal] {
        let start = range.lowerBound, end = range.upperBound
        return try context.fetch(FetchDescriptor<Meal>(
            predicate: #Predicate { $0.timestamp >= start && $0.timestamp < end },
            sortBy: [SortDescriptor(\Meal.timestamp, order: .reverse)]))
    }

    func workouts(in range: Range<Date>) throws -> [WorkoutSession] {
        let start = range.lowerBound, end = range.upperBound
        return try context.fetch(FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.date >= start && $0.date < end },
            sortBy: [SortDescriptor(\WorkoutSession.date, order: .reverse)]))
    }

    private func checkIns(in range: Range<Date>) throws -> [DailyCheckIn] {
        let start = range.lowerBound, end = range.upperBound
        return try context.fetch(FetchDescriptor<DailyCheckIn>(
            predicate: #Predicate { $0.date >= start && $0.date < end },
            sortBy: [SortDescriptor(\DailyCheckIn.date, order: .reverse)]))
    }

    private func sleeps(in range: Range<Date>) throws -> [SleepEntry] {
        let start = range.lowerBound, end = range.upperBound
        return try context.fetch(FetchDescriptor<SleepEntry>(predicate: #Predicate {
            ($0.wakeTime ?? $0.date) >= start && ($0.wakeTime ?? $0.date) < end
        }))
    }

    func dailyRollup(on date: Date) -> NellDailyRollupBuilder {
        let range = calendar.reportingRange(endingOn: date) ?? (date..<date)
        return NellDailyRollupBuilder(on: date, calendar: calendar,
            meals: (try? meals(in: range)) ?? [], workouts: (try? workouts(in: range)) ?? [],
            sleeps: (try? sleeps(in: range)) ?? [], checkIns: (try? checkIns(in: range)) ?? [],
            rollups: recentRollups(days: 1, endingOn: date))
    }

    /// Explicit cache maintenance. Reading a day never creates a row.
    @discardableResult
    func refreshTodayRollup(asOf date: Date = .now) -> DailyRollup {
        let source = dailyRollup(on: date)
        let row = source.stored ?? DailyRollup(date: source.day)
        source.rebuild(row)
        if source.stored == nil { context.insert(row) }
        persist()
        return row
    }

    /// Re-bucket source timestamps in the requested zone, including days that
    /// don't have a cache row there. Empty days never extend the window.
    func recentRollupSnapshots(days: Int = 14, endingOn date: Date = .now) -> [RollupSnapshot] {
        guard let range = calendar.reportingRange(days: days, endingOn: date) else { return [] }
        let meals = (try? self.meals(in: range)) ?? []
        let workouts = (try? self.workouts(in: range)) ?? []
        let checkIns = (try? self.checkIns(in: range)) ?? []
        let sleeps = (try? self.sleeps(in: range)) ?? []
        let stored = recentRollups(days: days, endingOn: date)
        var dates = meals.map(\.timestamp)
        dates.append(contentsOf: workouts.map(\.date))
        dates.append(contentsOf: sleeps.map(\.reportingDate))
        dates.append(contentsOf: checkIns.map(\.date))
        dates.append(contentsOf: stored.map(\.date))
        return Set(dates.map { calendar.startOfDay(for: $0) }).sorted(by: >).compactMap { day in
            let source = NellDailyRollupBuilder(on: day, calendar: calendar, meals: meals,
                workouts: workouts, sleeps: sleeps, checkIns: checkIns, rollups: stored)
            return source.hasRecords ? source.snapshot : nil
        }
    }

    /// Assemble today's cross-module context for `summarizeDay`. Substantive on
    /// purpose: macros, workout detail, sleep quality, the check-in note and the
    /// streak all go in so the summary has something real to comment on.
    func todayContext(asOf date: Date = .now) -> DailyContext {
        let source = dailyRollup(on: date)
        var checkInValues: [String: Int] = [:]
        var checkInNote: String?
        if let checkIn = source.checkIn {
            if let value = checkIn.energy { checkInValues["energy"] = value }
            if let value = checkIn.mood { checkInValues["mood"] = value }
            if let value = checkIn.hunger { checkInValues["hunger"] = value }
            if let value = checkIn.soreness { checkInValues["soreness"] = value }
            if let value = checkIn.focus { checkInValues["focus"] = value }
            if let value = checkIn.stress { checkInValues["stress"] = value }
            checkInNote = checkIn.note
        }

        let meals = source.meals
        let nutrition = NellNutritionDay(date: source.day, samples: meals.map { NellNutritionSample(meal: $0) })
        let streak = RewardsEngine().headlineStreak(in: fetch(sortedBy: \ActivityEvent.timestamp),
                                                     asOf: date, calendar: calendar)
        return DailyContext(
            date: source.day,
            meals: meals.map(mealDescription),
            totalCalories: NellDailyRollupBuilder.recordedCalories(meals),
            proteinGrams: nutrition.protein.total,
            carbsGrams: nutrition.carbs.total,
            fatGrams: nutrition.fat.total,
            workoutSummary: source.workouts.isEmpty ? nil : source.workouts.map(workoutDescription).joined(separator: " · "),
            sleepSummary: source.sleep.map(sleepDescription),
            healthSummary: source.stored.flatMap(healthDescription),
            checkIn: checkInValues,
            checkInNote: checkInNote,
            streakDays: streak > 0 ? streak : nil,
            screenTimeExceededLimit: nil
        )
    }

    private func mealDescription(_ meal: Meal) -> String {
        var parts: [String] = []
        if let calories = meal.calories, calories >= 0 {
            parts.append(NellMeasurementFormat.value(Double(calories), unit: "kcal"))
        }
        if let macros = NellNutritionMetric.macros(protein: meal.proteinGrams,
            carbs: meal.carbsGrams, fat: meal.fatGrams) {
            parts.append(macros)
        }
        return parts.isEmpty ? meal.rawText : "\(meal.rawText) (\(parts.joined(separator: ", ")))"
    }

    private func workoutDescription(_ session: WorkoutSession) -> String {
        var parts = [session.type]
        let summary = NellWorkoutSummary([session])
        if !session.sets.isEmpty { parts.append(summary.sets.breakdown) }
        if let effort = NellWorkoutSummary.effort(session) { parts.append("effort \(effort)/10") }
        if let minutes = summary.duration { parts.append("\(minutes) min") }
        return parts.joined(separator: ", ")
    }

    private func sleepDescription(_ entry: SleepEntry) -> String {
        var parts: [String] = []
        if let hours = entry.recordedHours { parts.append(String(format: "%.1f h", hours)) }
        if let quality = entry.perceivedQuality { parts.append("quality \(quality)/5") }
        if let naps = entry.napMinutes { parts.append("naps \(naps) min") }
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
        guard !parts.isEmpty else { return nil }
        return "Apple Health saved copy (may be stale, workouts may overlap manual logs) · " + parts.joined(separator: ", ")
    }

    /// Attach an AI-generated summary to today's rollup (upserting it first), and
    /// record which model produced it. Called after `summarizeDay` succeeds.
    func saveTodaySummary(_ result: DailySummaryResult, for original: DailyContext, asOf now: Date = .now) {
        // A log may have changed, or midnight passed, during the provider call.
        guard original == todayContext(asOf: now) else { return }
        let source = dailyRollup(on: now)
        let row = source.stored ?? DailyRollup(date: source.day)
        source.rebuild(row)
        row.summaryText = result.text
        row.modelUsed = result.modelUsed
        if source.stored == nil { context.insert(row) }
        persist()
    }

    // MARK: - Helpers

    /// Backfilled records count toward the logging streak on the submission
    /// day. Preserve that day's narrative if its streak hasn't changed.
    private func insertLoggingEvent(_ type: ActivityEventType, detail: String? = nil,
                                    rollback: CheckedWriteRollback) throws {
        let event = ActivityEvent(type: type, detail: detail)
        let now = event.timestamp
        let today = calendar.startOfDay(for: now)
        if let row = try context.fetch(FetchDescriptor<DailyRollup>(
            predicate: #Predicate { $0.date == today })).first, row.summaryText != nil {
            let history = try context.fetch(FetchDescriptor<ActivityEvent>())
            let rewards = RewardsEngine()
            let prior = rewards.headlineStreak(in: history, asOf: now, calendar: calendar)
            if rewards.headlineStreak(in: history + [event], asOf: now, calendar: calendar) != prior {
                rollback.capture(row, \.summaryText, \.modelUsed)
                row.invalidateSummary()
            }
        }
        context.insert(event)
    }

    private func persist() {
        try? context.save()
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
    var healthImportsMayBeStale: Bool? = nil
    /// Coverage among logged meals, not coverage of total food intake.
    var calorieRecordsCount: Int? = nil
    var sleepHours: Double? = nil
}
