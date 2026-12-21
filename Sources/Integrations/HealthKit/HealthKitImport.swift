import Foundation

enum HealthMetric: String, CaseIterable, Sendable {
    case steps = "Steps"
    case activeEnergy = "Active energy"
    case exercise = "Exercise"
    case restingHeartRate = "Resting heart rate"
    case sleep = "Sleep"
    case workouts = "Workouts"
    case weight = "Weight"
    case height = "Height"
}

/// Empty reads are deliberately ambiguous. Only an explicit query error can
/// establish that a type is unavailable or unreadable.
enum HealthReadOutcome: Equatable, Sendable {
    case records, empty, unreadable, unavailable, failed
}

/// Compact per-day aggregates. Body measurements go to HealthKit-sourced
/// measurement rows, never into manual measurements or the user's profile.
struct HealthKitDailyImport: Codable, Equatable, Sendable {
    var date: Date
    var stepCount: Int?
    var activeEnergyKcal: Int?
    var exerciseMinutes: Int?
    var workoutCount: Int?
    var workoutSummary: String?
    var sleepHours: Double?
    var restingHeartRate: Int?
    var weightKilograms: Double?
    var heightCentimeters: Double?

    init(
        date: Date,
        stepCount: Int? = nil,
        activeEnergyKcal: Int? = nil,
        exerciseMinutes: Int? = nil,
        workoutCount: Int? = nil,
        workoutSummary: String? = nil,
        sleepHours: Double? = nil,
        restingHeartRate: Int? = nil,
        weightKilograms: Double? = nil,
        heightCentimeters: Double? = nil,
        calendar: Calendar = .current
    ) {
        self.date = calendar.startOfDay(for: date)
        self.stepCount = stepCount
        self.activeEnergyKcal = activeEnergyKcal
        self.exerciseMinutes = exerciseMinutes
        self.workoutCount = workoutCount
        self.workoutSummary = workoutSummary
        self.sleepHours = sleepHours
        self.restingHeartRate = restingHeartRate
        self.weightKilograms = weightKilograms
        self.heightCentimeters = heightCentimeters
    }

    var hasRollupValues: Bool {
        stepCount != nil || activeEnergyKcal != nil || exerciseMinutes != nil ||
            workoutCount != nil || workoutSummary != nil || sleepHours != nil || restingHeartRate != nil
    }

    mutating func record(_ value: Double, for metric: HealthMetric) -> Bool {
        guard value.isFinite, value >= 0 else { return false }
        switch metric {
        case .height, .weight:
            guard BodyMetricTrendSnapshot.valid(value) else { return false }
            if metric == .height { heightCentimeters = value } else { weightKilograms = value }
        case .sleep:
            guard value > 0 else { return false }
            sleepHours = value
        case .workouts:
            return false
        default:
            guard let count = Int(exactly: value.rounded()) else { return false }
            switch metric {
            case .steps: stepCount = count
            case .activeEnergy: activeEnergyKcal = count
            case .exercise: exerciseMinutes = count
            case .restingHeartRate: restingHeartRate = count
            default: return false
            }
        }
        return true
    }
}

enum HealthKitImportMerger {
    static func apply(_ imported: HealthKitDailyImport, to rollup: DailyRollup) {
        // A missing value says nothing about a previous observation. A real
        // zero is a value. Replaying the same data preserves the narrative.
        func update<Value: Equatable>(_ key: ReferenceWritableKeyPath<DailyRollup, Value?>, _ value: Value?) {
            guard let value, rollup[keyPath: key] != value else { return }
            rollup[keyPath: key] = value
            rollup.invalidateSummary()
        }
        update(\.healthStepCount, imported.stepCount)
        update(\.healthActiveEnergyKcal, imported.activeEnergyKcal)
        update(\.healthExerciseMinutes, imported.exerciseMinutes)
        update(\.healthWorkoutCount, imported.workoutCount)
        update(\.healthWorkoutSummary, imported.workoutSummary)
        update(\.healthSleepHours, imported.sleepHours)
        update(\.healthRestingHeartRate, imported.restingHeartRate)
    }
}

enum HealthSleepAggregation {
    /// Union first, then assign each continuous asleep block to its wake day.
    /// Elapsed seconds also cover daylight saving changes without special cases.
    static func hours(_ intervals: [DateInterval], calendar: Calendar) -> [Date: Double] {
        let sorted = intervals.filter { $0.duration > 0 }.sorted { $0.start < $1.start }
        guard var block = sorted.first else { return [:] }
        var totals: [Date: TimeInterval] = [:]
        for interval in sorted.dropFirst() {
            if interval.start <= block.end {
                block.end = max(block.end, interval.end)
            } else {
                totals[calendar.startOfDay(for: block.end), default: 0] += block.duration
                block = interval
            }
        }
        totals[calendar.startOfDay(for: block.end), default: 0] += block.duration
        return totals.mapValues { $0 / 3600 }
    }
}

struct HealthWorkout: Hashable, Sendable {
    let start: Date
    let end: Date
    let activity: UInt
    let name: String
    let minutes: Int

    static func summaries(_ workouts: [HealthWorkout], calendar: Calendar) -> [Date: [String]] {
        // Collapse exact wearable duplicates only. Never match against manual sessions.
        let ordered = Set(workouts).sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            if $0.end != $1.end { return $0.end < $1.end }
            if $0.activity != $1.activity { return $0.activity < $1.activity }
            if $0.minutes != $1.minutes { return $0.minutes < $1.minutes }
            return $0.name < $1.name
        }
        return Dictionary(grouping: ordered) { calendar.startOfDay(for: $0.start) }
            .mapValues { $0.map { "\($0.name), \($0.minutes) min" } }
    }
}
