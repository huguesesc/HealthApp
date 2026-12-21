import Foundation
import SwiftData

// MARK: - Plain assistant snapshots

struct HealthConsiderationSnapshot: Codable, Equatable {
    var title: String
    var bodyArea: String
    var side: String
    var category: String
    var description: String
    var approximateWhen: String?
    var userGuidance: String?
    var userReported: Bool
}

struct BodyMetricTrendSnapshot: Codable, Equatable {
    var latestDate: Date
    var latestWeightKilograms: Double?
    var latestHeightCentimeters: Double?
    var latestWeightDate: Date?
    var latestHeightDate: Date?
    var comparisonWeightDate: Date?
    var weightChangeKilograms: Double?
    var healthImportsMayBeStale: Bool? = nil

    static func valid(_ value: Double?) -> Bool {
        guard let value else { return false }
        return value.isFinite && value > 0 && value <= 1_000_000
    }

    /// Use the nearest available baseline at least 30 calendar days earlier.
    static func trend(entries: [BodyMetricEntry], calendar: Calendar) -> Self? {
        // Health aggregates use midnight as a day key. On an exact tie,
        // prefer the user's own measurement regardless of fetch order.
        func earlier(_ lhs: BodyMetricEntry, _ rhs: BodyMetricEntry) -> Bool {
            if lhs.timestamp != rhs.timestamp { return lhs.timestamp < rhs.timestamp }
            return lhs.sourceRaw == BodyMetricSource.healthKit.rawValue && rhs.sourceRaw == BodyMetricSource.manual.rawValue
        }
        let weights = entries.filter { valid($0.weightKilograms) }
        let weight = weights.max(by: earlier)
        let height = entries.filter { valid($0.heightCentimeters) }.max(by: earlier)
        guard let latest = [weight?.timestamp, height?.timestamp].compactMap({ $0 }).max() else { return nil }

        var comparison: BodyMetricEntry?
        if let weight, let cutoff = calendar.date(byAdding: .day, value: -30, to: weight.timestamp) {
            let lastDay = calendar.startOfDay(for: cutoff)
            comparison = weights.filter { calendar.startOfDay(for: $0.timestamp) <= lastDay }
                .max(by: earlier)
        }
        var change: Double?
        if let latestWeight = weight?.weightKilograms, let earlier = comparison?.weightKilograms {
            change = latestWeight - earlier
        }
        let imported = [weight, height, comparison].contains { $0?.sourceRaw == BodyMetricSource.healthKit.rawValue }
        return Self(latestDate: latest, latestWeightKilograms: weight?.weightKilograms,
                    latestHeightCentimeters: height?.heightCentimeters,
                    latestWeightDate: weight?.timestamp, latestHeightDate: height?.timestamp,
                    comparisonWeightDate: comparison?.timestamp, weightChangeKilograms: change,
                    healthImportsMayBeStale: imported ? true : nil)
    }
}

struct HealthProfileSnapshot: Codable, Equatable {
    var goal: String
    var goalDetail: String?
    var experienceLevel: String
    var preferredActivities: [String]
    var weeklyTrainingDays: Int?
    var preferredSessionMinutes: Int?
    var generalPreferences: String?
    var considerations: [HealthConsiderationSnapshot]
    var bodyMetricTrend: BodyMetricTrendSnapshot?
    // Sent only after an explicit, separate opt-in. Cycle logs are never part of
    // the assistant snapshot. Optional defaults preserve existing callers.
    var sexForHealthContext: String? = nil
    var approximateAge: Int? = nil
}

struct EquipmentSnapshot: Codable, Equatable {
    var name: String
    var category: String
    var capability: String
    var quantity: Int
    var minimumWeightKilograms: Double?
    var maximumWeightKilograms: Double?
    var resistanceDescription: String?
    var notes: String?
}

struct WorkoutLocationSnapshot: Codable, Equatable {
    var name: String
    var category: String
    var notes: String?
    var spaceLimitations: String?
    var equipment: [EquipmentSnapshot]
}

