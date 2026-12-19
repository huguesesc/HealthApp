import Foundation

enum NellOnboardingMode: Equatable {
    case initial, replay
}

/// Only value types cross the boundary between the store and the form.
struct NellOnboardingDraft: Equatable {
    var displayName = ""
    var goals: Set<NellOnboardingGoal> = []
    var trainingContext: NellTrainingContext?
    var movementNotes = ""
    var personalHealth = NellPersonalHealthDraft()

    var primaryGoal: CoachGoal {
        if goals.contains(.strength) { return .buildStrength }
        if goals.contains(.fitness) { return .improveEndurance }
        return .generalHealth
    }

    var goalDetail: String? {
        guard !goals.isEmpty else { return nil }
        let selected = NellOnboardingGoal.allCases.filter(goals.contains)
        return "Onboarding goals: " + selected.map(\.title).joined(separator: ", ")
    }
}

struct NellOnboardingSession: Equatable {
    let mode: NellOnboardingMode
    let generation: UUID
    let profileID: UUID?
    let primaryGoalRaw: String?
    let goalDetail: String?
    let preferences: String?
    let movementID: UUID?
    let movementTitle: String?
    let draft: NellOnboardingDraft

    private static let trainingPrefix = "Nell onboarding training context: "

    @MainActor
    init(mode: NellOnboardingMode, profile: HealthProfile?, movement: HealthConsideration?, name: String) {
        self.mode = mode
        generation = NellLocalDataGeneration.current
        profileID = profile?.id
        primaryGoalRaw = profile?.primaryGoalRaw
        goalDetail = profile?.goalDetail
        preferences = profile?.generalPreferences
        movementID = movement?.id
        movementTitle = movement?.title

        var draft = NellOnboardingDraft()
        draft.displayName = name
        draft.movementNotes = movement?.userDescription ?? ""
        if let profile {
            draft.personalHealth = NellPersonalHealthDraft(profile: profile)
            draft.trainingContext = profile.generalPreferences?.components(separatedBy: "\n")
                .compactMap(Self.trainingContext).first

            // A later profile edit can leave the old generated detail behind.
            // Only project a multi-selection when it still agrees with both fields.
            if let detail = profile.goalDetail, detail.hasPrefix("Onboarding goals: ") {
                let names = String(detail.dropFirst("Onboarding goals: ".count)).components(separatedBy: ", ")
                draft.goals = Set(NellOnboardingGoal.allCases.filter { names.contains($0.title) })
            }
            if draft.goalDetail != profile.goalDetail || draft.primaryGoal.rawValue != profile.primaryGoalRaw {
                switch profile.primaryGoal {
                case .buildStrength: draft.goals = [.strength]
                case .improveEndurance: draft.goals = [.fitness]
                default: draft.goals = []
                }
            }
        }
        self.draft = draft
    }

    var goalSummary: String? {
        guard let primaryGoalRaw else { return nil }
        let name = CoachGoal(rawValue: primaryGoalRaw)?.displayName ?? primaryGoalRaw
        return [name, goalDetail].compactMap { $0 }.joined(separator: "\n")
    }

    private static func trainingContext(_ line: String) -> NellTrainingContext? {
        NellTrainingContext.allCases.first { line == trainingPrefix + $0.title }
    }

