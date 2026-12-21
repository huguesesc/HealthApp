import Foundation
import SwiftData

enum NellSexForHealth: String, CaseIterable, Identifiable, Codable {
    case unspecified
    case female
    case male
    case intersex
    case preferNotToSay

    var id: String { rawValue }

    var title: String {
        switch self {
        case .unspecified: "Not provided"
        case .female: "Female"
        case .male: "Male"
        case .intersex: "Intersex"
        case .preferNotToSay: "Prefer not to say"
        }
    }

    var shareableValue: String? {
        switch self {
        case .female, .male, .intersex: rawValue
        case .unspecified, .preferNotToSay: nil
        }
    }
}

extension HealthProfile {
    var sexForHealth: NellSexForHealth {
        sexForHealthRaw.flatMap(NellSexForHealth.init(rawValue:)) ?? .unspecified
    }

    var isCycleTrackingEnabled: Bool { cycleTrackingEnabled == true }
}

/// Staged until Save/Finish; no demographic draft is written to UserDefaults.
struct NellPersonalHealthDraft: Equatable {
    var sex: NellSexForHealth = .unspecified
    var birthYearText = ""
    var birthdayText = ""
    var shareWithCoach = false
    var cycleTracking = false

    init() {}

    @MainActor init(profile: HealthProfile) {
        sex = profile.sexForHealth
        birthYearText = profile.birthYear.map(String.init) ?? ""
        birthdayText = profile.birthDateKey ?? ""
        shareWithCoach = profile.sharePersonalHealthContext == true
        cycleTracking = profile.isCycleTrackingEnabled
    }

    /// Stage only edited fields during setup so nil preferences and unrecognized
    /// stored values survive unrelated changes. The caller owns the save.
    @MainActor
    func applyChanges(from original: Self? = nil, to profile: HealthProfile) {
        if original?.sex != sex {
            profile.sexForHealthRaw = sex == .unspecified ? nil : sex.rawValue
        }
        if original?.birthYearText != birthYearText || original?.birthdayText != birthdayText {
            profile.birthYear = validatedBirthYear
            profile.birthDateKey = validatedBirthday
        }
        if original?.shareWithCoach != shareWithCoach {
            profile.sharePersonalHealthContext = shareWithCoach
        }
        if original?.cycleTracking != cycleTracking {
            profile.cycleTrackingEnabled = cycleTracking
        }
    }

    var validatedBirthday: String? {
        let key = birthdayText.trimmed
        guard key >= "1900-01-01", key <= NellCycleDate.key(for: .now),
              NellCycleDate.date(for: key) != nil else { return nil }
        return key
    }

    var validatedBirthYear: Int? {
        if !birthdayText.trimmed.isEmpty {
            return validatedBirthday.flatMap { Int($0.prefix(4)) }
        }
        let text = birthYearText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let year = Int(text), Self.approximateAge(birthYear: year) != nil else { return nil }
        return year
    }

    var isValid: Bool {
        if !birthdayText.trimmed.isEmpty { return validatedBirthday != nil }
        return birthYearText.trimmed.isEmpty || validatedBirthYear != nil
    }

    /// Use the Gregorian components returned by HealthKit without converting
    /// a birthday through a time zone. This only updates the editable draft.
    mutating func applyImportedBirthday(_ components: DateComponents) -> Bool {
        guard let year = components.year, let month = components.month,
              let day = components.day else { return false }
        let key = String(format: "%04d-%02d-%02d", year, month, day)
        guard key >= "1900-01-01", key <= NellCycleDate.key(for: .now),
              NellCycleDate.date(for: key) != nil else { return false }
        birthdayText = key
        birthYearText = String(year)
        return true
    }

    static func approximateAge(birthYear: Int?, now: Date = .now) -> Int? {
        let currentYear = Calendar(identifier: .gregorian).component(.year, from: now)
        guard let birthYear, birthYear >= 1900, birthYear <= currentYear else { return nil }
        return currentYear - birthYear
    }
}

enum NellPersonalHealthError: LocalizedError {
    case invalidBirthYear
    case cycleTrackingDisabled
    case invalidCycleDay
    case missingCycleRecord

    var errorDescription: String? {
        switch self {
        case .invalidBirthYear: "Enter a valid birth year or birthday between 1900 and today, or leave it blank."
        case .cycleTrackingDisabled: "Enable cycle tracking before adding a record."
        case .invalidCycleDay: "Select a valid day no later than today."
        case .missingCycleRecord: "This record no longer exists."
        }
    }
}

enum NellCycleFlow: String, CaseIterable, Identifiable, Codable {
    case none, spotting, light, moderate, heavy, unspecified
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: "No bleeding"
        case .unspecified: "Not recorded"
        default: rawValue.capitalized
        }
    }

    var isBleeding: Bool {
        self == .light || self == .moderate || self == .heavy
    }
}

enum NellCycleSymptom: String, CaseIterable, Identifiable, Codable {
    case cramps, headache, fatigue, bloating, tenderBreasts, moodChanges
    var id: String { rawValue }
    var title: String {
        switch self {
        case .tenderBreasts: "Breast tenderness"
        case .moodChanges: "Mood changes"
        default: rawValue.capitalized
        }
    }
}