extension CheckedWriteRollback {
    // Shared by the profile editors and onboarding. Preserve nil choices and
    // unknown raw values that aren't represented in their value drafts.
    func captureProfile(_ profile: HealthProfile) {
        capture(profile, \.updatedAt)
        capture(profile, \.unitSystemRaw, \.primaryGoalRaw, \.experienceLevelRaw)
        capture(profile, \.goalDetail, \.preferredActivitiesText, \.generalPreferences, \.notes)
        capture(profile, \.weeklyTrainingDays, \.preferredSessionMinutes, \.birthYear)
        capture(profile, \.sexForHealthRaw, \.birthDateKey)
        capture(profile, \.sharePersonalHealthContext, \.cycleTrackingEnabled)
    }

    func captureConsideration(_ entry: HealthConsideration) {
        capture(entry, \.updatedAt)
        capture(entry, \.title, \.bodyAreaRaw, \.sideRaw, \.categoryRaw, \.userDescription, \.statusRaw, \.sourceRaw)
        capture(entry, \.approximateWhen, \.userGuidance)
        capture(entry, \.confirmedByUser)
    }

    fileprivate func captureLocation(_ location: WorkoutLocation) {
        capture(location, \.name, \.categoryRaw)
        capture(location, \.notes, \.spaceLimitations)
        capture(location, \.isActive)
        capture(location, \.updatedAt)
        captureChildren(location, \.equipment, inverse: \EquipmentItem.location)
        for item in location.equipment {
            capture(item, \.name, \.categoryRaw)
            capture(item, \.quantity)
            capture(item, \.minWeightKilograms, \.maxWeightKilograms)
            capture(item, \.resistanceDescription, \.notes)
            capture(item, \.isAvailable)
            capture(item, \.updatedAt)
        }
    }
}

// MARK: - Adaptive coach repository

extension HealthDataRepository {
    // MARK: Profile

    /// Fetches the existing profile or creates the one local profile used by the app.
    /// Read-only assistant tools deliberately use `existingProfile()` instead.
    @discardableResult
    func currentProfile() throws -> HealthProfile {
        if let existing = try existingProfileChecked() { return existing }
        return try checkedWrite { _ in
            let profile = HealthProfile()
            context.insert(profile)
            return profile
        }
    }

    func existingProfile() -> HealthProfile? {
        try? existingProfileChecked()
    }

    /// A failed read must never be treated as permission to insert a new profile.
    func existingProfileChecked() throws -> HealthProfile? {
        try context.fetch(
            FetchDescriptor<HealthProfile>(
                sortBy: [SortDescriptor(\HealthProfile.createdAt, order: .forward)]
            )
        ).first
    }

    func saveProfile(_ edit: NellEdit<NellProfileDraft>) throws {
        guard edit.isDirty else { return }
        let draft = edit.draft
        try draft.validate()
        try checkedWrite { rollback in
            let existing = try editorRecord(edit, fetch: {
                try HealthDataRepository(context: $0).existingProfileChecked()
            }, snapshot: { NellProfileDraft($0) })
            let profile = existing ?? HealthProfile()
            if let existing { rollback.captureProfile(existing) }
            else { context.insert(profile) }
            let original = edit.original
            if draft.unitSystemRaw != original.unitSystemRaw { profile.unitSystemRaw = draft.unitSystemRaw }
            if draft.primaryGoalRaw != original.primaryGoalRaw { profile.primaryGoalRaw = draft.primaryGoalRaw }
            if draft.goalDetail != original.goalDetail {
                profile.goalDetail = draft.goalDetail.editorText(replacing: profile.goalDetail)
            }
            if draft.experienceLevelRaw != original.experienceLevelRaw {
                profile.experienceLevelRaw = draft.experienceLevelRaw
            }
            if draft.preferredActivitiesText != original.preferredActivitiesText {
                profile.preferredActivitiesText = draft.preferredActivitiesText.editorText(replacing: profile.preferredActivitiesText)
            }
            if draft.weeklyTrainingDays != original.weeklyTrainingDays {
                profile.weeklyTrainingDays = draft.weeklyTrainingDays
            }
            if draft.preferredSessionMinutes != original.preferredSessionMinutes {
                profile.preferredSessionMinutes = draft.preferredSessionMinutes
            }
            if draft.generalPreferences != original.generalPreferences {
                profile.generalPreferences = draft.generalPreferences.editorText(replacing: profile.generalPreferences)
            }
            if draft.notes != original.notes { profile.notes = draft.notes.editorText(replacing: profile.notes) }
            profile.updatedAt = .now
        }
    }

