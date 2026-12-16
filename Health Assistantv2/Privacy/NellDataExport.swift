import Foundation
import SwiftData

enum NellExportGroup: String, CaseIterable, Identifiable {
    case nutrition, training, wellbeing, profile, cycle
    var id: String { rawValue }
    var title: String {
        switch self {
        case .nutrition: return "Nutrition"
        case .training: return "Training and equipment"
        case .wellbeing: return "Daily wellbeing"
        case .profile: return "Personal health profile"
        case .cycle: return "Cycle records"
        }
    }
    var description: String {
        switch self {
        case .nutrition: return "Meals, nutrition estimates and portion assumptions."
        case .training: return "Workout history and individual sets, plans, active sessions, locations, equipment and movement feedback (including pain notes)."
        case .wellbeing: return "Sleep, check-ins, activity events, screen-time signals, daily summaries and imported Apple Health aggregates. Summary and note text may contain sensitive details."
        case .profile: return "Goals, preferences, sex, birthday, body measurements and health considerations."
        case .cycle: return "Dates, flow, symptoms and cycle notes."
        }
    }
}

enum NellDataExportError: Error {
    case emptySelection, tooManyRecords, fileTooLarge
}

/// Explicit allowlist of app-owned data fields. This is a portability export,
/// not a database backup or import format. No provider credentials or connection
/// grants, AI usage ledger, conversation buffer or raw HealthKit samples are accessed.
/// Profile sharing preferences remain part of the selected saved profile.
@MainActor
enum NellDataExport {
    static let maxRows = 50_000
    static let maxBytes = 25_000_000

    static func count(_ group: NellExportGroup, context: ModelContext) throws -> Int {
        switch group {
        case .nutrition:
            return try context.fetchCount(FetchDescriptor<Meal>())
        case .training:
            return try context.fetchCount(FetchDescriptor<WorkoutSession>()) +
                context.fetchCount(FetchDescriptor<ExerciseSet>()) +
                context.fetchCount(FetchDescriptor<WorkoutLocation>()) +
                context.fetchCount(FetchDescriptor<EquipmentItem>()) +
                context.fetchCount(FetchDescriptor<WorkoutPlan>()) +
                context.fetchCount(FetchDescriptor<WorkoutStep>()) +
                context.fetchCount(FetchDescriptor<ActiveWorkoutSession>()) +
                context.fetchCount(FetchDescriptor<ActiveWorkoutStep>()) +
                context.fetchCount(FetchDescriptor<MovementFeedbackEntry>())
        case .wellbeing:
            return try context.fetchCount(FetchDescriptor<SleepEntry>()) +
                context.fetchCount(FetchDescriptor<DailyCheckIn>()) +
                context.fetchCount(FetchDescriptor<DailyRollup>()) +
                context.fetchCount(FetchDescriptor<ScreenTimeSnapshot>()) +
                context.fetchCount(FetchDescriptor<ActivityEvent>())
        case .profile:
            return try context.fetchCount(FetchDescriptor<HealthProfile>()) +
                context.fetchCount(FetchDescriptor<HealthConsideration>()) +
                context.fetchCount(FetchDescriptor<BodyMetricEntry>())
        case .cycle:
            return try context.fetchCount(FetchDescriptor<NellCycleDay>())
        }
    }

