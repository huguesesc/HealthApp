import Foundation
import SwiftData

/// Same historical bounds as the workout export. Validate each measurement
/// independently, so a missing load does not erase a recorded rep count.
struct NellHistoricalSet: Identifiable {
    let ordinal: Int
    let reps: Int?
    let weight: Double?
    let individuallyRecorded: Bool?
    var id: Int { ordinal }

    init(ordinal: Int, reps: Int?, weight: Double?, individuallyRecorded: Bool?) {
        self.ordinal = ordinal
        self.reps = reps.flatMap { (0...1_000_000).contains($0) ? $0 : nil }
        self.weight = weight.flatMap { $0.isFinite && (0...1_000_000).contains($0) ? $0 : nil }
        self.individuallyRecorded = individuallyRecorded
    }

    init(_ set: ExerciseSet, ordinal: Int) {
        self.init(ordinal: ordinal, reps: set.reps, weight: set.weightKilograms,
                  individuallyRecorded: set.individuallyRecorded)
    }

    var provenance: String {
        if individuallyRecorded == true { return "Individually confirmed" }
        if individuallyRecorded == false { return "Reconstructed (excluded from performance)" }
        return "Manual or legacy (individual recording unknown)"
    }

    var volume: Double? {
        guard individuallyRecorded != false, let reps, let weight else { return nil }
        let value = Double(reps) * weight
        return value.isFinite ? value : nil
    }
}

struct NellSetSummary {
    let individual: Int
    let legacy: Int
    let reconstructed: Int
    let volume: Double?
    let weightedCount: Int
    var included: Int { individual + legacy }

    init(_ sets: [NellHistoricalSet]) {
        individual = sets.filter { $0.individuallyRecorded == true }.count
        legacy = sets.filter { $0.individuallyRecorded == nil }.count
        reconstructed = sets.filter { $0.individuallyRecorded == false }.count
        let loads = sets.compactMap(\.volume)
        weightedCount = loads.count
        let sum = loads.reduce(0, +)
        volume = !loads.isEmpty && sum.isFinite ? sum : nil
    }

    var breakdown: String {
        "\(individual) individual · \(legacy) manual or legacy · \(reconstructed) reconstructed excluded"
    }

    var volumeLabel: String {
        NellMeasurementFormat.value(volume, unit: "kg × reps")
    }

    var coverage: String {
        included == 0 ? "No eligible sets" : "\(weightedCount) of \(included) eligible sets with load and reps"
    }
}

struct NellWorkoutSummary {
    let count: Int
    let sets: NellSetSummary
    let duration: Int?
    let timedCount: Int

    static func minutes(_ workout: WorkoutSession) -> Int? {
        workout.durationMinutes.flatMap { (0...10_080).contains($0) ? $0 : nil }
    }

    static func effort(_ workout: WorkoutSession) -> Int? {
        workout.perceivedEffort.flatMap { (1...10).contains($0) ? $0 : nil }
    }

    init(_ workouts: [WorkoutSession]) {
        count = workouts.count
        sets = NellSetSummary(workouts.flatMap { workout in
            workout.sets.map { NellHistoricalSet($0, ordinal: $0.order) }
        })
        let minutes = workouts.compactMap { Self.minutes($0) }
        timedCount = minutes.count
        duration = minutes.isEmpty ? nil : minutes.reduce(0, +)
    }

    var durationLabel: String { duration.map { "\($0) min" } ?? "—" }
    var durationCoverage: String {
        count == 0 ? "No workouts logged" : "\(timedCount) of \(count) workouts with duration"
    }
}

struct NellWorkoutDay: Identifiable {
    let date: Date
    let count: Int
    var id: Date { date }
}

enum NellProgressCalculation {
    static func week(_ workouts: [WorkoutSession], containing date: Date,
                     calendar: Calendar, previous: Bool = false) -> [WorkoutSession] {
        guard let current = calendar.dateInterval(of: .weekOfYear, for: date) else { return [] }
        let range: Range<Date>
        if previous {
            guard let prior = calendar.dateInterval(of: .weekOfYear,
                for: current.start.addingTimeInterval(-1)) else { return [] }
            range = prior.start..<current.start
        } else {
            range = current.start..<current.end
        }
        return workouts.filter { range.contains($0.date) }
    }

