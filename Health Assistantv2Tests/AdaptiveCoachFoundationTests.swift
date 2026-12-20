import Foundation
import Testing
@testable import Health_Assistantv2

@MainActor
struct AdaptiveCoachFoundationTests {
    @Test func currentProfileIsSingletonByConvention() throws {
        let controller = PersistenceController(inMemory: true)
        let repo = HealthDataRepository(context: controller.container.mainContext)

        let first = try repo.currentProfile()
        var edit = NellEdit(NellProfileDraft(first))
        edit.draft.primaryGoalRaw = CoachGoal.buildStrength.rawValue
        try repo.saveProfile(edit)

        let second = try repo.currentProfile()

        #expect(first.id == second.id)
        #expect(second.primaryGoal == .buildStrength)
    }

    @Test func profileSnapshotContainsOnlyConfirmedNonArchivedConsiderations() throws {
        let controller = PersistenceController(inMemory: true)
        let repo = HealthDataRepository(context: controller.container.mainContext)

        let profile = try repo.currentProfile()
        var edit = NellEdit(NellProfileDraft(profile))
        edit.draft.primaryGoalRaw = CoachGoal.returnToSport.rawValue
        edit.draft.experienceLevelRaw = CoachExperienceLevel.intermediate.rawValue
        edit.draft.preferredActivitiesText = "Tennis, Cycling"
        try repo.saveProfile(edit)

        let active = HealthConsideration(
            title: "Left knee",
            bodyArea: .knee,
            side: .left,
            category: .previousSurgery,
            userDescription: "Previous surgery and sometimes feels less stable under fatigue."
        )
        try repo.addConsideration(active)

        let archived = HealthConsideration(
            title: "Old ankle note",
            bodyArea: .ankle,
            side: .right,
            category: .previousInjury,
            userDescription: "No longer relevant.",
            status: .archived
        )
        try repo.addConsideration(archived)

        let snapshot = try #require(repo.healthProfileSnapshot())

        #expect(snapshot.goal == CoachGoal.returnToSport.displayName)
        #expect(snapshot.preferredActivities == ["Tennis", "Cycling"])
        #expect(snapshot.considerations.count == 1)
        #expect(snapshot.considerations.first?.title == "Left knee")
        #expect(snapshot.considerations.first?.userReported == true)
    }

    @Test func workoutLocationSnapshotExcludesUnavailableEquipment() throws {
        let controller = PersistenceController(inMemory: true)
        let repo = HealthDataRepository(context: controller.container.mainContext)

        let home = WorkoutLocation(
            name: "Home",
            category: .home,
            spaceLimitations: "Limited floor space"
        )
        try repo.addLocation(home)
        try repo.addEquipment(
            EquipmentItem(name: "Foam balance pad", category: .foamBalancePad),
            to: home
        )
        try repo.addEquipment(
            EquipmentItem(
                name: "Heavy resistance band",
                category: .longResistanceBands,
                isAvailable: false
            ),
            to: home
        )

        let snapshots = repo.workoutLocationSnapshots()
        let snapshot = try #require(snapshots.first)

        #expect(snapshots.count == 1)
        #expect(snapshot.name == "Home")
        #expect(snapshot.spaceLimitations == "Limited floor space")
        #expect(snapshot.equipment.count == 1)
        #expect(snapshot.equipment.first?.name == "Foam balance pad")
        #expect(snapshot.equipment.first?.capability == EquipmentCapability.balance.rawValue)
    }

    @Test func archivedLocationsAreExcludedFromAssistantSnapshot() throws {
        let controller = PersistenceController(inMemory: true)
        let repo = HealthDataRepository(context: controller.container.mainContext)

        let home = WorkoutLocation(name: "Home", category: .home)
        let formerGym = WorkoutLocation(name: "Former gym", category: .gym)
        try repo.addLocation(home)
        try repo.addLocation(formerGym)
        var edit = NellEdit(NellLocationDraft(formerGym))
        edit.draft.isActive = false
        try repo.saveLocation(edit)

        let snapshots = repo.workoutLocationSnapshots()

        #expect(snapshots.map(\.name) == ["Home"])
    }

    @Test func bodyMetricTrendUsesLatestEntryAndThirtyDayComparison() throws {
        let controller = PersistenceController(inMemory: true)
        let repo = HealthDataRepository(context: controller.container.mainContext)
        let calendar = Calendar(identifier: .gregorian)
        let latestDate = Date.now.addingTimeInterval(-86_400)
        let earlierDate = try #require(calendar.date(byAdding: .day, value: -35, to: latestDate))

        try repo.addBodyMetricChecked(
            BodyMetricEntry(
                timestamp: earlierDate,
                weightKilograms: 80,
                heightCentimeters: 180
            )
        )
        try repo.addBodyMetricChecked(
            BodyMetricEntry(
                timestamp: latestDate,
                weightKilograms: 78.5,
                heightCentimeters: 180
            )
        )

        let trend = try #require(repo.bodyMetricTrendSnapshot())

        #expect(trend.latestDate == latestDate)
        #expect(trend.latestWeightKilograms == 78.5)
        #expect(trend.weightChangeKilograms30Days == -1.5)
    }
}
