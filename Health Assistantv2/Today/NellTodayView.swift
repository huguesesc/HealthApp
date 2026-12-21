import SwiftData
import SwiftUI

struct NellTodayView: View {
    @State private var reference = Date.now

    @Query(sort: \Meal.timestamp, order: .reverse) private var meals: [Meal]
    @Query(sort: \WorkoutSession.date, order: .reverse) private var workouts: [WorkoutSession]
    @Query(sort: \SleepEntry.date, order: .reverse) private var sleeps: [SleepEntry]
    @Query(sort: \DailyCheckIn.date, order: .reverse) private var checkIns: [DailyCheckIn]
    @Query(sort: \DailyRollup.date, order: .reverse) private var rollups: [DailyRollup]
    @Query(sort: \ActivityEvent.timestamp, order: .reverse) private var events: [ActivityEvent]
    @Query(sort: \ActiveWorkoutSession.updatedAt, order: .reverse) private var activeSessions: [ActiveWorkoutSession]
    @Query(sort: \HealthProfile.createdAt, order: .forward) private var profiles: [HealthProfile]

    var body: some View {
        NellTodayContent(
            today: NellDailyRollupBuilder(on: reference, calendar: .current, meals: meals,
                workouts: workouts, sleeps: sleeps, checkIns: checkIns, rollups: rollups),
            streak: RewardsEngine().headlineStreak(in: events),
            resumableSession: ActiveWorkoutSession.resumeOrder(activeSessions).first,
            cycleEnabled: profiles.first?.isCycleTrackingEnabled == true
        )
        .refreshCalendarDate($reference)
    }
}