    // MARK: User-reported considerations

    func addConsideration(_ consideration: HealthConsideration) throws {
        try checkedWrite { rollback in
            if consideration.modelContext != nil { rollback.captureConsideration(consideration) }
            consideration.updatedAt = .now
            consideration.confirmedByUser = true
            consideration.sourceRaw = HealthConsiderationSource.userEntered.rawValue
            context.insert(consideration)
            context.insert(ActivityEvent(type: .privateEntryLogged))
        }
    }

    func updateConsideration(_ consideration: HealthConsideration, edit: () -> Void) throws {
        try checkedWrite { rollback in
            guard consideration.modelContext === context else {
                throw NellDraftError("This consideration is no longer available. Review your saved records.")
            }
            rollback.captureConsideration(consideration)
            edit()
            consideration.updatedAt = .now
        }
    }

    func archiveConsideration(_ consideration: HealthConsideration) throws {
        try updateConsideration(consideration) {
            consideration.statusRaw = HealthConsiderationStatus.archived.rawValue
        }
    }

    func activeConsiderations() -> [HealthConsideration] {
        allConsiderations().filter {
            $0.status != .archived && $0.confirmedByUser
        }
    }

    func allConsiderations() -> [HealthConsideration] {
        fetchCoachModels(
            FetchDescriptor<HealthConsideration>(
                sortBy: [SortDescriptor(\HealthConsideration.updatedAt, order: .reverse)]
            )
        )
    }

    // MARK: Body metrics

    func addBodyMetricChecked(_ entry: BodyMetricEntry) throws {
        try checkedWrite { _ in
            try NellMeasurementDraft.validate(entry)
            context.insert(entry)
            context.insert(ActivityEvent(type: .privateEntryLogged))
        }
    }

    func recentBodyMetrics(limit: Int = 90) -> [BodyMetricEntry] {
        Array(
            fetchCoachModels(
                FetchDescriptor<BodyMetricEntry>(
                    sortBy: [SortDescriptor(\BodyMetricEntry.timestamp, order: .reverse)]
                )
            ).prefix(max(limit, 0))
        )
    }

    func latestBodyMetric() -> BodyMetricEntry? {
        recentBodyMetrics(limit: 1).first
    }

    // MARK: Workout locations and equipment

    func saveLocation(_ edit: NellEdit<NellLocationDraft>) throws {
        guard edit.isDirty else { return }
        let draft = edit.draft
        try draft.validate()
        let changes = try draft.equipment
            .filter { !edit.original.equipment.contains($0) }
            .map { ($0, try $0.weights()) }
        try checkedWrite { rollback in
            let existing = try editorRecord(edit, fetch: { context -> WorkoutLocation? in
                guard let id = edit.original.id else { return nil }
                return try context.fetch(FetchDescriptor<WorkoutLocation>()).first { $0.id == id }
            }, snapshot: { NellLocationDraft($0) })
            let location = existing ?? WorkoutLocation(name: draft.name.trimmed)
            if let existing { rollback.captureLocation(existing) }
            else { context.insert(location) }
            if draft.name != edit.original.name { location.name = draft.name.trimmed }
            location.categoryRaw = draft.categoryRaw
            location.notes = draft.notes.editorText(replacing: location.notes)
            location.spaceLimitations = draft.spaceLimitations.editorText(replacing: location.spaceLimitations)
            location.isActive = draft.isActive
            location.updatedAt = .now

            let previous = location.equipment
            let retained = Set(draft.equipment.map(\.id))
            for item in previous where !retained.contains(item.id) {
                context.delete(item)
            }
            for (row, weights) in changes {
                let current = previous.first { $0.id == row.id }
                let item = current ?? EquipmentItem(id: row.id, name: row.name.trimmed)
                if current == nil {
                    context.insert(item)
                    item.location = location
                }
                if item.name != row.name { item.name = row.name.trimmed }
                item.categoryRaw = row.categoryRaw
                item.quantity = row.quantity
                item.minWeightKilograms = weights.minimum
                item.maxWeightKilograms = weights.maximum
                item.resistanceDescription = row.resistance.editorText(replacing: item.resistanceDescription)
                item.isAvailable = row.isAvailable
                item.notes = row.notes.editorText(replacing: item.notes)
                item.updatedAt = .now
            }
        }
    }