    static func make(groups: Set<NellExportGroup>, context: ModelContext,
                     now: Date = .now) throws -> Data {
        guard !groups.isEmpty else { throw NellDataExportError.emptySelection }
        var rows = 0
        for group in NellExportGroup.allCases where groups.contains(group) {
            rows += try count(group, context: context)
            guard rows <= maxRows else { throw NellDataExportError.tooManyRecords }
        }
        var sections: [String: Any] = [:]
        var exportedRows = 0
        for group in NellExportGroup.allCases where groups.contains(group) {
            let collections = try records(group, context: context)
            exportedRows += collections.values.reduce(0) { $0 + $1.count }
            guard exportedRows <= maxRows else { throw NellDataExportError.tooManyRecords }
            sections[group.rawValue] = collections
        }
        let root: [String: Any] = [
            "format": "nell.personal-data-export",
            "version": 1,
            "exportedAt": value(now),
            "recordCount": exportedRows,
            "sections": sections,
            "notes": [
                "App-owned saved records only. Not a restorable backup.",
                "Null denotes an absent stored value. Non-finite numeric values are represented as strings.",
                "Workout export IDs link sets within this file only.",
                "Fields ending in JSON contain the original stored JSON text.",
                "Free-text records can contain sensitive personal information; review before sharing."
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        guard data.count <= maxBytes else { throw NellDataExportError.fileTooLarge }
        return data
    }

    private static func records(_ group: NellExportGroup, context: ModelContext) throws -> [String: [[String: Any]]] {
        switch group {
        case .nutrition:
            return [
                "meals": try context.fetch(FetchDescriptor<Meal>()).map { row in
                    [
                        "timestamp": value(row.timestamp),
                        "rawText": value(row.rawText),
                        "calories": value(row.calories),
                        "proteinGrams": value(row.proteinGrams),
                        "carbsGrams": value(row.carbsGrams),
                        "fatGrams": value(row.fatGrams),
                        "confidence": value(row.confidence),
                        "uncertaintyNote": value(row.uncertaintyNote),
                        "itemBreakdownJSON": value(row.itemBreakdownJSON)
                    ]
                }
            ]
        case .training:
            // Legacy WorkoutSession has no UUID. These temporary IDs only
            // link sets to their session within this particular export.
            let workouts = try context.fetch(FetchDescriptor<WorkoutSession>())
            let workoutIDs = Dictionary(uniqueKeysWithValues: workouts.map { ($0.persistentModelID, UUID()) })
            return [
                "workoutSessions": workouts.map { row in
                    [
                        "date": value(row.date),
                        "type": value(row.type),
                        "durationMinutes": value(row.durationMinutes),
                        "perceivedEffort": value(row.perceivedEffort),
                        "exportID": value(workoutIDs[row.persistentModelID])
                    ]
                },
                "exerciseSets": try context.fetch(FetchDescriptor<ExerciseSet>()).map { row in
                    [
                        "exerciseName": value(row.exerciseName),
                        "exerciseIDSnapshot": value(row.exerciseIDSnapshot),
                        "reps": value(row.reps),
                        "weightKilograms": value(row.weightKilograms),
                        "order": value(row.order),
                        "individuallyRecorded": value(row.individuallyRecorded),
                        "sessionExportID": value(row.session.flatMap { workoutIDs[$0.persistentModelID] })
                    ]
                },
                "workoutLocations": try context.fetch(FetchDescriptor<WorkoutLocation>()).map { row in
                    [
                        "id": value(row.id),
                        "name": value(row.name),
                        "categoryRaw": value(row.categoryRaw),
                        "notes": value(row.notes),
                        "spaceLimitations": value(row.spaceLimitations),
                        "isActive": value(row.isActive),
                        "createdAt": value(row.createdAt),
                        "updatedAt": value(row.updatedAt)
                    ]
                },
                "equipmentItems": try context.fetch(FetchDescriptor<EquipmentItem>()).map { row in
                    [
                        "id": value(row.id),
                        "name": value(row.name),
                        "categoryRaw": value(row.categoryRaw),
                        "quantity": value(row.quantity),
                        "minWeightKilograms": value(row.minWeightKilograms),
                        "maxWeightKilograms": value(row.maxWeightKilograms),
                        "resistanceDescription": value(row.resistanceDescription),
                        "isAvailable": value(row.isAvailable),
                        "notes": value(row.notes),
                        "createdAt": value(row.createdAt),
                        "updatedAt": value(row.updatedAt),
                        "locationID": value(row.location?.id)
                    ]
                },
                "workoutPlans": try context.fetch(FetchDescriptor<WorkoutPlan>()).map { row in
                    [
                        "id": value(row.id),
                        "createdAt": value(row.createdAt),
                        "updatedAt": value(row.updatedAt),
                        "title": value(row.title),
                        "goalText": value(row.goalText),
                        "notes": value(row.notes),
                        "estimatedDurationMinutes": value(row.estimatedDurationMinutes),
                        "targetEffort": value(row.targetEffort),
                        "locationIDSnapshot": value(row.locationIDSnapshot),
                        "locationNameSnapshot": value(row.locationNameSnapshot),
                        "locationCategoryRawSnapshot": value(row.locationCategoryRawSnapshot),
                        "equipmentSummarySnapshot": value(row.equipmentSummarySnapshot),
                        "sourceRaw": value(row.sourceRaw),
                        "isArchived": value(row.isArchived)
                    ]
                },
                "workoutSteps": try context.fetch(FetchDescriptor<WorkoutStep>()).map { row in
                    [
                        "id": value(row.id),
                        "createdAt": value(row.createdAt),
                        "updatedAt": value(row.updatedAt),
                        "order": value(row.order),
                        "typeRaw": value(row.typeRaw),
                        "exerciseIDSnapshot": value(row.exerciseIDSnapshot),
                        "title": value(row.title),
                        "instruction": value(row.instruction),
                        "sets": value(row.sets),
                        "reps": value(row.reps),
                        "durationSeconds": value(row.durationSeconds),
                        "distanceMeters": value(row.distanceMeters),
                        "targetWeightKilograms": value(row.targetWeightKilograms),
                        "restSeconds": value(row.restSeconds),
                        "sideRaw": value(row.sideRaw),
                        "equipmentNameSnapshot": value(row.equipmentNameSnapshot),
                        "notes": value(row.notes),
                        "planID": value(row.plan?.id)
                    ]
                },
                "activeWorkoutSessions": try context.fetch(FetchDescriptor<ActiveWorkoutSession>()).map { row in
                    [
                        "id": value(row.id),
                        "createdAt": value(row.createdAt),
                        "updatedAt": value(row.updatedAt),
                        "startedAt": value(row.startedAt),
                        "completedAt": value(row.completedAt),
                        "statusRaw": value(row.statusRaw),
                        "sourcePlanIDSnapshot": value(row.sourcePlanIDSnapshot),
                        "titleSnapshot": value(row.titleSnapshot),
                        "goalSnapshot": value(row.goalSnapshot),
                        "locationNameSnapshot": value(row.locationNameSnapshot),
                        "targetEffortSnapshot": value(row.targetEffortSnapshot),
                        "actualEffort": value(row.actualEffort),
                        "notes": value(row.notes),
                        "currentStepIndex": value(row.currentStepIndex),
                        "accumulatedActiveSeconds": value(row.accumulatedActiveSeconds),
                        "activeSegmentStartedAt": value(row.activeSegmentStartedAt),
                        "workoutLogCreated": value(row.workoutLogCreated),
                        "restStartedAt": value(row.restStartedAt),
                        "restEndsAt": value(row.restEndsAt),
                        "restDurationSeconds": value(row.restDurationSeconds)
                    ]
                },
                "activeWorkoutSteps": try context.fetch(FetchDescriptor<ActiveWorkoutStep>()).map { row in
                    [
                        "id": value(row.id),
                        "createdAt": value(row.createdAt),
                        "updatedAt": value(row.updatedAt),
                        "order": value(row.order),
                        "sourcePlanStepIDSnapshot": value(row.sourcePlanStepIDSnapshot),
                        "typeRaw": value(row.typeRaw),
                        "exerciseIDSnapshot": value(row.exerciseIDSnapshot),
                        "title": value(row.title),
                        "instruction": value(row.instruction),
                        "plannedSets": value(row.plannedSets),
                        "plannedReps": value(row.plannedReps),
                        "plannedDurationSeconds": value(row.plannedDurationSeconds),
                        "plannedDistanceMeters": value(row.plannedDistanceMeters),
                        "plannedWeightKilograms": value(row.plannedWeightKilograms),
                        "plannedRestSeconds": value(row.plannedRestSeconds),
                        "sideRaw": value(row.sideRaw),
                        "equipmentNameSnapshot": value(row.equipmentNameSnapshot),
                        "plannedNotes": value(row.plannedNotes),
                        "statusRaw": value(row.statusRaw),
                        "startedAt": value(row.startedAt),
                        "completedAt": value(row.completedAt),
                        "skippedAt": value(row.skippedAt),
                        "completedSets": value(row.completedSets),
                        "completedSetRecordsJSON": value(row.completedSetRecordsJSON),
                        "actualReps": value(row.actualReps),
                        "actualDurationSeconds": value(row.actualDurationSeconds),
                        "actualDistanceMeters": value(row.actualDistanceMeters),
                        "actualWeightKilograms": value(row.actualWeightKilograms),
                        "actualNotes": value(row.actualNotes),
                        "timerStartedAt": value(row.timerStartedAt),
                        "timerAccumulatedSeconds": value(row.timerAccumulatedSeconds),
                        "timerIsRunning": value(row.timerIsRunning),
                        "sessionID": value(row.session?.id)
                    ]
                },
                "movementFeedbackEntries": try context.fetch(FetchDescriptor<MovementFeedbackEntry>()).map { row in
                    [
                        "id": value(row.id),
                        "createdAt": value(row.createdAt),
                        "sessionIDSnapshot": value(row.sessionIDSnapshot),
                        "sessionTitleSnapshot": value(row.sessionTitleSnapshot),
                        "stepIDSnapshot": value(row.stepIDSnapshot),
                        "stepTitleSnapshot": value(row.stepTitleSnapshot),
                        "stepOrderSnapshot": value(row.stepOrderSnapshot),
                        "setNumberSnapshot": value(row.setNumberSnapshot),
                        "signalRaw": value(row.signalRaw),
                        "bodyAreaRaw": value(row.bodyAreaRaw),
                        "sideRaw": value(row.sideRaw),
                        "impactRaw": value(row.impactRaw),
                        "actionRaw": value(row.actionRaw),
                        "note": value(row.note),
                        "plannedRepsSnapshot": value(row.plannedRepsSnapshot),
                        "actualRepsSnapshot": value(row.actualRepsSnapshot),
                        "plannedWeightKilogramsSnapshot": value(row.plannedWeightKilogramsSnapshot),
                        "actualWeightKilogramsSnapshot": value(row.actualWeightKilogramsSnapshot),
                        "plannedDurationSecondsSnapshot": value(row.plannedDurationSecondsSnapshot),
                        "actualDurationSecondsSnapshot": value(row.actualDurationSecondsSnapshot),
                        "userReported": value(row.userReported)
                    ]
                }
            ]
        case .wellbeing:
            return [
                "sleepEntries": try context.fetch(FetchDescriptor<SleepEntry>()).map { row in
                    [
                        "date": value(row.date),
                        "bedtime": value(row.bedtime),
                        "wakeTime": value(row.wakeTime),
                        "perceivedQuality": value(row.perceivedQuality),
                        "napMinutes": value(row.napMinutes),
                        "tiredness": value(row.tiredness)
                    ]
                },
                "dailyCheckIns": try context.fetch(FetchDescriptor<DailyCheckIn>()).map { row in
                    [
                        "date": value(row.date),
                        "energy": value(row.energy),
                        "mood": value(row.mood),
                        "hunger": value(row.hunger),
                        "soreness": value(row.soreness),
                        "focus": value(row.focus),
                        "stress": value(row.stress),
                        "screenTimeFeeling": value(row.screenTimeFeeling),
                        "note": value(row.note)
                    ]
                },
                "dailyRollups": try context.fetch(FetchDescriptor<DailyRollup>()).map { row in
                    [
                        "date": value(row.date),
                        "mealsLogged": value(row.mealsLogged),
                        "totalCalories": value(row.totalCalories),
                        "workoutCompleted": value(row.workoutCompleted),
                        "workoutType": value(row.workoutType),
                        "sleepHours": value(row.sleepHours),
                        "sleepQuality": value(row.sleepQuality),
                        "energy": value(row.energy),
                        "mood": value(row.mood),
                        "healthStepCount": value(row.healthStepCount),
                        "healthActiveEnergyKcal": value(row.healthActiveEnergyKcal),
                        "healthExerciseMinutes": value(row.healthExerciseMinutes),
                        "healthWorkoutCount": value(row.healthWorkoutCount),
                        "healthWorkoutSummary": value(row.healthWorkoutSummary),
                        "healthSleepHours": value(row.healthSleepHours),
                        "healthRestingHeartRate": value(row.healthRestingHeartRate),
                        "screenTimeExceeded": value(row.screenTimeExceeded),
                        "summaryText": value(row.summaryText),
                        "modelUsed": value(row.modelUsed)
                    ]
                },
                "screenTimeSnapshots": try context.fetch(FetchDescriptor<ScreenTimeSnapshot>()).map { row in
                    [
                        "date": value(row.date),
                        "exceededLimit": value(row.exceededLimit),
                        "thresholdMinutes": value(row.thresholdMinutes)
                    ]
                },
                "activityEvents": try context.fetch(FetchDescriptor<ActivityEvent>()).map { row in
                    [
                        "timestamp": value(row.timestamp),
                        "typeRaw": value(row.typeRaw),
                        "detail": value(row.detail)
                    ]
                }
            ]
        case .profile:
            return [
                "healthProfiles": try context.fetch(FetchDescriptor<HealthProfile>()).map { row in
                    [
                        "id": value(row.id),
                        "createdAt": value(row.createdAt),
                        "updatedAt": value(row.updatedAt),
                        "unitSystemRaw": value(row.unitSystemRaw),
                        "primaryGoalRaw": value(row.primaryGoalRaw),
                        "goalDetail": value(row.goalDetail),
                        "experienceLevelRaw": value(row.experienceLevelRaw),
                        "sexForHealthRaw": value(row.sexForHealthRaw),
                        "birthYear": value(row.birthYear),
                        "birthDateKey": value(row.birthDateKey),
                        "sharePersonalHealthContext": value(row.sharePersonalHealthContext),
                        "cycleTrackingEnabled": value(row.cycleTrackingEnabled),
                        "nutritionCalorieTarget": value(row.nutritionCalorieTarget),
                        "nutritionProteinTarget": value(row.nutritionProteinTarget),
                        "nutritionCarbTarget": value(row.nutritionCarbTarget),
                        "nutritionFatTarget": value(row.nutritionFatTarget),
                        "preferredActivitiesText": value(row.preferredActivitiesText),
                        "weeklyTrainingDays": value(row.weeklyTrainingDays),
                        "preferredSessionMinutes": value(row.preferredSessionMinutes),
                        "generalPreferences": value(row.generalPreferences),
                        "notes": value(row.notes)
                    ]
                },
                "healthConsiderations": try context.fetch(FetchDescriptor<HealthConsideration>()).map { row in
                    [
                        "id": value(row.id),
                        "createdAt": value(row.createdAt),
                        "updatedAt": value(row.updatedAt),
                        "title": value(row.title),
                        "bodyAreaRaw": value(row.bodyAreaRaw),
                        "sideRaw": value(row.sideRaw),
                        "categoryRaw": value(row.categoryRaw),
                        "userDescription": value(row.userDescription),
                        "statusRaw": value(row.statusRaw),
                        "sourceRaw": value(row.sourceRaw),
                        "approximateWhen": value(row.approximateWhen),
                        "userGuidance": value(row.userGuidance),
                        "confirmedByUser": value(row.confirmedByUser)
                    ]
                },
                "bodyMetricEntries": try context.fetch(FetchDescriptor<BodyMetricEntry>()).map { row in
                    [
                        "id": value(row.id),
                        "timestamp": value(row.timestamp),
                        "weightKilograms": value(row.weightKilograms),
                        "heightCentimeters": value(row.heightCentimeters),
                        "sourceRaw": value(row.sourceRaw),
                        "note": value(row.note)
                    ]
                }
            ]
        case .cycle:
            return [
                "cycleDays": try context.fetch(FetchDescriptor<NellCycleDay>()).map { row in
                    [
                        "id": value(row.id),
                        "dayKey": value(row.dayKey),
                        "flowRaw": value(row.flowRaw),
                        "symptomValues": value(row.symptomValues),
                        "note": value(row.note),
                        "updatedAt": value(row.updatedAt)
                    ]
                }
            ]
        }
    }

    // Every absent field is explicit. Dates and identifiers are portable.
    private static func value(_ value: String?) -> Any { value.map { $0 as Any } ?? NSNull() }
    private static func value(_ value: Int?) -> Any { value.map { $0 as Any } ?? NSNull() }
    private static func value(_ value: Bool?) -> Any { value.map { $0 as Any } ?? NSNull() }
    private static func value(_ value: UUID?) -> Any { self.value(value?.uuidString) }
    private static func value(_ value: Date?) -> Any {
        self.value(value.map { $0.formatted(.iso8601) })
    }
    private static func value(_ value: Double?) -> Any {
        guard let value else { return NSNull() }
        if value.isNaN { return "NaN" }
        if value.isInfinite { return value > 0 ? "+Infinity" : "-Infinity" }
        return value
    }
}
