import Foundation
import SwiftData
import SwiftUI

struct WorkoutLocationsView: View {
    @Query(sort: \WorkoutLocation.updatedAt, order: .reverse) private var locations: [WorkoutLocation]
    @State private var showingNewLocation = false

    var body: some View {
        List {
            Section {
                if activeLocations.isEmpty {
                    ContentUnavailableView(
                        "No workout locations",
                        systemImage: "mappin.and.ellipse",
                        description: Text("Add Home, a gym, or another place so plans can use only equipment you actually have.")
                    )
                } else {
                    ForEach(activeLocations, id: \.id) { location in
                        NavigationLink {
                            WorkoutLocationEditorView(location: location)
                        } label: {
                            locationRow(location)
                        }
                    }
                }
            } header: {
                Text("Active locations")
            } footer: {
                Text("Locations and equipment are stored on this device and can be shared with the assistant as compact context.")
            }

            if !archivedLocations.isEmpty {
                Section("Archived") {
                    ForEach(archivedLocations, id: \.id) { location in
                        NavigationLink {
                            WorkoutLocationEditorView(location: location)
                        } label: {
                            locationRow(location)
                        }
                    }
                }
            }
        }
        .navigationTitle("Workout locations")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingNewLocation = true
                } label: {
                    Label("Add location", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showingNewLocation) {
            NavigationStack { WorkoutLocationEditorView() }
        }
    }

    private var activeLocations: [WorkoutLocation] {
        locations.filter(\.isActive)
    }

    private var archivedLocations: [WorkoutLocation] {
        locations.filter { !$0.isActive }
    }

