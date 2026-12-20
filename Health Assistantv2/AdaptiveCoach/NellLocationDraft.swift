import Foundation

struct NellLocationDraft: Equatable, Sendable {
    let id: UUID?
    var name: String
    var categoryRaw: String
    var notes: String
    var spaceLimitations: String
    var isActive: Bool
    var equipment: [NellEquipmentDraft]

    @MainActor init(_ location: WorkoutLocation?) {
        id = location?.id
        name = location?.name ?? ""
        categoryRaw = location?.categoryRaw ?? WorkoutLocationCategory.home.rawValue
        notes = location?.notes ?? ""
        spaceLimitations = location?.spaceLimitations ?? ""
        isActive = location?.isActive ?? true
        // SwiftData to-many relationships have no stable iteration order.
        equipment = (location?.equipment ?? []).map { NellEquipmentDraft($0) }
            .sorted { $0.id.uuidString < $1.id.uuidString }
    }

    func validate() throws {
        guard !name.trimmed.isEmpty, WorkoutLocationCategory(rawValue: categoryRaw) != nil else {
            throw NellDraftError("Enter a location name and choose its type.")
        }
        guard Set(equipment.map(\.id)).count == equipment.count else {
            throw NellDraftError("Review the duplicate equipment entries.")
        }
    }
}

struct NellEquipmentDraft: Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var categoryRaw: String
    var quantity: Int
    var minimumWeight: String
    var maximumWeight: String
    var resistance: String
    var isAvailable: Bool
    var notes: String

    @MainActor init(_ item: EquipmentItem? = nil) {
        id = item?.id ?? UUID()
        name = item?.name ?? ""
        categoryRaw = item?.categoryRaw ?? EquipmentCategory.custom.rawValue
        quantity = item?.quantity ?? 1
        minimumWeight = item?.minWeightKilograms.map { String($0) } ?? ""
        maximumWeight = item?.maxWeightKilograms.map { String($0) } ?? ""
        resistance = item?.resistanceDescription ?? ""
        isAvailable = item?.isAvailable ?? true
        notes = item?.notes ?? ""
    }

    func weights() throws -> (minimum: Double?, maximum: Double?) {
        guard !name.trimmed.isEmpty, EquipmentCategory(rawValue: categoryRaw) != nil,
              (1...99).contains(quantity) else {
            throw NellDraftError("Enter an equipment name, type and quantity from 1 to 99.")
        }
        let minimum = try NellDraftNumber.decimal(minimumWeight, field: "minimum weight")
        let maximum = try NellDraftNumber.decimal(maximumWeight, field: "maximum weight")
        guard [minimum, maximum].compactMap({ $0 }).allSatisfy({ $0 <= 2_000 }) else {
            throw NellDraftError("Enter weights from 0 to 2000 kg or leave them blank.")
        }
        if let minimum, let maximum, minimum > maximum {
            throw NellDraftError("Minimum weight cannot be greater than maximum weight.")
        }
        return (minimum, maximum)
    }
}