    static func lastSeven(_ workouts: [WorkoutSession], endingOn date: Date,
                          calendar: Calendar) -> [NellWorkoutDay] {
        guard let range = calendar.reportingRange(days: 7, endingOn: date) else { return [] }
        let grouped = Dictionary(grouping: workouts.filter { range.contains($0.date) }) {
            calendar.startOfDay(for: $0.date)
        }
        return (0..<7).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: range.lowerBound) else { return nil }
            let start = calendar.startOfDay(for: day)
            return NellWorkoutDay(date: start, count: grouped[start]?.count ?? 0)
        }
    }
}

struct NellExercisePerformanceSession: Identifiable {
    let id: PersistentIdentifier
    let date: Date
    let workout: String
    let sets: [NellHistoricalSet]

    // Only confirmed or legacy/manual recorded rows, never rows known to have
    // been reconstructed from a whole-step action. Historical provenance is
    // disclosed separately because older workouts did not capture exact sets.
    var usable: [NellHistoricalSet] {
        sets.filter { $0.individuallyRecorded != false }
    }
    var maxWeight: Double? { usable.compactMap(\.weight).max() }
    var bestReps: Double? { usable.compactMap(\.reps).max().map(Double.init) }
    var summary: NellSetSummary { NellSetSummary(sets) }
    var volume: Double? { summary.volume }

    var volumeCaption: String {
        let totals = summary
        return "Volume \(totals.volumeLabel) · \(totals.coverage)"
    }
}

@MainActor
enum NellExercisePerformance {
    static func load(
        title: String, exerciseID: String?, before: Date = .now,
        repository: HealthDataRepository
    ) async -> [NellExercisePerformanceSession] {
        let catalogue = BundledExerciseCatalogRepository()
        let definitions: [ExerciseDefinition]
        if case .available(let manifest) = await catalogue.loadState() {
            definitions = manifest.exercises
        } else {
            definitions = []
        }
        guard !Task.isCancelled else { return [] }
        return history(title: title, exerciseID: exerciseID, before: before,
                       workouts: repository.allWorkouts(), definitions: definitions)
    }

    static func history(
        title: String, exerciseID: String?, before: Date,
        workouts: [WorkoutSession], definitions: [ExerciseDefinition] = []
    ) -> [NellExercisePerformanceSession] {
        let resolver = LegacyExerciseResolver(definitions: definitions, diagnosticHandler: { _ in })
        func identity(_ name: String, _ id: String?) -> String? {
            if let id, !id.trimmed.isEmpty {
                if case .resolved(let definition, _) = resolver.resolve(id) { return "id:" + definition.id.rawValue }
                return "id:" + id
            }
            switch resolver.resolve(name) {
            case .resolved(let definition, _): return "id:" + definition.id.rawValue
            case .ambiguous: return nil
            case .unresolved:
                // Avoid equating ambiguous broad legacy names to precise
                // movements. For truly custom exercises match only exact
                // case-folded titles, not substrings or fuzzy aliases.
                let clean = name.trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                guard !clean.isEmpty, !["squat", "row", "lunge", "plank", "press", "curl", "deadlift"].contains(clean.lowercased()) else { return nil }
                return "custom:" + clean
            }
        }
        guard let target = identity(title, exerciseID) else { return [] }
        return workouts.filter { $0.date < before }.compactMap { workout in
            let matched = workout.sets.sorted { $0.order < $1.order }.filter {
                identity($0.exerciseName, $0.exerciseIDSnapshot) == target
            }
            guard !matched.isEmpty else { return nil }
            let records = matched.enumerated().map { index, set in
                NellHistoricalSet(set, ordinal: index + 1)
            }
            return NellExercisePerformanceSession(id: workout.persistentModelID, date: workout.date, workout: workout.type, sets: records)
        }.sorted { $0.date > $1.date }
    }

    static func setLabel(reps: Int?, weight: Double?) -> String {
        let checked = NellHistoricalSet(ordinal: 0, reps: reps, weight: weight, individuallyRecorded: nil)
        let repsLabel = checked.reps.map { "\($0) reps" } ?? "Reps unknown"
        guard let weight = checked.weight else { return repsLabel }
        return NellMeasurementFormat.value(weight, unit: "kg") + " × " + repsLabel
    }
}