    private func locationRow(_ location: WorkoutLocation) -> some View {
        HStack(spacing: 12) {
            Image(systemName: location.category.systemImage)
                .foregroundStyle(location.isActive ? Theme.evergreen : .secondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(location.name)
                    .font(.headline)
                Text("\(location.equipment.filter(\.isAvailable).count) available item(s)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct WorkoutLocationEditorView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var edit: NellEdit<NellLocationDraft>
    @State private var editing: NellEquipmentDraft?
    @State private var removing: NellEquipmentDraft?
    @State private var confirmingArchive = false

    init(location: WorkoutLocation? = nil) {
        _edit = State(initialValue: NellEdit(NellLocationDraft(location)))
    }

    private var isNew: Bool { edit.original.id == nil }

    var body: some View {
        Form {
            Section("Location") {
                TextField("Name", text: $edit.draft.name)
                Picker("Type", selection: $edit.draft.categoryRaw) {
                    ForEach(WorkoutLocationCategory.allCases) { category in
                        Text(category.displayName).tag(category.rawValue)
                    }
                }
                TextField("Notes", text: $edit.draft.notes, axis: .vertical)
                    .lineLimit(2...4)
                TextField("Space or setup limitations", text: $edit.draft.spaceLimitations, axis: .vertical)
                    .lineLimit(2...4)
            }

            Section {
                ForEach(sortedEquipment) { item in
                    equipmentRow(item)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Remove", role: .destructive) { removing = item }
                        }
                }
                Button {
                    editing = NellEquipmentDraft()
                } label: {
                    Label("Add equipment", systemImage: "plus")
                }
            } header: {
                Text("Equipment")
            } footer: {
                Text("Save the location to keep equipment changes. Unavailable items stay in your inventory.")
            }
            .confirmationDialog("Remove equipment?", isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }
            ), titleVisibility: .visible, presenting: removing) { item in
                Button("Remove", role: .destructive) {
                    edit.draft.equipment.removeAll { $0.id == item.id }
                }
                Button("Keep equipment", role: .cancel) {}
            } message: { item in
                Text("Saving this location will remove \(item.name) from its inventory.")
            }

            Section("Quick suggestions") {
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(spacing: 8) {
                        ForEach(suggestions, id: \.category.rawValue) { suggestion in
                            Button {
                                addSuggestion(suggestion)
                            } label: {
                                Label(suggestion.name, systemImage: "plus.circle")
                                    .font(.subheadline)
                                    .padding(.horizontal, 10)
                                    .frame(minHeight: NellLayout.minimumTouchTarget)
                                    .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(hasSuggestion(suggestion))
                            .accessibilityHint("Adds this item to the location draft.")
                        }
                    }
                }
            }

            if !isNew {
                Section {
                    Button(edit.draft.isActive ? "Archive location" : "Restore location") {
                        if edit.draft.isActive { confirmingArchive = true }
                        else { edit.draft.isActive = true }
                    }
                    .confirmationDialog("Archive this location?", isPresented: $confirmingArchive,
                                        titleVisibility: .visible) {
                        Button("Archive", role: .destructive) { edit.draft.isActive = false }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("After Save, the location will be hidden from new plans. Its equipment will be kept.")
                    }
                } footer: {
                    if edit.draft.isActive != edit.original.isActive {
                        Text(edit.draft.isActive ? "Save to restore this location." : "Save to archive this location.")
                    }
                }
            }
        }
        .navigationTitle(isNew ? "Add location" : edit.original.name)
        .navigationBarTitleDisplayMode(.inline)
        .editorActions(edit, sheet: isNew) {
            try HealthDataRepository(context: modelContext).saveLocation(edit)
        }
        .sheet(item: $editing) { item in
            NavigationStack {
                EquipmentEditorView(item: item, isNew: !edit.draft.equipment.contains(item)) { updated in
                    if let index = edit.draft.equipment.firstIndex(where: { $0.id == updated.id }) {
                        edit.draft.equipment[index] = updated
                    } else {
                        edit.draft.equipment.append(updated)
                    }
                }
            }
        }
    }

    private var sortedEquipment: [NellEquipmentDraft] {
        edit.draft.equipment.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private func equipmentRow(_ item: NellEquipmentDraft) -> some View {
        Button {
            editing = item
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.headline)
                Text(equipmentDetail(item))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: NellLayout.minimumTouchTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Edit this equipment in the location draft.")
        .accessibilityAction(named: "Remove equipment") { removing = item }
    }

    private func equipmentDetail(_ item: NellEquipmentDraft) -> String {
        var parts = [EquipmentCategory(rawValue: item.categoryRaw)?.displayName ?? item.categoryRaw,
                     item.isAvailable ? "Available" : "Unavailable", "Quantity \(item.quantity)"]
        if !item.minimumWeight.isEmpty { parts.append("Min \(item.minimumWeight) kg") }
        if !item.maximumWeight.isEmpty { parts.append("Max \(item.maximumWeight) kg") }
        if !item.resistance.isEmpty { parts.append(item.resistance) }
        return parts.joined(separator: " · ")
    }

    private var suggestions: [EquipmentSuggestion] {
        switch WorkoutLocationCategory(rawValue: edit.draft.categoryRaw) {
        case .home: EquipmentSuggestion.home
        case .gym: EquipmentSuggestion.gym
        default: EquipmentSuggestion.general
        }
    }

    private func hasSuggestion(_ suggestion: EquipmentSuggestion) -> Bool {
        edit.draft.equipment.contains {
            $0.categoryRaw == suggestion.category.rawValue
                || $0.name.caseInsensitiveCompare(suggestion.name) == .orderedSame
        }
    }

    private func addSuggestion(_ suggestion: EquipmentSuggestion) {
        guard !hasSuggestion(suggestion) else { return }
        var item = NellEquipmentDraft()
        item.name = suggestion.name
        item.categoryRaw = suggestion.category.rawValue
        edit.draft.equipment.append(item)
    }
}

private struct EquipmentEditorView: View {
    @State private var edit: NellEdit<NellEquipmentDraft>
    let isNew: Bool
    let apply: @MainActor (NellEquipmentDraft) -> Void

    init(item: NellEquipmentDraft, isNew: Bool, apply: @escaping @MainActor (NellEquipmentDraft) -> Void) {
        _edit = State(initialValue: NellEdit(item))
        self.isNew = isNew
        self.apply = apply
    }

    var body: some View {
        Form {
            Section {
                Picker("Type", selection: $edit.draft.categoryRaw) {
                    ForEach(EquipmentCategory.allCases) { category in
                        Text(category.displayName).tag(category.rawValue)
                    }
                }
                .onChange(of: edit.draft.categoryRaw) { _, newValue in
                    guard edit.draft.name.trimmed.isEmpty,
                          let category = EquipmentCategory(rawValue: newValue),
                          category != .custom else { return }
                    edit.draft.name = category.displayName
                }
                TextField("Name", text: $edit.draft.name)
                    .accessibilityIdentifier("location.equipment.name")
                Stepper("Quantity: \(edit.draft.quantity)", value: $edit.draft.quantity, in: 1...99)
                Toggle("Currently available", isOn: $edit.draft.isAvailable)
            } header: {
                Text("Equipment")
            } footer: {
                Text("Apply updates the draft. Save the location to keep this equipment.")
            }

            Section("Load or resistance") {
                TextField("Minimum weight (kg)", text: $edit.draft.minimumWeight)
                    .keyboardType(.decimalPad)
                TextField("Maximum weight (kg)", text: $edit.draft.maximumWeight)
                    .keyboardType(.decimalPad)
                TextField("Resistance details, e.g. light and medium bands", text: $edit.draft.resistance, axis: .vertical)
                    .lineLimit(2...4)
            }

            Section("Notes") {
                TextField("Setup, condition, or limitations", text: $edit.draft.notes, axis: .vertical)
                    .lineLimit(2...4)
            }
        }
        .navigationTitle(isNew ? "Add equipment" : "Edit equipment")
        .navigationBarTitleDisplayMode(.inline)
        .editorActions(edit, sheet: true, title: "Apply") {
            _ = try edit.draft.weights()
            apply(edit.draft)
        }
    }
}

private struct EquipmentSuggestion: Sendable {
    let name: String
    let category: EquipmentCategory

    static let home: [EquipmentSuggestion] = [
        .init(name: "Yoga mat", category: .yogaMat),
        .init(name: "Stability ball", category: .stabilityBall),
        .init(name: "Mini resistance bands", category: .miniResistanceBands),
        .init(name: "Long resistance bands", category: .longResistanceBands),
        .init(name: "Foam balance pad", category: .foamBalancePad),
        .init(name: "Wobble board", category: .wobbleBoard),
        .init(name: "Dumbbells", category: .dumbbells),
    ]

    static let gym: [EquipmentSuggestion] = [
        .init(name: "Squat rack", category: .squatRack),
        .init(name: "Cable station", category: .cableStation),
        .init(name: "Leg press", category: .legPress),
        .init(name: "Hamstring curl", category: .hamstringCurl),
        .init(name: "Stationary bike", category: .stationaryBike),
        .init(name: "Treadmill", category: .treadmill),
    ]

    static let general: [EquipmentSuggestion] = [
        .init(name: "Bodyweight", category: .bodyweight),
        .init(name: "Yoga mat", category: .yogaMat),
        .init(name: "Resistance bands", category: .longResistanceBands),
    ]
}

#Preview {
    NavigationStack { WorkoutLocationsView() }
        .modelContainer(PersistenceController.preview.container)
}
