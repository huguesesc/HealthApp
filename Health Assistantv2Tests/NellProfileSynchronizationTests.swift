import Foundation
import SwiftData
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellProfileSynchronizationTests {
    private enum Failure: Error { case read, save }

    @MainActor
    private struct Store {
        let controller = PersistenceController(inMemory: true)
        var context: ModelContext { controller.container.mainContext }
        let suite = "NellProfileSynchronizationTests.\(UUID().uuidString)"
        let defaults: UserDefaults

        init() throws {
            let name = suite
            defaults = try #require(UserDefaults(suiteName: name))
        }

        func clear() { defaults.removePersistentDomain(forName: suite) }

        var sync: NellOnboardingProfileSynchronizer {
            NellOnboardingProfileSynchronizer(context: context, defaults: defaults)
        }

        var failing: NellOnboardingProfileSynchronizer {
            NellOnboardingProfileSynchronizer(context: context, defaults: defaults,
                                               beforeSave: { _ in throw Failure.save })
        }

        var repo: HealthDataRepository { HealthDataRepository(context: context) }
        var fresh: ModelContext { ModelContext(context.container) }

        func setUp() throws {
            let session = try sync.load(.initial)
            var draft = session.draft
            draft.displayName = "  Alex "
            draft.goals = [.strength, .nutrition]
            draft.trainingContext = .gym
            draft.movementNotes = "  Original note "
            draft.personalHealth.birthYearText = "1995"
            draft.personalHealth.sex = .female
            try sync.synchronize(session.changes(to: draft))
        }
    }

    @Test func onboardingPreferencesPopulateAuthoritativeSwiftDataProfile() throws {
        let store = try Store()
        defer { store.clear() }
        let defaults = store.defaults
        let repository = store.repo
        defaults.set("strength,nutrition", forKey: "nell.profile.goals")
        defaults.set("gym", forKey: "nell.profile.trainingContext")
        defaults.set("Avoid deep knee flexion for now.", forKey: "nell.profile.movementNotes")

        defaults.set(true, forKey: "nell.onboarding.completed")
        let sync = store.sync
        try sync.migrateIfNeeded()

        let profile = try #require(repository.existingProfile())
        #expect(profile.primaryGoal == .buildStrength)
        #expect(profile.goalDetail?.contains("Build strength") == true)
        #expect(profile.goalDetail?.contains("Understand nutrition") == true)
        #expect(profile.generalPreferences?.contains("Mostly at a gym") == true)

        let consideration = try #require(
            repository.allConsiderations().first {
                $0.title == "Onboarding movement considerations"
            }
        )
        #expect(consideration.userDescription == "Avoid deep knee flexion for now.")
        #expect(consideration.confirmedByUser)
        #expect(consideration.status == .active)
        #expect(consideration.sourceRaw == HealthConsiderationSource.onboarding.rawValue)
        #expect(defaults.integer(forKey: "nell.profile.swiftDataMigrationVersion") == 2)
        #expect(defaults.object(forKey: "nell.profile.movementNotes") == nil)
    }

    @Test func migrationDoesNotRepeatedlyOverwriteLaterProfileEdits() throws {
        let store = try Store()
        defer { store.clear() }
        let defaults = store.defaults
        let repository = store.repo
        defaults.set("strength", forKey: "nell.profile.goals")
        defaults.set(true, forKey: "nell.onboarding.completed")
        let sync = store.sync
        try sync.migrateIfNeeded()

        let profile = try #require(repository.existingProfile())
        var edit = NellEdit(NellProfileDraft(profile))
        edit.draft.primaryGoalRaw = CoachGoal.returnToSport.rawValue
        try repository.saveProfile(edit)

        // The former force path replaced returnToSport with improveEndurance.
        defaults.set("fitness", forKey: "nell.profile.goals")
        try sync.migrateIfNeeded()
        let replay = try sync.load(.replay)
        #expect(replay.draft.goals.isEmpty)
        try sync.synchronize(replay.changes(to: replay.draft))
        #expect(profile.primaryGoal == .returnToSport)

        var draft = replay.draft
        draft.goals = [.fitness]
        let changes = replay.changes(to: draft)
        #expect(throws: NellOnboardingError.reviewRequired) {
            try sync.synchronize(changes)
        }
        #expect(profile.primaryGoal == .returnToSport)
        try sync.synchronize(changes, approved: true)
        let reloaded = HealthDataRepository(context: store.fresh)
        #expect(try reloaded.existingProfileChecked()?.primaryGoal == .improveEndurance)
    }

    @Test func initialSetupThenUnchangedReplayPreservesLaterEditsWithoutSaving() throws {
        let store = try Store()
        defer { store.clear() }
        try store.setUp()
        let defaults = store.defaults
        #expect(defaults.bool(forKey: "nell.onboarding.completed"))
        #expect(defaults.string(forKey: "nell.profile.displayName") == "Alex")
        for key in ["nell.profile.goals", "nell.profile.trainingContext", "nell.profile.movementNotes"] {
            #expect(defaults.object(forKey: key) == nil)
        }
        let initial = try store.sync.load(.replay)
        #expect(initial.draft.goals == [.strength, .nutrition])
        #expect(initial.draft.trainingContext == .gym)
        #expect(initial.draft.movementNotes == "Original note")
        #expect(initial.draft.personalHealth.birthYearText == "1995")

        let profile = try #require(try store.repo.existingProfileChecked())
        let note = try #require(store.repo.allConsiderations().first)
        profile.primaryGoalRaw = CoachGoal.custom.rawValue
        profile.goalDetail = "Synthetic event"
        profile.generalPreferences = "Free text\n\nNell onboarding training context: Mostly outdoors"
        profile.notes = "Keep this"
        profile.birthYear = 1992
        profile.sharePersonalHealthContext = true
        note.title = "Renamed"
        note.userDescription = "Custom description"
        note.statusRaw = HealthConsiderationStatus.monitoring.rawValue
        note.userGuidance = "Keep guidance"
        try store.context.save()
        let updated = (profile.updatedAt, note.updatedAt)
        defaults.set("fitness", forKey: "nell.profile.goals")
        defaults.set("home", forKey: "nell.profile.trainingContext")
        defaults.set("Stale", forKey: "nell.profile.movementNotes")
        let replay = try store.sync.load(.replay)
        #expect(replay.draft.goals.isEmpty)
        #expect(replay.goalSummary?.contains("Synthetic event") == true)
        #expect(replay.draft.trainingContext == .outdoors)
        #expect(replay.draft.movementNotes == "Custom description")
        #expect(replay.draft.personalHealth.birthYearText == "1992")
        #expect(replay.draft.personalHealth.shareWithCoach)

        // Even a save attempt would throw here.
        try store.failing.synchronize(replay.changes(to: replay.draft))
        #expect(!store.context.hasChanges)
        #expect(profile.updatedAt == updated.0)
        #expect(note.updatedAt == updated.1)
        #expect(profile.primaryGoal == .custom)
        #expect(profile.goalDetail == "Synthetic event")
        #expect(profile.notes == "Keep this")
        #expect(note.status == .monitoring)
        #expect(note.userGuidance == "Keep guidance")
        #expect(defaults.string(forKey: "nell.profile.movementNotes") == "Stale")
        #expect(try store.fresh.fetchCount(FetchDescriptor<HealthProfile>()) == 1)
        #expect(try store.fresh.fetchCount(FetchDescriptor<HealthConsideration>()) == 1)
    }

    @Test func cancellingAtReviewDiscardsDraftWithoutAnyWrites() throws {
        let store = try Store()
        defer { store.clear() }
        try store.setUp()
        let original = try store.sync.load(.replay)
        let preferences = store.defaults.persistentDomain(forName: store.suite) as NSDictionary?
        do {
            var draft = original.draft
            draft.displayName = "Different"
            draft.goals = [.consistency]
            draft.trainingContext = nil
            draft.personalHealth.shareWithCoach = true
            draft.movementNotes = ""
            let review = original.changes(to: draft)
            #expect(review.requiresReview)
            #expect(review.rows.count == 5)
            #expect(review.rows.contains { $0.proposed == "Archive" })
            // Cancel dismisses the view, dropping the proposal without calling synchronize.
        }
        #expect(!store.context.hasChanges)
        #expect(try store.sync.load(.replay) == original)
        let after = store.defaults.persistentDomain(forName: store.suite) as NSDictionary?
        #expect(after == preferences)
    }

    @Test func reviewedChangesReloadWithoutReplacingCustomGoalOrOtherNotes() throws {
        let store = try Store()
        defer { store.clear() }
        try store.setUp()
        let profile = try #require(try store.repo.existingProfileChecked())
        profile.primaryGoalRaw = CoachGoal.custom.rawValue
        profile.goalDetail = "Personal goal"
        profile.generalPreferences = "Before\n\nNell onboarding training context: Mostly at a gym\nAfter\n"
        let owned = try #require(store.repo.allConsiderations().first)
        owned.title = "Renamed"
        owned.bodyAreaRaw = HealthBodyArea.knee.rawValue
        owned.statusRaw = HealthConsiderationStatus.monitoring.rawValue
        owned.userGuidance = "Existing guidance"
        let other = HealthConsideration(title: "Other", userDescription: "Other text")
        let same = HealthConsideration(title: "Onboarding movement considerations", userDescription: "User text")
        store.context.insert(other)
        store.context.insert(same)
        try store.context.save()
        let replay = try store.sync.load(.replay)
        var draft = replay.draft
        draft.trainingContext = .home
        draft.movementNotes = "Reviewed text"
        draft.personalHealth.birthdayText = "1996-02-29"
        draft.personalHealth.cycleTracking = true
        let changes = replay.changes(to: draft)
        #expect(changes.requiresReview)
        #expect(changes.rows.count == 4)
        try store.sync.synchronize(changes, approved: true)

        let fresh = store.fresh
        let saved = try #require(try fresh.fetch(FetchDescriptor<HealthProfile>()).first)
        #expect(saved.primaryGoal == .custom)
        #expect(saved.goalDetail == "Personal goal")
        #expect(saved.generalPreferences == "Before\n\nNell onboarding training context: Mostly at home\nAfter\n")
        #expect(saved.birthDateKey == "1996-02-29")
        #expect(saved.birthYear == 1996)
        #expect(saved.sharePersonalHealthContext == nil)
        #expect(saved.isCycleTrackingEnabled)
        let notes = try fresh.fetch(FetchDescriptor<HealthConsideration>())
        #expect(notes.count == 3)
        let edited = try #require(notes.first { $0.id == owned.id })
        #expect(edited.userDescription == "Reviewed text")
        #expect(edited.title == "Renamed")
        #expect(edited.bodyArea == .knee)
        #expect(edited.status == .monitoring)
        #expect(edited.userGuidance == "Existing guidance")
        #expect(notes.first { $0.id == other.id }?.userDescription == "Other text")
        #expect(notes.first { $0.id == same.id }?.userDescription == "User text")
    }

    @Test func clearingArchivesOnlyOwnedNoteAndNewInputNeverRevivesIt() throws {
        let store = try Store()
        defer { store.clear() }
        let same = HealthConsideration(title: "Onboarding movement considerations", userDescription: "User text")
        store.context.insert(same)
        try store.context.save()
        try store.setUp()
        let replay = try store.sync.load(.replay)
        let old = try #require(store.repo.allConsiderations().first { $0.id == replay.movementID })
        var cleared = replay.draft
        cleared.movementNotes = "   "
        try store.sync.synchronize(replay.changes(to: cleared), approved: true)
        #expect(old.status == .archived)
        let next = try store.sync.load(.replay)
        #expect(next.draft.movementNotes.isEmpty)
        try store.failing.synchronize(next.changes(to: next.draft))
        var new = next.draft
        new.movementNotes = "Fresh entry"
        try store.sync.synchronize(next.changes(to: new), approved: true)
        #expect(try store.sync.load(.replay).movementID != old.id)
        #expect(old.status == .archived)
        #expect(old.userDescription == "Original note")
        #expect(same.status == .active)
        #expect(same.userDescription == "User text")
        #expect(store.repo.allConsiderations().count == 3)
    }

    @Test func failedMigrationRollsBackBothInsertsAndLeavesLegacyDataForRetry() throws {
        let store = try Store()
        defer { store.clear() }
        let defaults = store.defaults
        defaults.set(true, forKey: "nell.onboarding.completed")
        defaults.set("fitness", forKey: "nell.profile.goals")
        defaults.set("Synthetic note", forKey: "nell.profile.movementNotes")
        let autosave = store.context.autosaveEnabled
        #expect(throws: Failure.self) { try store.failing.migrateIfNeeded() }
        #expect(!store.context.hasChanges)
        #expect(store.context.autosaveEnabled == autosave)
        #expect(try store.fresh.fetchCount(FetchDescriptor<HealthProfile>()) == 0)
        #expect(try store.fresh.fetchCount(FetchDescriptor<HealthConsideration>()) == 0)
        #expect(defaults.object(forKey: "nell.profile.swiftDataMigrationVersion") == nil)
        #expect(defaults.string(forKey: "nell.profile.movementNotes") == "Synthetic note")
        try store.sync.migrateIfNeeded()
        #expect(defaults.integer(forKey: "nell.profile.swiftDataMigrationVersion") == 2)
        #expect(try store.sync.load(.replay).draft.movementNotes == "Synthetic note")
    }

    @Test func failedSetupAndReviewedSaveLeaveDefaultsAndRecordsUnchanged() throws {
        let store = try Store()
        defer { store.clear() }
        let initial = try store.sync.load(.initial)
        var draft = initial.draft
        draft.displayName = "Unsaved"
        draft.personalHealth.birthYearText = "1990"
        draft.movementNotes = "Unsaved note"
        #expect(throws: Failure.self) { try store.failing.synchronize(initial.changes(to: draft)) }
        for key in ["nell.onboarding.completed", "nell.profile.displayName", "nell.profile.swiftDataMigrationVersion"] {
            #expect(store.defaults.object(forKey: key) == nil)
        }
        #expect(try store.sync.load(.initial) == initial)
        try store.setUp()
        let replay = try store.sync.load(.replay)
        #expect(throws: Failure.self) {
            try store.failing.synchronize(replay.changes(to: draft), approved: true)
        }
        #expect(!store.context.hasChanges)
        #expect(try store.sync.load(.replay) == replay)
        let fresh = NellOnboardingProfileSynchronizer(context: store.fresh, defaults: store.defaults)
        #expect(try fresh.load(.replay) == replay)
    }

    @Test func stalePermissionCannotBeReenabledAndReviewedRevocationPersists() throws {
        let store = try Store()
        defer { store.clear() }
        try store.setUp()
        let profile = try #require(try store.repo.existingProfileChecked())
        profile.sharePersonalHealthContext = true
        try store.context.save()
        let stale = try store.sync.load(.replay)
        var draft = stale.draft
        draft.personalHealth.birthYearText = "1996"
        profile.sharePersonalHealthContext = false
        try store.context.save()
        #expect(throws: NellOnboardingError.staleDraft) {
            try store.sync.synchronize(stale.changes(to: draft), approved: true)
        }
        #expect(profile.sharePersonalHealthContext == false)
        #expect(profile.birthYear == 1995)

        profile.sharePersonalHealthContext = true
        try store.context.save()
        let current = try store.sync.load(.replay)
        draft = current.draft
        draft.personalHealth.shareWithCoach = false
        let changes = current.changes(to: draft)
        #expect(changes.rows.first?.proposed == "Off")
        #expect(changes.affectsSharedDemographics)
        #expect(throws: NellOnboardingError.reviewRequired) { try store.sync.synchronize(changes) }
        #expect(store.repo.healthProfileSnapshot()?.approximateAge != nil)
        try store.sync.synchronize(changes, approved: true)
        let fresh = HealthDataRepository(context: store.fresh)
        #expect(try fresh.existingProfileChecked()?.sharePersonalHealthContext == false)
        #expect(fresh.healthProfileSnapshot()?.approximateAge == nil)
        #expect(fresh.healthProfileSnapshot()?.sexForHealthContext == nil)
    }

    @Test func noProfileAndInterruptedSetupDoNotImportOrWriteDrafts() throws {
        let store = try Store()
        defer { store.clear() }
        store.defaults.set("Stale", forKey: "nell.profile.movementNotes")
        try store.sync.migrateIfNeeded()
        let replay = try store.sync.load(.replay)
        #expect(replay.draft == NellOnboardingDraft())
        try store.failing.synchronize(replay.changes(to: replay.draft))
        #expect(try store.repo.existingProfileChecked() == nil)
        let initial = try store.sync.load(.initial)
        var invalid = initial.draft
        invalid.personalHealth.birthYearText = "bad year"
        #expect(throws: NellPersonalHealthError.invalidBirthYear) {
            try store.sync.synchronize(initial.changes(to: invalid))
        }
        #expect(!store.context.hasChanges)
        #expect(store.defaults.object(forKey: "nell.profile.swiftDataMigrationVersion") == nil)
        let resumed = try store.sync.load(.initial)
        #expect(resumed == initial)
        try store.sync.synchronize(resumed.changes(to: resumed.draft))
        let blank = try #require(try store.repo.existingProfileChecked())
        #expect(blank.birthYear == nil)
        #expect(blank.generalPreferences == nil)
        #expect(blank.goalDetail == nil)
        #expect(blank.sharePersonalHealthContext == nil)
        #expect(store.repo.allConsiderations().isEmpty)
        #expect(store.defaults.object(forKey: "nell.profile.movementNotes") == nil)
    }

    @Test func legacyCleanupNeverClaimsUnmarkedOrArchivedNotesOrReplacesExistingProfile() throws {
        let store = try Store()
        defer { store.clear() }
        let profile = HealthProfile(primaryGoal: .custom)
        profile.goalDetail = "Personal goal"
        let legacy = HealthConsideration(title: "Onboarding movement considerations",
                                         userDescription: "Earlier note", status: .archived)
        store.context.insert(profile)
        store.context.insert(legacy)
        try store.context.save()
        let defaults = store.defaults
        defaults.set(true, forKey: "nell.onboarding.completed")
        for version in [0, 1] {
            defaults.set(version, forKey: "nell.profile.swiftDataMigrationVersion")
            defaults.set("Earlier note", forKey: "nell.profile.movementNotes")
            defaults.set("strength", forKey: "nell.profile.goals")
            defaults.set("gym", forKey: "nell.profile.trainingContext")
            try store.sync.migrateIfNeeded()
            #expect(profile.primaryGoal == .custom)
            #expect(profile.goalDetail == "Personal goal")
            #expect(profile.generalPreferences == nil)
            #expect(legacy.status == .archived)
            #expect(legacy.sourceRaw == HealthConsiderationSource.userEntered.rawValue)
            #expect(store.repo.allConsiderations().count == 1)
            #expect(defaults.object(forKey: "nell.profile.movementNotes") == nil)
        }
    }

    @Test func partialLegacySetupImportsOnlyRecognizedValues() throws {
        let store = try Store()
        defer { store.clear() }
        store.defaults.set(true, forKey: "nell.onboarding.completed")
        store.defaults.set("unknown, nutrition", forKey: "nell.profile.goals")
        store.defaults.set("unsupported", forKey: "nell.profile.trainingContext")
        store.defaults.set("  ", forKey: "nell.profile.movementNotes")
        try store.sync.migrateIfNeeded()
        let replay = try store.sync.load(.replay)
        #expect(replay.draft.goals == [.nutrition])
        #expect(replay.draft.trainingContext == nil)
        #expect(replay.movementID == nil)
    }

    @Test func pendingEditsAreNotSavedOrRolledBackBySetup() throws {
        let store = try Store()
        defer { store.clear() }
        let session = try store.sync.load(.initial)
        let pending = HealthConsideration(title: "Pending", userDescription: "Keep")
        store.context.insert(pending)
        #expect(throws: NellOnboardingError.pendingChanges) {
            try store.sync.synchronize(session.changes(to: session.draft))
        }
        #expect(store.context.hasChanges)
        #expect(try store.fresh.fetchCount(FetchDescriptor<HealthConsideration>()) == 0)
        #expect(store.repo.allConsiderations().first?.id == pending.id)
        store.context.rollback()
    }

    @Test func resetClearsSetupAndAllowsIndependentReonboarding() throws {
        let store = try Store()
        defer { store.clear() }
        try store.setUp()
        let previous = try store.sync.load(.replay)
        store.defaults.set("fitness", forKey: "nell.profile.goals")
        store.defaults.set("home", forKey: "nell.profile.trainingContext")
        store.defaults.set("Synthetic note", forKey: "nell.profile.movementNotes")
        try NellDataReset.eraseRecords(context: store.context, expectedCount: 2)
        NellDataReset.finish(defaults: store.defaults)
        #expect(!store.defaults.bool(forKey: "nell.onboarding.completed"))
        for key in ["nell.profile.goals", "nell.profile.trainingContext", "nell.profile.movementNotes",
                    "nell.profile.displayName", "nell.profile.swiftDataMigrationVersion"] {
            #expect(store.defaults.object(forKey: key) == nil)
        }
        let session = try store.sync.load(.initial)
        #expect(session.draft == NellOnboardingDraft())
        var draft = session.draft
        draft.goals = [.fitness]
        try store.sync.synchronize(session.changes(to: draft))
        let new = try store.sync.load(.replay)
        #expect(new.profileID != previous.profileID)
        #expect(new.draft == draft)
        #expect(store.defaults.bool(forKey: "nell.onboarding.completed"))
        #expect(store.defaults.integer(forKey: "nell.profile.swiftDataMigrationVersion") == 2)
    }

    @Test func unreadableProfileCannotBeMistakenForEmptyStore() throws {
        let store = try Store()
        defer { store.clear() }
        let profile = HealthProfile(primaryGoal: .custom)
        store.context.insert(profile)
        try store.context.save()
        let session = try store.sync.load(.initial)
        var draft = session.draft
        draft.goals = [.strength]
        let changes = session.changes(to: draft)
        #expect(changes.requiresReview)
        let unreadable = NellOnboardingProfileSynchronizer(context: store.context, defaults: store.defaults,
                                                           readProfile: { _ in throw Failure.read })
        #expect(throws: Failure.self) { _ = try unreadable.load(.replay) }
        #expect(throws: Failure.self) { try unreadable.synchronize(changes, approved: true) }
        store.defaults.set(true, forKey: "nell.onboarding.completed")
        store.defaults.set("strength", forKey: "nell.profile.goals")
        #expect(throws: Failure.self) { try unreadable.migrateIfNeeded() }
        #expect(store.defaults.object(forKey: "nell.profile.swiftDataMigrationVersion") == nil)
        #expect(store.defaults.string(forKey: "nell.profile.goals") == "strength")
        #expect(try store.fresh.fetchCount(FetchDescriptor<HealthProfile>()) == 1)
        #expect(profile.primaryGoal == .custom)
    }

    @Test func archiveDuringReviewRejectsStaleMovementChanges() throws {
        let store = try Store()
        defer { store.clear() }
        try store.setUp()
        let session = try store.sync.load(.replay)
        var draft = session.draft
        draft.movementNotes = "Replacement"
        let note = try #require(store.repo.allConsiderations().first)
        try store.repo.archiveConsideration(note)
        #expect(throws: NellOnboardingError.staleDraft) {
            try store.sync.synchronize(session.changes(to: draft), approved: true)
        }
        #expect(note.status == .archived)
        #expect(note.userDescription == "Original note")
        #expect(store.repo.allConsiderations().count == 1)
    }
}