/// A civil calendar day, not an instant. This prevents a historical period
/// entry from moving to an adjacent date when the user travels.
enum NellCycleDate {
    static func key(for date: Date, calendar: Calendar = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let c = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func date(for key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]),
              let day = Int(parts[2]) else { return nil }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        guard let date = gregorian.date(from: DateComponents(year: year, month: month, day: day)),
              Self.key(for: date, calendar: calendar) == key else { return nil }
        return date
    }
}

@Model
final class NellCycleDay {
    var id: UUID
    var dayKey: String
    var flowRaw: String
    var symptomValues: String
    var note: String?
    var updatedAt: Date

    init(dayKey: String, flow: NellCycleFlow, symptoms: Set<NellCycleSymptom>, note: String?) {
        self.id = UUID()
        self.dayKey = dayKey
        self.flowRaw = flow.rawValue
        self.symptomValues = symptoms.map(\.rawValue).sorted().joined(separator: ",")
        self.note = note
        self.updatedAt = .now
    }

    var flow: NellCycleFlow { NellCycleFlow(rawValue: flowRaw) ?? .unspecified }

    var symptoms: Set<NellCycleSymptom> {
        Set(symptomValues.split(separator: ",").compactMap { NellCycleSymptom(rawValue: String($0)) })
    }
}

extension HealthDataRepository {
    /// Apply only the reviewed fields and invalidate shared context after commit.
    func savePersonalHealth(_ draft: NellPersonalHealthDraft, original: NellPersonalHealthDraft? = nil) throws {
        guard draft.isValid else { throw NellPersonalHealthError.invalidBirthYear }
        let invalidate = try checkedWrite { rollback in
            let existing: HealthProfile?
            if let original {
                existing = try editorRecord(NellEdit(original), fetch: {
                    try HealthDataRepository(context: $0).existingProfileChecked()
                }, snapshot: { profile in
                    profile.map { NellPersonalHealthDraft(profile: $0) } ?? NellPersonalHealthDraft()
                })
            } else {
                existing = try existingProfileChecked()
            }
            let profile = existing ?? HealthProfile()
            let shared = profile.sharePersonalHealthContext == true
            let sex = profile.sexForHealthRaw
            let year = profile.birthYear
            let birthday = profile.birthDateKey
            if let existing { rollback.captureProfile(existing) }
            else { context.insert(profile) }
            draft.applyChanges(from: original, to: profile)
            profile.updatedAt = .now
            return shared && (!draft.shareWithCoach || sex != profile.sexForHealthRaw ||
                year != profile.birthYear || birthday != profile.birthDateKey)
        }
        if invalidate { NellAIConnection.invalidateContext() }
    }

    func cycleDays() throws -> [NellCycleDay] {
        try context.fetch(FetchDescriptor<NellCycleDay>(
            sortBy: [SortDescriptor(\NellCycleDay.dayKey, order: .reverse)]
        ))
    }

    /// One explicit record per day. Missing days are never interpreted as no
    /// bleeding. An update preserves the identity of the original entry.
    func saveCycleDay(
        dayKey: String, flow: NellCycleFlow, symptoms: Set<NellCycleSymptom>,
        note: String?, now: Date = .now
    ) throws {
        guard try existingProfileChecked()?.isCycleTrackingEnabled == true else {
            throw NellPersonalHealthError.cycleTrackingDisabled
        }
        guard NellCycleDate.date(for: dayKey) != nil, dayKey <= NellCycleDate.key(for: now) else {
            throw NellPersonalHealthError.invalidCycleDay
        }
        let cleaned = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedNote = cleaned?.isEmpty == false ? cleaned : nil
        guard flow != .unspecified || !symptoms.isEmpty || normalizedNote != nil else {
            throw NellDraftError("Choose a flow, symptom or note before saving.")
        }
        try checkedWrite { rollback in
            if let record = try cycleDays().first(where: { $0.dayKey == dayKey }) {
                rollback.capture(record, \.flowRaw, \.symptomValues)
                rollback.capture(record, \.note)
                rollback.capture(record, \.updatedAt)
                record.flowRaw = flow.rawValue
                record.symptomValues = symptoms.map(\.rawValue).sorted().joined(separator: ",")
                record.note = normalizedNote
                record.updatedAt = now
            } else {
                context.insert(NellCycleDay(dayKey: dayKey, flow: flow, symptoms: symptoms, note: normalizedNote))
                context.insert(ActivityEvent(type: .privateEntryLogged))
            }
        }
    }

    func deleteCycleDay(id: UUID) throws {
        guard let entry = try cycleDays().first(where: { $0.id == id }) else {
            throw NellPersonalHealthError.missingCycleRecord
        }
        // A dedicated context avoids rolling back unrelated pending main-context
        // edits on deletion failure. This screen only deletes committed records.
        let deletionContext = ModelContext(context.container)
        let lookupID = entry.id
        var descriptor = FetchDescriptor<NellCycleDay>(predicate: #Predicate { $0.id == lookupID })
        descriptor.fetchLimit = 1
        guard let committed = try deletionContext.fetch(descriptor).first else {
            throw NellPersonalHealthError.missingCycleRecord
        }
        deletionContext.delete(committed)
        try deletionContext.save()
    }

    func deleteAllCycleDays() throws {
        let deletionContext = ModelContext(context.container)
        let entries = try deletionContext.fetch(FetchDescriptor<NellCycleDay>())
        for entry in entries { deletionContext.delete(entry) }
        try deletionContext.save()
    }
}