    func activeLocations() -> [WorkoutLocation] {
        allLocations().filter(\.isActive)
    }

    func allLocations() -> [WorkoutLocation] {
        fetchCoachModels(
            FetchDescriptor<WorkoutLocation>(
                sortBy: [SortDescriptor(\WorkoutLocation.updatedAt, order: .reverse)]
            )
        )
    }

    // MARK: Compact AI context

    /// A read-only snapshot. It never creates a profile or mutates the store.
    func healthProfileSnapshot() -> HealthProfileSnapshot? {
        guard let profile = existingProfile() else { return nil }

        let considerationSnapshots = activeConsiderations().map {
            HealthConsiderationSnapshot(
                title: $0.title,
                bodyArea: $0.bodyArea.displayName,
                side: $0.side.displayName,
                category: $0.category.displayName,
                description: $0.userDescription,
                approximateWhen: $0.approximateWhen,
                userGuidance: $0.userGuidance,
                userReported: true
            )
        }

        return HealthProfileSnapshot(
            goal: profile.primaryGoal.displayName,
            goalDetail: profile.goalDetail,
            experienceLevel: profile.experienceLevel.displayName,
            preferredActivities: profile.preferredActivities,
            weeklyTrainingDays: profile.weeklyTrainingDays,
            preferredSessionMinutes: profile.preferredSessionMinutes,
            generalPreferences: profile.generalPreferences,
            considerations: considerationSnapshots,
            bodyMetricTrend: bodyMetricTrendSnapshot(),
            sexForHealthContext: profile.sharePersonalHealthContext == true
                ? profile.sexForHealth.shareableValue : nil,
            approximateAge: profile.sharePersonalHealthContext == true
                ? NellPersonalHealthDraft.approximateAge(birthYear: profile.birthYear) : nil
        )
    }

    func workoutLocationSnapshots() -> [WorkoutLocationSnapshot] {
        activeLocations().map { location in
            WorkoutLocationSnapshot(
                name: location.name,
                category: location.category.displayName,
                notes: location.notes,
                spaceLimitations: location.spaceLimitations,
                equipment: location.equipment
                    .filter(\.isAvailable)
                    .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                    .map {
                        EquipmentSnapshot(
                            name: $0.name,
                            category: $0.category.displayName,
                            capability: $0.capability.rawValue,
                            quantity: $0.quantity,
                            minimumWeightKilograms: $0.minWeightKilograms,
                            maximumWeightKilograms: $0.maxWeightKilograms,
                            resistanceDescription: $0.resistanceDescription,
                            notes: $0.notes
                        )
                    }
            )
        }
    }

    func bodyMetricTrendSnapshot() -> BodyMetricTrendSnapshot? {
        BodyMetricTrendSnapshot.trend(entries: fetchCoachModels(FetchDescriptor<BodyMetricEntry>()),
                                      calendar: calendar)
    }

    // MARK: Helpers

    private func fetchCoachModels<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) -> [T] {
        (try? context.fetch(descriptor)) ?? []
    }
}
