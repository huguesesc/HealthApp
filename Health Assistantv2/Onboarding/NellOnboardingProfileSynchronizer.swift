import Foundation
import SwiftData

enum NellOnboardingError: LocalizedError, Equatable {
    case pendingChanges, staleDraft, ambiguousMovement, reviewRequired

    var errorDescription: String? {
        switch self {
        case .pendingChanges: "Other edits are still pending. Finish saving them and try again."
        case .staleDraft: "Your saved details changed during setup. Reload them before reviewing changes."
        case .ambiguousMovement: "More than one setup note is active. Review your movement considerations in Settings."
        case .reviewRequired: "Review your changes before saving."
        }
    }
}

@MainActor
struct NellOnboardingProfileSynchronizer {
    private enum Key {
        static let completed = "nell.onboarding.completed"
        static let name = "nell.profile.displayName"
        static let goals = "nell.profile.goals"
        static let training = "nell.profile.trainingContext"
        static let movement = "nell.profile.movementNotes"
        static let migration = "nell.profile.swiftDataMigrationVersion"
    }

    private static let migrationVersion = 2
    private let context: ModelContext
    private let defaults: UserDefaults
    private let readProfile: @MainActor (ModelContext) throws -> HealthProfile?
    private let beforeSave: (@MainActor (ModelContext) throws -> Void)?

    init(context: ModelContext, defaults: UserDefaults = .standard,
         readProfile: @escaping @MainActor (ModelContext) throws -> HealthProfile? = {
             try HealthDataRepository(context: $0).existingProfileChecked()
         },
         beforeSave: (@MainActor (ModelContext) throws -> Void)? = nil) {
        self.context = context
        self.defaults = defaults
        self.readProfile = readProfile
        self.beforeSave = beforeSave
    }

    /// Reading and discarding a session never creates records or writes preferences.
    func load(_ mode: NellOnboardingMode) throws -> NellOnboardingSession {
        try records(in: context, mode: mode).session
    }

    private func records(in context: ModelContext, mode: NellOnboardingMode) throws
        -> (session: NellOnboardingSession, profile: HealthProfile?, movement: HealthConsideration?, hasNotes: Bool) {
        let profile = try readProfile(context)
        let notes = try context.fetch(FetchDescriptor<HealthConsideration>())
        let owned = notes.filter {
            $0.sourceRaw == HealthConsiderationSource.onboarding.rawValue && $0.confirmedByUser &&
                ($0.statusRaw == HealthConsiderationStatus.active.rawValue ||
                 $0.statusRaw == HealthConsiderationStatus.monitoring.rawValue)
        }
        guard owned.count <= 1 else { throw NellOnboardingError.ambiguousMovement }
        let session = NellOnboardingSession(mode: mode, profile: profile, movement: owned.first,
                                            name: defaults.string(forKey: Key.name) ?? "")
        return (session, profile, owned.first, !notes.isEmpty)
    }

    /// Version 1 already copied onboarding data. Its drafts are stale even if
    /// the person subsequently removed a field or archived a consideration.
    func migrateIfNeeded() throws {
        let version = defaults.integer(forKey: Key.migration)
        guard defaults.bool(forKey: Key.completed), version < Self.migrationVersion else { return }
        try transaction {
            let current = try records(in: context, mode: .initial)
            guard version == 0, current.profile == nil else { return }

            var draft = current.session.draft
            let raw = defaults.string(forKey: Key.goals) ?? ""
            draft.goals = Set(raw.split(separator: ",").compactMap {
                NellOnboardingGoal(rawValue: String($0).trimmed)
            })
            draft.trainingContext = defaults.string(forKey: Key.training).flatMap(NellTrainingContext.init(rawValue:))
            // Pre-origin notes cannot reliably be distinguished from user entries.
            if !current.hasNotes {
                draft.movementNotes = defaults.string(forKey: Key.movement) ?? ""
            }
            let changes = current.session.changes(to: draft)
            if !changes.isEmpty { stage(changes, profile: nil, movement: nil) }
        }
        finishMigration()
    }

    func synchronize(_ changes: NellOnboardingChanges, approved: Bool = false) throws {
        let session = changes.session
        if session.mode == .replay && changes.isEmpty { return }
        guard !changes.requiresReview || approved else { throw NellOnboardingError.reviewRequired }
        if changes.personalChanged && !changes.draft.personalHealth.isValid {
            throw NellPersonalHealthError.invalidBirthYear
        }

        try transaction {
            let current = try records(in: context, mode: session.mode)
            // Registered models can lag a commit made in another context.
            guard current.session == session,
                  try records(in: ModelContext(context.container), mode: session.mode).session == session else {
                throw NellOnboardingError.staleDraft
            }
            stage(changes, profile: current.profile, movement: current.movement)
        }

        if defaults === UserDefaults.standard, changes.affectsSharedDemographics {
            NellAIConnection.invalidateContext()
        }
        if changes.nameChanged {
            defaults.set(changes.draft.displayName, forKey: Key.name)
        }
        if session.mode == .initial {
            finishMigration()
            defaults.set(true, forKey: Key.completed)
        }
    }

    private func stage(_ changes: NellOnboardingChanges, profile existing: HealthProfile?,
                       movement: HealthConsideration?) {
        let draft = changes.draft
        let needsProfile = existing == nil && (changes.session.mode == .initial || changes.movementChanged)
        if changes.profileChanged || needsProfile {
            let profile = existing ?? HealthProfile()
            if existing == nil { context.insert(profile) }
            if changes.goalsChanged {
                profile.primaryGoalRaw = draft.primaryGoal.rawValue
                profile.goalDetail = draft.goalDetail
            }
            if changes.trainingChanged {
                profile.generalPreferences = changes.session.preferences(setting: draft.trainingContext)
            }
            if changes.personalChanged {
                draft.personalHealth.applyChanges(from: changes.session.draft.personalHealth, to: profile)
            }
            profile.updatedAt = .now
        }

        guard changes.movementChanged else { return }
        if let movement {
            if draft.movementNotes.isEmpty {
                movement.statusRaw = HealthConsiderationStatus.archived.rawValue
            } else {
                movement.userDescription = draft.movementNotes
            }
            movement.updatedAt = .now
        } else if !draft.movementNotes.isEmpty {
            let note = HealthConsideration(title: "Onboarding movement considerations",
                                           userDescription: draft.movementNotes)
            note.sourceRaw = HealthConsiderationSource.onboarding.rawValue
            context.insert(note)
        }
    }

    /// No suspension or intermediate repository saves. Never roll back edits
    /// that were already pending when the person pressed Save.
    private func transaction(_ stage: () throws -> Void) throws {
        guard !context.hasChanges else { throw NellOnboardingError.pendingChanges }
        let autosave = context.autosaveEnabled
        context.autosaveEnabled = false
        defer { context.autosaveEnabled = autosave }
        do {
            try stage()
            try beforeSave?(context)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    private func finishMigration() {
        for key in [Key.goals, Key.training, Key.movement] {
            defaults.removeObject(forKey: key)
        }
        defaults.set(Self.migrationVersion, forKey: Key.migration)
    }
}
