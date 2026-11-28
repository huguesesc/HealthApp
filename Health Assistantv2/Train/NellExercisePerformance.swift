import Foundation
import SwiftData

struct NellHistoricalSet: Identifiable {
    let ordinal: Int
    let reps: Int?
    let weight: Double?
    let individuallyRecorded: Bool?
    var id: Int { ordinal }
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
    var volume: Double? {
        let values = usable.compactMap { set -> Double? in
            guard let reps = set.reps, let weight = set.weight else { return nil }
            let value = Double(reps) * weight
            return value.isFinite ? value : nil
        }
        let sum = values.reduce(0, +)
        return !values.isEmpty && sum.isFinite ? sum : nil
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
                NellHistoricalSet(
                    ordinal: index + 1,
                    reps: set.reps >= 0 ? set.reps : nil,
                    weight: set.weightKilograms.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil },
                    // Only newly confirmed sets can support precision claims.
                    individuallyRecorded: set.individuallyRecorded
                )
            }
            return NellExercisePerformanceSession(id: workout.persistentModelID, date: workout.date, workout: workout.type, sets: records)
        }.sorted { $0.date > $1.date }
    }

    static func setLabel(reps: Int?, weight: Double?) -> String {
        let repsLabel = reps.map { "\($0) reps" } ?? "Reps unknown"
        guard let weight, weight.isFinite else { return repsLabel }
        return "\(weight.formatted(.number.precision(.fractionLength(0...2)))) kg × \(repsLabel)"
    }
}
