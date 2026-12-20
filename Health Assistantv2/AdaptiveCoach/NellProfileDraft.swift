import Foundation

struct NellProfileDraft: Equatable, Sendable {
    let id: UUID?
    var unitSystemRaw: String
    var primaryGoalRaw: String
    var goalDetail: String
    var experienceLevelRaw: String
    var preferredActivitiesText: String
    var weeklyTrainingDays: Int?
    var preferredSessionMinutes: Int?
    var generalPreferences: String
    var notes: String

    @MainActor init(_ profile: HealthProfile?) {
        id = profile?.id
        unitSystemRaw = profile?.unitSystemRaw ?? CoachUnitSystem.metric.rawValue
        primaryGoalRaw = profile?.primaryGoalRaw ?? CoachGoal.generalHealth.rawValue
        goalDetail = profile?.goalDetail ?? ""
        experienceLevelRaw = profile?.experienceLevelRaw ?? CoachExperienceLevel.beginner.rawValue
        preferredActivitiesText = profile?.preferredActivitiesText ?? ""
        weeklyTrainingDays = profile?.weeklyTrainingDays
        preferredSessionMinutes = profile?.preferredSessionMinutes
        generalPreferences = profile?.generalPreferences ?? ""
        notes = profile?.notes ?? ""
    }

    func validate() throws {
        guard CoachUnitSystem(rawValue: unitSystemRaw) != nil,
              CoachGoal(rawValue: primaryGoalRaw) != nil,
              CoachExperienceLevel(rawValue: experienceLevelRaw) != nil else {
            throw NellDraftError("Review your units, primary goal and experience.")
        }
        guard weeklyTrainingDays.map({ (1...7).contains($0) }) ?? true,
              preferredSessionMinutes.map({ (10...180).contains($0) }) ?? true else {
            throw NellDraftError("Choose 1–7 training days and 10–180 minutes per session, or leave them unset.")
        }
    }
}
