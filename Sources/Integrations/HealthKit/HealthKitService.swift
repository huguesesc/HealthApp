import Foundation
import HealthKit

enum HealthKitServiceError: Error {
    case unavailable, requestFailed, unreadable, missingType
}

enum HealthReadings: Sendable {
    case quantities([Date: Double])
    case workouts([HealthWorkout])
    case asleep([DateInterval])
}

@MainActor
protocol HealthKitQuerying {
    var isAvailable: Bool { get }
    func requestAuthorization() async throws
    func read(_ metric: HealthMetric, from start: Date, to end: Date, calendar: Calendar) async throws -> HealthReadings
}

@MainActor
final class HealthKitService: HealthKitQuerying {
    private lazy var store = HKHealthStore()

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    func requestAuthorization() async throws {
        guard isAvailable else { throw HealthKitServiceError.unavailable }
        // An unsupported type must not prevent requests for other types.
        var types: Set<HKObjectType> = [HKObjectType.workoutType()]
        if let sleep = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) { types.insert(sleep) }
        for metric in HealthMetric.allCases {
            if let spec = quantitySpec(metric), let type = HKObjectType.quantityType(forIdentifier: spec.identifier) {
                types.insert(type)
            }
        }
        try await requestRead(types)
    }

    /// Birthday is never part of a daily sync.
    func fetchBirthDateComponents() async throws -> DateComponents {
        guard isAvailable else { throw HealthKitServiceError.unavailable }
        guard let type = HKObjectType.characteristicType(forIdentifier: .dateOfBirth) else {
            throw HealthKitServiceError.missingType
        }
        try await requestRead([type])
        return try store.dateOfBirthComponents()
    }

    private func requestRead(_ types: Set<HKObjectType>) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            store.requestAuthorization(toShare: Set<HKSampleType>(), read: types) { @Sendable success, error in
                if let error { continuation.resume(throwing: error) }
                else if success { continuation.resume() }
                else { continuation.resume(throwing: HealthKitServiceError.requestFailed) }
            }
        }
    }

    // Construct units on the callback queue. No HealthKit object has to
    // cross an isolation boundary to convert the resulting quantities.
    private typealias QuantitySpec = (
        identifier: HKQuantityTypeIdentifier, unit: @Sendable () -> HKUnit, options: HKStatisticsOptions
    )

    private func quantitySpec(_ metric: HealthMetric) -> QuantitySpec? {
        switch metric {
        case .steps: return (.stepCount, { .count() }, .cumulativeSum)
        case .activeEnergy: return (.activeEnergyBurned, { .kilocalorie() }, .cumulativeSum)
        case .exercise: return (.appleExerciseTime, { .minute() }, .cumulativeSum)
        case .restingHeartRate: return (.restingHeartRate, { HKUnit.count().unitDivided(by: .minute()) }, .discreteAverage)
        case .weight: return (.bodyMass, { .gramUnit(with: .kilo) }, .mostRecent)
        case .height: return (.height, { .meterUnit(with: .centi) }, .mostRecent)
        case .workouts, .sleep: return nil
        }
    }

    func read(_ metric: HealthMetric, from start: Date, to end: Date, calendar: Calendar) async throws -> HealthReadings {
        do {
            switch metric {
            case .workouts:
                return try await samples(type: HKObjectType.workoutType(), from: start, to: end, options: .strictStartDate) {
                    .workouts($0.compactMap { sample in
                        guard let workout = sample as? HKWorkout,
                              let minutes = Int(exactly: (workout.duration / 60).rounded()), minutes >= 0 else { return nil }
                        return HealthWorkout(start: workout.startDate, end: workout.endDate,
                            activity: workout.workoutActivityType.rawValue,
                            name: Self.workoutName(workout.workoutActivityType), minutes: minutes)
                    })
                }
            case .sleep:
                guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
                    throw HealthKitServiceError.missingType
                }
                // Include pre-midnight stages on the first wake day.
                let prior = calendar.date(byAdding: .day, value: -1, to: start) ?? start
                return try await samples(type: type, from: prior, to: end, options: []) {
                    .asleep($0.compactMap { sample in
                        guard let sleep = sample as? HKCategorySample, Self.isAsleep(sleep),
                              sleep.endDate > sleep.startDate, sleep.endDate <= end else { return nil }
                        return DateInterval(start: sleep.startDate, end: sleep.endDate)
                    })
                }
            default:
                guard let spec = quantitySpec(metric) else { throw HealthKitServiceError.missingType }
                return .quantities(try await statistics(spec, start: start, end: end, calendar: calendar))
            }
        } catch let error as HKError {
            switch error.code {
            case .errorNoData: return .quantities([:])
            case .errorAuthorizationDenied, .errorAuthorizationNotDetermined: throw HealthKitServiceError.unreadable
            case .errorHealthDataUnavailable, .errorHealthDataRestricted: throw HealthKitServiceError.unavailable
            default: throw error
            }
        }
    }

    private func samples(type: HKSampleType, from start: Date, to end: Date, options: HKQueryOptions,
                         transform: @escaping @Sendable ([HKSample]) -> HealthReadings) async throws -> HealthReadings {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: options)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate,
                                      limit: HKObjectQueryNoLimit, sortDescriptors: nil) { @Sendable _, samples, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: transform(samples ?? [])) }
            }
            store.execute(query)
        }
    }

    private func statistics(_ spec: QuantitySpec, start: Date, end: Date, calendar: Calendar) async throws -> [Date: Double] {
        let (identifier, makeUnit, options) = spec
        guard let quantityType = HKObjectType.quantityType(forIdentifier: identifier) else {
            throw HealthKitServiceError.missingType
        }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsCollectionQuery(quantityType: quantityType,
                quantitySamplePredicate: predicate, options: options, anchorDate: start,
                intervalComponents: DateComponents(day: 1))
            query.initialResultsHandler = { @Sendable _, collection, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let unit = makeUnit()
                var result: [Date: Double] = [:]
                collection?.enumerateStatistics(from: start, to: end) { statistics, _ in
                    let quantity: HKQuantity?
                    if options.contains(.cumulativeSum) {
                        quantity = statistics.sumQuantity()
                    } else if options.contains(.mostRecent) {
                        quantity = statistics.mostRecentQuantity()
                    } else {
                        quantity = statistics.averageQuantity()
                    }
                    if let quantity {
                        let day = calendar.startOfDay(for: statistics.startDate)
                        result[day] = quantity.doubleValue(for: unit)
                    }
                }
                continuation.resume(returning: result)
            }
            store.execute(query)
        }
    }

    private nonisolated static func isAsleep(_ sample: HKCategorySample) -> Bool {
        guard let value = HKCategoryValueSleepAnalysis(rawValue: sample.value) else {
            return false
        }
        switch value {
        case .asleepCore, .asleepDeep, .asleepREM, .asleepUnspecified:
            return true
        default:
            return false
        }
    }

    private nonisolated static func workoutName(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: return "Run"
        case .walking: return "Walk"
        case .cycling: return "Ride"
        case .traditionalStrengthTraining: return "Strength"
        case .functionalStrengthTraining: return "Functional strength"
        case .highIntensityIntervalTraining: return "HIIT"
        case .yoga: return "Yoga"
        case .swimming: return "Swim"
        case .coreTraining: return "Core"
        case .flexibility: return "Mobility"
        default: return "Workout"
        }
    }
}