private struct NellTodayContent: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage("nell.profile.displayName") private var displayName = ""
    let today: NellDailyRollupBuilder
    let streak: Int
    let resumableSession: ActiveWorkoutSession?
    let cycleEnabled: Bool

    var body: some View {
        NellScreen {
            greetingHeader

            if let session = resumableSession {
                resumeCard(session)
            }

            if checkInToday == nil {
                quickCheckIn
            }

            dailyOverview

            if cycleEnabled {
                NellCycleTodayCard()
            }

            if checkInToday != nil {
                quickCheckIn
            }

            if resumableSession == nil, checkInToday != nil {
                NellCoachSuggestionCard(
                    title: "Nell's observation",
                    message: observationText
                )
            }

            insightCard
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NellSettingsLogoButton()
            }
        }
    }

    private var greetingHeader: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.md) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(greetingTitle)
                    .font(Theme.FontToken.largeScreenTitle)
                    .foregroundStyle(NellPalette.textPrimary)

                Text(Date.now, format: .dateTime.weekday(.wide).month(.wide).day())
                    .font(Theme.FontToken.secondaryBody)
                    .foregroundStyle(NellPalette.textSecondary)

                Text(todayHeadline)
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.primary)
            }

            Spacer(minLength: Theme.Spacing.xs)

            if !dynamicTypeSize.isAccessibilitySize {
                NellMascotView(pose: .wave)
                    .frame(width: 80, height: 80)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var health: HealthSync { .shared }

    private var dailyOverview: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            NellSectionHeader(
                title: "Daily Overview",
                subtitle: health.isAvailable ? "Apple Health · \(health.message)" : health.message
            )

            LazyVGrid(
                columns: dynamicTypeSize.isAccessibilitySize
                    ? [GridItem(.flexible())]
                    : [GridItem(.flexible()), GridItem(.flexible())],
                spacing: Theme.Spacing.sm
            ) {
                NellMetricTile(
                    title: "Energy",
                    value: energyValue,
                    detail: checkInToday?.energy == nil ? "Energy not recorded" : "Self-reported today",
                    systemImage: "bolt.heart",
                    tint: NellPalette.primary
                )
                NellMetricTile(
                    title: "Sleep",
                    value: sleepValue,
                    detail: sleepDetail,
                    systemImage: "moon.fill",
                    tint: NellPalette.sleep
                )
                NellMetricTile(
                    title: "Steps",
                    value: stepsValue,
                    detail: todayRollup?.healthStepCount == nil ? "No steps available" : health.detail(for: .steps, day: today.day),
                    systemImage: "figure.walk",
                    tint: NellPalette.nutrition
                )
                NellMetricTile(
                    title: "Meals",
                    value: "\(mealsToday.count)",
                    detail: calorieMetric.total == nil
                        ? "Calories not recorded"
                        : "\(calorieMetric.formatted(unit: "kcal")) · \(calorieMetric.coverageLabel)",
                    systemImage: "fork.knife",
                    tint: NellPalette.amberInk
                )
            }
            if let count = todayRollup?.healthWorkoutCount, count > 0 {
                Text("Logged workouts · \(workoutsToday.count)\nApple Health workouts · \(count)\n"
                    + health.detail(for: .workouts, day: today.day)
                    + (workoutsToday.isEmpty ? "" : ". These may overlap."))
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textSecondary)
            }
        }
    }

    private var quickCheckIn: some View {
        NavigationLink { CheckInView() } label: {
            NellCard {
                HStack(spacing: Theme.Spacing.md) {
                    Image(systemName: checkInToday == nil ? "face.smiling" : "checkmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(checkInToday == nil ? NellPalette.primary : NellPalette.nutrition)

                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                        Text(checkInToday == nil ? "Quick check-in" : "Today's check-in")
                            .font(Theme.FontToken.cardTitle)
                            .foregroundStyle(NellPalette.textPrimary)
                        Text(checkInSummary)
                            .font(Theme.FontToken.secondaryBody)
                            .foregroundStyle(NellPalette.textSecondary)
                            .lineLimit(2)
                    }

                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(NellPalette.textTertiary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var insightCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            NellSectionHeader(title: "Insights")

            NellCard {
                HStack(alignment: .top, spacing: Theme.Spacing.md) {
                    Image(systemName: streak > 0 ? "flame.fill" : "leaf.fill")
                        .font(.title2)
                        .foregroundStyle(streak > 0 ? NellPalette.amber : NellPalette.primary)

                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        Text(streakTitle(streak))
                            .font(Theme.FontToken.cardTitle)
                            .foregroundStyle(NellPalette.textPrimary)
                        if let summary = today.currentSummary {
                            Text(summary)
                                .font(Theme.FontToken.secondaryBody)
                                .foregroundStyle(NellPalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Generated from today's logs by the assistant; values come from your records.")
                                .font(Theme.FontToken.caption)
                                .foregroundStyle(NellPalette.textTertiary)
                        } else {
                            Text(fallbackInsight)
                                .font(Theme.FontToken.secondaryBody)
                                .foregroundStyle(NellPalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func resumeCard(_ session: ActiveWorkoutSession) -> some View {
        NavigationLink { NellActiveWorkoutContainerView(session: session) } label: {
            NellFeaturedCard(tint: NellPalette.training) {
                HStack(spacing: Theme.Spacing.md) {
                    WorkoutMotionView(
                        title: session.currentStep?.title ?? session.titleSnapshot,
                        type: session.currentStep?.type,
                        presentation: .compact
                    )
                    .frame(width: 66)

                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        NellStatusChip(
                            title: session.status.displayName,
                            tone: session.status == .paused ? .attention : .positive
                        )
                        Text(session.titleSnapshot)
                            .font(Theme.FontToken.cardTitle)
                            .foregroundStyle(NellPalette.textPrimary)
                        Text("\(Int(session.progressFraction * 100))% resolved · \(elapsedLabel(session.elapsedSeconds()))")
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                    }

                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(NellPalette.textTertiary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("today.resume")
        .accessibilityHint("Continue your saved workout")
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: return "Good morning"
        case 12..<18: return "Good afternoon"
        default: return "Good evening"
        }
    }

    private var greetingTitle: String {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? greeting : "\(greeting), \(name)"
    }

    private var todayHeadline: String {
        if resumableSession != nil { return "Your saved workout is ready." }
        if checkInToday == nil { return "Make time for a short check-in." }
        return "Your day at a glance."
    }

    private var mealsToday: [Meal] { today.meals }
    private var workoutsToday: [WorkoutSession] { today.workouts }
    private var checkInToday: DailyCheckIn? { today.checkIn }
    private var todayRollup: DailyRollup? { today.stored }

    private var calorieMetric: NellNutritionMetric {
        NellNutritionMetric(mealsToday.map { $0.calories.map(Double.init) })
    }

    private var energyValue: String {
        guard let energy = checkInToday?.energy else { return "—" }
        return "\(energy)/5"
    }

    private var sleepValue: String {
        if let hours = today.sleep?.recordedHours { return String(format: "%.1f h", hours) }
        if let healthSleep = todayRollup?.healthSleepHours {
            return String(format: "%.1f h", healthSleep)
        }
        guard let sleep = today.sleep else { return "—" }
        if let quality = sleep.perceivedQuality { return "\(quality)/5" }
        return "Logged"
    }

    private var sleepDetail: String {
        if let hours = todayRollup?.healthSleepHours {
            let source = health.detail(for: .sleep, day: today.day)
            guard today.sleep?.recordedHours != nil else { return source }
            return "Logged for today\n" + String(format: "%.1f h · ", hours) + source
        }
        return today.sleep == nil ? "No sleep logged today" : "Logged for today"
    }

    private var stepsValue: String {
        guard let steps = todayRollup?.healthStepCount else { return "—" }
        return steps.formatted(.number.grouping(.automatic))
    }

    private var checkInSummary: String {
        guard let checkInToday else {
            return "Record energy, mood, soreness, focus and stress."
        }
        var parts: [String] = []
        if let energy = checkInToday.energy { parts.append("Energy \(energy)/5") }
        if let mood = checkInToday.mood { parts.append("Mood \(mood)/5") }
        if let stress = checkInToday.stress { parts.append("Stress \(stress)/5") }
        return parts.isEmpty ? "Saved for today." : parts.joined(separator: " · ")
    }

    private var observationText: String {
        if let session = resumableSession {
            return "You have \(session.titleSnapshot) in progress. Continue from the saved step when you are ready."
        }
        if checkInToday == nil {
            return "There is no check-in for today yet. A quick self-report gives Nell better context without making a diagnosis."
        }
        if workoutsToday.isEmpty, (todayRollup?.healthWorkoutCount ?? 0) == 0, (todayRollup?.healthExerciseMinutes ?? 0) == 0 {
            return "No workout or Apple Health exercise minutes are recorded today. Rest may be appropriate, or you can choose a short session in Train."
        }
        if mealsToday.isEmpty {
            return "No meals are logged today. Logging is optional, but it helps the nutrition overview reflect what actually happened."
        }
        return "Today already contains useful context from your logs. Ask Nell to review it or help plan the next small step."
    }

    private var fallbackInsight: String {
        if let workout = workoutsToday.first {
            return "\(workout.type) is recorded for today."
        }
        if let note = checkInToday?.note, !note.isEmpty { return note }
        return "Complete a check-in, meal log, sleep entry or workout to create a more useful daily picture."
    }

    private func streakTitle(_ streak: Int) -> String {
        switch streak {
        case 0: return "No current logging streak"
        case 1: return "1 day logging streak"
        default: return "\(streak) day logging streak"
        }
    }

    private func elapsedLabel(_ seconds: Int) -> String {
        let minutes = max(seconds, 0) / 60
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }
}

#Preview {
    NavigationStack { NellTodayView() }
        .modelContainer(PersistenceController.preview.container)
}