    /// Keep free text, unrecognized tags, blank lines and ordering intact.
    func preferences(setting context: NellTrainingContext?) -> String? {
        var lines = preferences?.components(separatedBy: "\n") ?? []
        let replacement = context.map { Self.trainingPrefix + $0.title }
        if let index = lines.firstIndex(where: { Self.trainingContext($0) != nil }) {
            if let replacement { lines[index] = replacement } else { lines.remove(at: index) }
        } else if let replacement {
            lines.append(replacement)
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    func changes(to input: NellOnboardingDraft) -> NellOnboardingChanges {
        var proposed = input
        if input.displayName != draft.displayName { proposed.displayName = input.displayName.trimmed }
        if input.movementNotes != draft.movementNotes { proposed.movementNotes = input.movementNotes.trimmed }
        return NellOnboardingChanges(session: self, draft: proposed)
    }
}

/// Review and commit use the same immutable proposal, even if an asynchronous
/// birthday import finishes while the user is reading the review.
struct NellOnboardingChanges {
    let session: NellOnboardingSession
    let draft: NellOnboardingDraft

    var nameChanged: Bool { draft.displayName != session.draft.displayName }
    var goalsChanged: Bool { draft.goals != session.draft.goals }
    var trainingChanged: Bool { draft.trainingContext != session.draft.trainingContext }
    var movementChanged: Bool { draft.movementNotes != session.draft.movementNotes }
    var personalChanged: Bool { draft.personalHealth != session.draft.personalHealth }
    var affectsSharedDemographics: Bool {
        let old = session.draft.personalHealth
        let new = draft.personalHealth
        return old.shareWithCoach != new.shareWithCoach ||
            (old.shareWithCoach && (old.sex != new.sex || old.birthdayText != new.birthdayText ||
                                    old.birthYearText != new.birthYearText))
    }

    var profileChanged: Bool { goalsChanged || trainingChanged || personalChanged }
    var isEmpty: Bool { !profileChanged && !movementChanged && !nameChanged }
    var requiresReview: Bool {
        !isEmpty && (session.mode == .replay || session.profileID != nil ||
            session.movementID != nil || !session.draft.displayName.isEmpty)
    }

    struct Row: Identifiable {
        let label: String
        var id: String { label }
        let previous: String
        let proposed: String
    }

    var rows: [Row] {
        var result: [Row] = []
        func add(_ label: String, _ previous: String?, _ proposed: String?) {
            let before = previous ?? ""
            let after = proposed ?? ""
            result.append(Row(label: label, previous: before.isEmpty ? "None" : before,
                              proposed: after.isEmpty ? "None" : after))
        }
        if nameChanged { add("Preferred name", session.draft.displayName, draft.displayName) }
        if goalsChanged {
            let goal = [draft.primaryGoal.displayName, draft.goalDetail].compactMap { $0 }.joined(separator: "\n")
            add("Primary goal and details", session.goalSummary, goal)
        }
        if trainingChanged {
            add("Training setting", session.draft.trainingContext?.title, draft.trainingContext?.title)
        }
        if movementChanged {
            let title = session.movementTitle.map { "Movement note – " + $0 } ?? "New movement consideration"
            add(title, session.draft.movementNotes, draft.movementNotes.isEmpty ? "Archive" : draft.movementNotes)
        }
        let old = session.draft.personalHealth
        let new = draft.personalHealth
        if old.sex != new.sex { add("Sex", old.sex.title, new.sex.title) }
        if old.birthdayText != new.birthdayText || old.birthYearText != new.birthYearText {
            add("Birthday or birth year", old.birthdayText.isEmpty ? old.birthYearText : old.birthdayText,
                new.validatedBirthday ?? new.validatedBirthYear.map(String.init))
        }
        if old.shareWithCoach != new.shareWithCoach {
            add("Share sex and approximate age with Coach", old.shareWithCoach ? "On" : "Off",
                new.shareWithCoach ? "On" : "Off")
        }
        if old.cycleTracking != new.cycleTracking {
            add("Cycle tracking", old.cycleTracking ? "On" : "Off", new.cycleTracking ? "On" : "Off")
        }
        return result
    }
}

enum NellOnboardingGoal: String, CaseIterable, Identifiable, Hashable {
    case everydayHealth
    case strength
    case fitness
    case nutrition
    case consistency

    var id: String { rawValue }

    var title: String {
        switch self {
        case .everydayHealth: return "Everyday health"
        case .strength: return "Build strength"
        case .fitness: return "Improve fitness"
        case .nutrition: return "Understand nutrition"
        case .consistency: return "Build consistency"
        }
    }

    var detail: String {
        switch self {
        case .everydayHealth: return "Bring daily logs and health summaries together."
        case .strength: return "Plan and record resistance training."
        case .fitness: return "Track movement and completed sessions."
        case .nutrition: return "Log meals without depending on food photography."
        case .consistency: return "Use calm reminders and factual progress."
        }
    }

    var symbol: String {
        switch self {
        case .everydayHealth: return "heart"
        case .strength: return "dumbbell"
        case .fitness: return "figure.run"
        case .nutrition: return "fork.knife"
        case .consistency: return "calendar.badge.checkmark"
        }
    }
}

enum NellTrainingContext: String, CaseIterable, Identifiable {
    case home
    case gym
    case outdoors
    case mixed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Mostly at home"
        case .gym: return "Mostly at a gym"
        case .outdoors: return "Mostly outdoors"
        case .mixed: return "A mix of settings"
        }
    }

    var symbol: String {
        switch self {
        case .home: return "house"
        case .gym: return "dumbbell"
        case .outdoors: return "figure.outdoor.cycle"
        case .mixed: return "square.grid.2x2"
        }
    }
}
