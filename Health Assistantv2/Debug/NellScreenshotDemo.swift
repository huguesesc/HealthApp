#if DEBUG
import Foundation
import SwiftData

/// Deterministic demo content for simulator screenshot capture.
///
/// Activated ONLY by the `-nell-screenshot-demo` launch argument, which CI
/// passes when running the screenshot UI tests. The app then runs against a
/// fresh in-memory store so real user data can never be touched, and the
/// Nell conversation is pre-populated without contacting any AI service.
enum NellScreenshotDemo {
    static let launchArgument = "-nell-screenshot-demo"

    static var isActive: Bool {
        ProcessInfo.processInfo.arguments.contains(launchArgument)
    }

    @MainActor
    static func makeContainer() -> ModelContainer {
        let controller = PersistenceController(inMemory: true)
        seed(using: controller.container)
        return controller.container
    }

    @MainActor
    private static func seed(using container: ModelContainer) {
        let context = ModelContext(container)
        let calendar = Calendar.current
        let now = Date.now

        let profile = HealthProfile(
            unitSystem: .metric,
            primaryGoal: .generalHealth,
            experienceLevel: .beginner
        )
        profile.generalPreferences = "Prefers short morning sessions."
        if ProcessInfo.processInfo.arguments.contains("-nell-cycle-demo") {
            profile.sexForHealthRaw = NellSexForHealth.female.rawValue
            profile.birthYear = 1998
            profile.birthDateKey = "1998-05-14"
            profile.cycleTrackingEnabled = true
            profile.nutritionCalorieTarget = 2200
            profile.nutritionProteinTarget = 110
            for (offset, flow) in [(5, NellCycleFlow.moderate), (4, .heavy), (3, .light), (2, .none)] {
                if let date = calendar.date(byAdding: .day, value: -offset, to: now) {
                    context.insert(NellCycleDay(
                        dayKey: NellCycleDate.key(for: date),
                        flow: flow,
                        symptoms: offset == 4 ? [.cramps, .fatigue] : [],
                        note: nil
                    ))
                }
            }
        }
        context.insert(profile)

        let home = WorkoutLocation(name: "Home", category: .home)
        home.spaceLimitations = "Small living-room corner."
        context.insert(home)
        context.insert(
            EquipmentItem(
                name: "Pair of dumbbells",
                category: .dumbbells,
                quantity: 1,
                minWeightKilograms: 5,
                maxWeightKilograms: 20,
                location: home
            )
        )
        context.insert(
            EquipmentItem(name: "Yoga mat", category: .yogaMat, location: home)
        )

        // Use today's calendar boundary so these remain today's meals even
        // when CI runs around midnight. One complete and one unknown estimate
        // exercise the partial-coverage UI; the saved chat proposal agrees.
        let startOfToday = calendar.startOfDay(for: now)
        let oatsDate = max(startOfToday, now.addingTimeInterval(-3 * 3600))
        let eggsDate = max(startOfToday, now.addingTimeInterval(-3600))
        context.insert(Meal(timestamp: oatsDate, rawText: "Overnight oats with blueberries"))
        let eggs = Meal(timestamp: eggsDate, rawText: "Two eggs and toast")
        eggs.calories = 297
        eggs.proteinGrams = 17.6
        eggs.carbsGrams = 27.7
        eggs.fatGrams = 11.5
        eggs.uncertaintyNote = "Portions are approximate."
        context.insert(eggs)
        let yesterday = Meal(
            timestamp: calendar.date(byAdding: .day, value: -1, to: now) ?? now,
            rawText: "Chicken, rice and vegetables"
        )
        yesterday.calories = 520
        yesterday.proteinGrams = 38
        context.insert(yesterday)
        if ProcessInfo.processInfo.arguments.contains("-nell-cycle-demo") {
            for (offset, description, kcal, protein) in [(2, "Salmon and potatoes", 640, 36.0), (3, "Chicken, lentils and vegetables", 710, 45.0), (4, "Pasta and tuna", 580, 32.0), (5, "Yoghurt, oats and fruit", 410, 19.0)] {
                let entry = Meal(timestamp: calendar.date(byAdding: .day, value: -offset, to: now) ?? now, rawText: description)
                entry.calories = kcal
                entry.proteinGrams = protein
                context.insert(entry)
            }
        }

        // Last night's sleep.
        context.insert(
            SleepEntry(
                date: calendar.date(byAdding: .day, value: -1, to: now) ?? now,
                bedtime: calendar.date(byAdding: .hour, value: -9, to: now),
                wakeTime: calendar.date(byAdding: .hour, value: -1, to: now),
                perceivedQuality: 4,
                napMinutes: nil,
                tiredness: 2
            )
        )

        // Today's check-in.
        context.insert(
            DailyCheckIn(date: now, energy: 4, mood: 4, hunger: 2, soreness: 2, focus: 4, stress: 2)
        )

        // Yesterday's completed workout with sets.
        let yesterdayWorkout = WorkoutSession(
            date: calendar.date(byAdding: .day, value: -1, to: now) ?? now,
            type: "Full body",
            durationMinutes: 32,
            perceivedEffort: 6
        )
        context.insert(yesterdayWorkout)
        let squatSet = ExerciseSet(
            exerciseName: "Goblet squat",
            exerciseIDSnapshot: "dumbbell.goblet_squat",
            reps: 10,
            weightKilograms: 12,
            order: 0
        )
        squatSet.session = yesterdayWorkout
        squatSet.individuallyRecorded = true
        context.insert(squatSet)
        for (order, reps, weight) in [(2, 10, 12.0), (3, 8, 12.0)] {
            let set = ExerciseSet(exerciseName: "Goblet squat", exerciseIDSnapshot: "dumbbell.goblet_squat", reps: reps, weightKilograms: weight, order: order)
            set.individuallyRecorded = true
            set.session = yesterdayWorkout
            context.insert(set)
        }
        for (offset, load) in [(21, 8.0), (14, 10.0), (7, 12.0)] {
            let workout = WorkoutSession(date: calendar.date(byAdding: .day, value: -offset, to: now) ?? now, type: "Full-body strength", durationMinutes: 34, perceivedEffort: 6)
            context.insert(workout)
            for order in 0..<3 {
                let set = ExerciseSet(exerciseName: "Goblet squat", exerciseIDSnapshot: "dumbbell.goblet_squat", reps: 10 - order, weightKilograms: load, order: order)
                set.individuallyRecorded = true
                set.session = workout
                context.insert(set)
            }
        }
        let pushUpSet = ExerciseSet(
            exerciseName: "Push-up",
            exerciseIDSnapshot: "bodyweight.push_up",
            reps: 12,
            order: 1
        )
        pushUpSet.session = yesterdayWorkout
        context.insert(pushUpSet)

        // A saved plan ready to review.
        let plan = WorkoutPlan(
            title: "Full-body reset",
            goalText: "Build strength",
            notes: "Keep rests short.",
            estimatedDurationMinutes: 35,
            targetEffort: 6,
            source: .assistant
        )
        context.insert(plan)
        context.insert(
            WorkoutStep(
                order: 0,
                type: .warmUp,
                title: "Joint circles",
                instruction: "Loosen shoulders, hips and ankles.",
                durationSeconds: 120,
                plan: plan
            )
        )
        context.insert(
            WorkoutStep(
                order: 1,
                type: .exercise,
                exerciseIDSnapshot: "dumbbell.goblet_squat",
                title: "Goblet squat",
                instruction: "Lower with control and keep the heels grounded.",
                sets: 3,
                reps: 10,
                targetWeightKilograms: 14,
                restSeconds: 60,
                plan: plan
            )
        )
        context.insert(
            WorkoutStep(
                order: 2,
                type: .exercise,
                exerciseIDSnapshot: "dumbbell.bent_over_row",
                title: "Bent-over row",
                instruction: "Pull toward the ribs without shrugging.",
                sets: 3,
                reps: 10,
                restSeconds: 60,
                equipmentNameSnapshot: "Pair of dumbbells",
                plan: plan
            )
        )

        // A resumable active workout mid-execution.
        let session = ActiveWorkoutSession(
            startedAt: calendar.date(byAdding: .minute, value: -14, to: now) ?? now,
            status: .inProgress,
            titleSnapshot: "Full-body reset",
            goalSnapshot: "Build strength",
            locationNameSnapshot: "Home",
            targetEffortSnapshot: 6,
            currentStepIndex: 1,
            activeSegmentStartedAt: now.addingTimeInterval(-14 * 60)
        )
        context.insert(session)
        context.insert(
            ActiveWorkoutStep(
                order: 0,
                type: .warmUp,
                title: "Joint circles",
                instruction: "Loosen shoulders, hips and ankles.",
                plannedDurationSeconds: 120,
                status: .completed,
                session: session
            )
        )
        let current = ActiveWorkoutStep(
            order: 1, type: .exercise,
            exerciseIDSnapshot: "dumbbell.goblet_squat",
            title: "Goblet squat",
            instruction: "Lower with control and keep the heels grounded.",
            plannedSets: 3, plannedReps: 10,
            plannedWeightKilograms: 14, plannedRestSeconds: 60,
            status: .active, session: session
        )
        do { try current.recordConfirmedSet(reps: 10, weight: 14) }
        catch { assertionFailure("Could not encode the synthetic workout set.") }
        current.completedSets = 1
        current.actualReps = 8
        current.actualWeightKilograms = 14
        context.insert(current)
        if ProcessInfo.processInfo.arguments.contains("-nell-rest-demo") {
            session.restStartedAt = now.addingTimeInterval(-12)
            session.restDurationSeconds = 60
            session.restEndsAt = now.addingTimeInterval(48)
        }
        context.insert(
            ActiveWorkoutStep(
                order: 2,
                type: .exercise,
                exerciseIDSnapshot: "dumbbell.bent_over_row",
                title: "Bent-over row",
                instruction: "Pull toward the ribs without shrugging.",
                plannedSets: 3,
                plannedReps: 10,
                plannedRestSeconds: 60,
                session: session
            )
        )

        if ProcessInfo.processInfo.arguments.contains("-nell-no-active-workout-demo") {
            session.statusRaw = ActiveWorkoutStatus.completed.rawValue
            session.completedAt = now
            session.activeSegmentStartedAt = nil
        }

        try? context.save()
    }

