import Foundation
import SwiftData
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellPersonalHealthTests {
    @Test func existingProfileDefaultsRemainPrivateAndUnspecified() throws {
        let controller = PersistenceController(inMemory: true)
        let repo = HealthDataRepository(context: controller.container.mainContext)
        let profile = try repo.currentProfile()
        #expect(profile.sexForHealth == .unspecified)
        #expect(!profile.isCycleTrackingEnabled)
        #expect(repo.healthProfileSnapshot()?.sexForHealthContext == nil)
        #expect(repo.healthProfileSnapshot()?.approximateAge == nil)
    }

    @Test func personalFieldsRequireSeparateSharingConsent() throws {
        let controller = PersistenceController(inMemory: true)
        let repo = HealthDataRepository(context: controller.container.mainContext)
        var draft = NellPersonalHealthDraft()
        draft.sex = .female
        draft.birthYearText = "1995"
        try repo.savePersonalHealth(draft)
        #expect(repo.existingProfile()?.sexForHealth == .female)
        #expect(repo.healthProfileSnapshot()?.sexForHealthContext == nil)
        #expect(repo.healthProfileSnapshot()?.approximateAge == nil)
        #expect(repo.existingProfile()?.isCycleTrackingEnabled == false)
        draft.shareWithCoach = true
        try repo.savePersonalHealth(draft)
        #expect(repo.healthProfileSnapshot()?.sexForHealthContext == "female")
        #expect(repo.healthProfileSnapshot()?.approximateAge != nil)
        draft.shareWithCoach = false
        try repo.savePersonalHealth(draft)
        #expect(repo.healthProfileSnapshot()?.sexForHealthContext == nil)
    }

    @Test func invalidBirthYearIsRejected() {
        var draft = NellPersonalHealthDraft()
        draft.birthYearText = "not a year"
        #expect(!draft.isValid)
        draft.birthYearText = "1899"
        #expect(!draft.isValid)
        draft.birthYearText = ""
        #expect(draft.isValid)
    }

    @Test func cycleRequiresOptInIndependentOfSexAndUpsertsSameDay() throws {
        let controller = PersistenceController(inMemory: true)
        let repo = HealthDataRepository(context: controller.container.mainContext)
        let today = NellCycleDate.key(for: .now)
        #expect(throws: NellPersonalHealthError.self) {
            try repo.saveCycleDay(dayKey: today, flow: .light, symptoms: [], note: nil)
        }
        var draft = NellPersonalHealthDraft()
        draft.sex = .preferNotToSay
        draft.cycleTracking = true
        try repo.savePersonalHealth(draft)
        try repo.saveCycleDay(dayKey: today, flow: .light, symptoms: [.cramps], note: "First")
        let id = try #require(repo.cycleDays().first?.id)
        try repo.saveCycleDay(dayKey: today, flow: .moderate, symptoms: [.fatigue], note: "Updated")
        let records = try repo.cycleDays()
        #expect(records.count == 1)
        #expect(records.first?.id == id)
        #expect(records.first?.flow == .moderate)
        #expect(records.first?.symptoms == [.fatigue])
        draft.cycleTracking = false
        try repo.savePersonalHealth(draft)
        #expect(try repo.cycleDays().count == 1)
        #expect(throws: NellPersonalHealthError.self) {
            try repo.saveCycleDay(dayKey: today, flow: .heavy, symptoms: [], note: nil)
        }
    }

    @Test func cycleDatesRejectInvalidAndFutureDates() throws {
        #expect(NellCycleDate.date(for: "2026-02-30") == nil)
        #expect(NellCycleDate.date(for: "2024-02-29") != nil)
        #expect(NellCycleDate.date(for: "2026-2-01") == nil)
        let controller = PersistenceController(inMemory: true)
        let repo = HealthDataRepository(context: controller.container.mainContext)
        var draft = NellPersonalHealthDraft()
        draft.cycleTracking = true
        try repo.savePersonalHealth(draft)
        #expect(throws: NellPersonalHealthError.self) {
            try repo.saveCycleDay(dayKey: "9999-01-01", flow: .light, symptoms: [], note: nil)
        }
    }

    @Test func cycleDataNeverAppearsInCoachSnapshot() throws {
        let controller = PersistenceController(inMemory: true)
        let repo = HealthDataRepository(context: controller.container.mainContext)
        var draft = NellPersonalHealthDraft()
        draft.sex = .female
        draft.cycleTracking = true
        draft.shareWithCoach = true
        try repo.savePersonalHealth(draft)
        try repo.saveCycleDay(dayKey: NellCycleDate.key(for: .now), flow: .heavy, symptoms: [.cramps], note: "PRIVATE_CYCLE_NOTE")
        let payload = try JSONEncoder().encode(try #require(repo.healthProfileSnapshot()))
        let text = String(decoding: payload, as: UTF8.self)
        #expect(!text.contains("PRIVATE_CYCLE_NOTE"))
        #expect(!text.contains("cramps"))
        #expect(!text.contains("cycleTracking"))
    }

    @Test func exactBirthdayIsOptionalAndNeverExposedInSnapshot() throws {
        let controller = PersistenceController(inMemory: true)
        let repo = HealthDataRepository(context: controller.container.mainContext)
        var draft = NellPersonalHealthDraft()
        let invalid = draft.applyImportedBirthday(DateComponents(year: 1996, month: 2, day: 30))
        #expect(!invalid)
        let imported = draft.applyImportedBirthday(DateComponents(year: 1996, month: 2, day: 29))
        #expect(imported)
        #expect(draft.validatedBirthYear == 1996)
        draft.shareWithCoach = true
        try repo.savePersonalHealth(draft)
        let profile = try #require(repo.existingProfile())
        #expect(profile.birthDateKey == "1996-02-29")
        #expect(profile.birthYear == 1996)
        let payload = try JSONEncoder().encode(try #require(repo.healthProfileSnapshot()))
        #expect(!String(decoding: payload, as: UTF8.self).contains("1996-02-29"))
        draft.birthdayText = "9999-01-01"
        #expect(!draft.isValid)
        draft.birthdayText = ""
        try repo.savePersonalHealth(draft)
        #expect(profile.birthDateKey == nil)
        #expect(profile.birthYear == 1996)
    }
}