    /// Pre-populated transcript for the conversation screenshots. Never sends
    /// anything to a model service.
    @MainActor
    static func demoChatItems() -> [ChatItem] {
        if ProcessInfo.processInfo.arguments.contains("-nell-empty-chat") { return [] }
        let meal = MealProposal(
            description: "Two eggs and toast",
            items: [
                MealItemBreakdown(
                    food: "Eggs",
                    quantity: "2 large",
                    grams: 100,
                    calories: 143,
                    proteinGrams: 12.6,
                    carbsGrams: 0.7,
                    fatGrams: 9.5
                ),
                MealItemBreakdown(
                    food: "Toast",
                    quantity: "2 slices",
                    grams: 56,
                    calories: 154,
                    proteinGrams: 5,
                    carbsGrams: 27,
                    fatGrams: 2
                ),
            ],
            calories: 297,
            proteinGrams: 17.6,
            carbsGrams: 27.7,
            fatGrams: 11.5,
            confidence: "medium"
        )
        let mealProposal = ChatProposal(kind: .meal(meal))
        mealProposal.status = .saved

        return [
            .user(UUID(), "I had two eggs and toast"),
            .assistant(
                UUID(),
                "Logged that as **two eggs and toast** — about 297 kcal with 18 g of protein. It is saved to today's nutrition overview."
            ),
            .proposal(mealProposal),
            .assistant(
                UUID(),
                "Your check-in showed solid energy today. If you want a small next step, I can draft a short session for your home dumbbells."
            ),
        ]
    }
}
#endif
