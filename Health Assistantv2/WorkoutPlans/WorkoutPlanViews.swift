import Foundation
import SwiftData
import SwiftUI

struct WorkoutPlansView: View {
    @Query(sort: \WorkoutPlan.updatedAt, order: .reverse) private var plans: [WorkoutPlan]
    @State private var showingNewPlan = false

    var body: some View {
        List {
            Section {
                if activePlans.isEmpty {
                    ContentUnavailableView(
                        "No workout plans",
                        systemImage: "list.clipboard",
                        description: Text("Create a plan manually or ask the assistant to draft one for review.")
                    )
                } else {
                    ForEach(activePlans, id: \.id) { plan in
                        NavigationLink {
                            WorkoutPlanEditorView(plan: plan)
                        } label: {
                            planRow(plan)
                        }
                    }
                }
            } header: {
                Text("Saved plans")
            } footer: {
                Text("Plans are editable and stored on this device. Review and start a saved plan from Train.")
            }

            if !archivedPlans.isEmpty {
                Section("Archived") {
                    ForEach(archivedPlans, id: \.id) { plan in
                        NavigationLink {
                            WorkoutPlanEditorView(plan: plan)
                        } label: {
                            planRow(plan)
                        }
                    }
                }
            }
        }
        .navigationTitle("Workout plans")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingNewPlan = true
                } label: {
                    Label("New plan", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showingNewPlan) {
            NavigationStack { WorkoutPlanEditorView() }
        }
    }

    private var activePlans: [WorkoutPlan] { plans.filter { !$0.isArchived } }
    private var archivedPlans: [WorkoutPlan] { plans.filter(\.isArchived) }

    private func planRow(_ plan: WorkoutPlan) -> some View {
        HStack(spacing: 12) {
            Image(systemName: plan.source == .assistant ? "sparkles" : "list.clipboard")
                .foregroundStyle(plan.isArchived ? Color.secondary : Theme.evergreen)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text(plan.title)
                    .font(.headline)
                Text(planSummary(plan))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }

    private func planSummary(_ plan: WorkoutPlan) -> String {
        var parts = ["\(plan.steps.count) step(s)"]
        if let minutes = plan.estimatedDurationMinutes { parts.append("\(minutes) min") }
        if let location = plan.locationNameSnapshot { parts.append(location) }
        return parts.joined(separator: " · ")
    }
}

struct WorkoutPlanEditorView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \WorkoutLocation.updatedAt, order: .reverse) private var allLocations: [WorkoutLocation]
    @State private var edit: NellEdit<NellPlanDraft>
    @State private var editing: NellPlanStepDraft?
    @State private var removing: NellPlanStepDraft?
    @State private var confirmingArchive = false

    init(plan: WorkoutPlan? = nil) {
        _edit = State(initialValue: NellEdit(NellPlanDraft(plan)))
    }

    private var repo: HealthDataRepository { HealthDataRepository(context: modelContext) }
    private var isNew: Bool { edit.original.id == nil }
    private var locations: [WorkoutLocation] { allLocations.filter(\.isActive) }

    var body: some View {
        Form {
            Section("Plan") {
                TextField("Title", text: $edit.draft.title)
                TextField("Goal or focus", text: $edit.draft.goal, axis: .vertical)
                    .lineLimit(2...4)
                NellOptionalStepper(title: "Estimated duration", value: $edit.draft.estimatedDurationMinutes,
                                    range: 5...240, step: 5, unit: " min")
                NellOptionalStepper(title: "Target effort", value: $edit.draft.targetEffort,
                                    range: 1...10, unit: "/10")
            }

            environmentSection
            stepsSection

            Section("Notes") {
                TextField("Plan notes", text: $edit.draft.notes, axis: .vertical)
                    .lineLimit(2...6)
            }

            if !isNew {
                Section {
                    Button(edit.draft.isArchived ? "Restore plan" : "Archive plan") {
                        if edit.draft.isArchived { edit.draft.isArchived = false }
                        else { confirmingArchive = true }
                    }
                    .confirmationDialog("Archive this plan?", isPresented: $confirmingArchive,
                                        titleVisibility: .visible) {
                        Button("Archive", role: .destructive) { edit.draft.isArchived = true }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("After Save, this plan will be hidden from active plans. Recorded workouts will stay in your history.")
                    }
                } footer: {
                    if edit.draft.isArchived != edit.original.isArchived {
                        Text(edit.draft.isArchived ? "Save to archive this plan." : "Save to restore this plan.")
                    }
                }
            }
        }
        .navigationTitle(isNew ? "New workout plan" : edit.original.title)
        .navigationBarTitleDisplayMode(.inline)
        .editorActions(edit, sheet: isNew) { try repo.savePlan(edit) }
        .sheet(item: $editing) { step in
            NavigationStack {
                WorkoutStepEditorView(step: step, isNew: !edit.draft.steps.contains(step)) { updated in
                    if let index = edit.draft.steps.firstIndex(where: { $0.id == updated.id }) {
                        edit.draft.steps[index] = updated
                    } else {
                        edit.draft.steps.append(updated)
                    }
                }
            }
        }
    }

    private var environmentSection: some View {
        Section {
            Picker("Location", selection: selectedLocation) {
                Text("No location selected").tag(nil as UUID?)
                if let id = edit.original.location.id, !locations.contains(where: { $0.id == id }) {
                    Text("\(edit.original.location.name ?? "Saved location") (unavailable)").tag(Optional(id))
                }
                if let id = edit.draft.location.id, id != edit.original.location.id,
                   !locations.contains(where: { $0.id == id }) {
                    Text("Unavailable location").tag(Optional(id))
                }
                ForEach(locations, id: \.id) { location in
                    Text(location.name).tag(Optional(location.id))
                }
            }

            if let name = edit.draft.location.name {
                LabeledContent("Plan snapshot", value: name)
            }
            if let summary = edit.draft.location.equipment, !summary.isEmpty {
                Text(summary).font(.callout).foregroundStyle(.secondary)
            }
            if let current = locations.first(where: { $0.id == edit.draft.location.id }),
               repo.planLocation(current) != edit.draft.location {
                Button("Use current location and equipment") {
                    edit.draft.location = repo.planLocation(current)
                }
            }
            if edit.draft.location.id == nil, edit.draft.location != NellPlanLocation() {
                Button("Clear saved snapshot") { edit.draft.location = NellPlanLocation() }
            }
        } header: {
            Text("Workout environment")
        } footer: {
            Text("The plan keeps a snapshot of the location and available equipment. Changes take effect when you save.")
        }
    }

    private var selectedLocation: Binding<UUID?> {
        Binding(get: { edit.draft.location.id }, set: { id in
            if id == edit.original.location.id, id != nil {
                edit.draft.location = edit.original.location
            } else if let location = locations.first(where: { $0.id == id }) {
                edit.draft.location = repo.planLocation(location)
            } else if id == nil {
                edit.draft.location = NellPlanLocation()
            }
        })
    }

    private var stepsSection: some View {
        Section {
            ForEach(Array(edit.draft.steps.enumerated()), id: \.element.id) { index, step in
                Button {
                    editing = step
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(index + 1). \(step.title)").font(.headline)
                        Text(stepSummary(step))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: NellLayout.minimumTouchTarget, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Edit this step in the plan draft.")
                .accessibilityAction(named: "Remove step") { removing = step }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button("Remove", role: .destructive) { removing = step }
                }
            }
            .onMove { source, destination in
                edit.draft.steps.move(fromOffsets: source, toOffset: destination)
            }

            Button {
                editing = NellPlanStepDraft()
            } label: {
                Label("Add step", systemImage: "plus")
            }
        } header: {
            HStack {
                Text("Steps")
                Spacer()
                EditButton()
            }
        } footer: {
            Text("Use Edit to reorder steps. Save the plan to keep your changes.")
        }
        .confirmationDialog("Remove step?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible, presenting: removing) { step in
            Button("Remove", role: .destructive) {
                edit.draft.steps.removeAll { $0.id == step.id }
            }
            Button("Keep step", role: .cancel) {}
        } message: { step in
            Text("Saving the plan will remove \(step.title). Recorded workouts will stay in your history.")
        }
    }

    private func stepSummary(_ step: NellPlanStepDraft) -> String {
        var parts = [step.type.displayName]
        if let sets = step.sets { parts.append("\(sets) sets") }
        if let reps = step.reps { parts.append("\(reps) reps") }
        if step.minutes > 0 { parts.append("\(step.minutes) min") }
        if step.seconds > 0 { parts.append("\(step.seconds) sec") }
        if !step.distance.isEmpty { parts.append("\(step.distance) m") }
        if !step.weight.isEmpty { parts.append("\(step.weight) kg") }
        if !step.equipment.isEmpty { parts.append(step.equipment) }
        if let rest = step.restSeconds { parts.append("rest \(rest) sec") }
        return parts.joined(separator: " · ")
    }
}

private struct WorkoutStepEditorView: View {
    @State private var edit: NellEdit<NellPlanStepDraft>
    @State private var pendingType: WorkoutStepType?
    let isNew: Bool
    let apply: @MainActor (NellPlanStepDraft) -> Void

    init(step: NellPlanStepDraft, isNew: Bool, apply: @escaping @MainActor (NellPlanStepDraft) -> Void) {
        _edit = State(initialValue: NellEdit(step))
        self.isNew = isNew
        self.apply = apply
    }

    private var type: WorkoutStepType { edit.draft.type }

    private var selectedType: Binding<WorkoutStepType> {
        Binding(get: { type }, set: { next in
            let change = edit.draft.changingType(to: next)
            if change.cleared.isEmpty { edit.draft = change.draft }
            else { pendingType = next }
        })
    }

    var body: some View {
        Form {
            Section {
                Picker("Type", selection: selectedType) {
                    ForEach(WorkoutStepType.allCases) { type in
                        Label(type.displayName, systemImage: type.systemImage).tag(type)
                    }
                }
                .confirmationDialog("Change movement type?", isPresented: Binding(
                    get: { pendingType != nil }, set: { if !$0 { pendingType = nil } }
                ), titleVisibility: .visible, presenting: pendingType) { next in
                    Button("Change type and clear targets", role: .destructive) {
                        edit.draft = edit.draft.changingType(to: next).draft
                    }
                    Button("Keep current type", role: .cancel) {}
                } message: { next in
                    let fields = edit.draft.changingType(to: next).cleared.formatted()
                    Text("Changing to \(next.displayName) will clear \(fields). Your instructions and notes will stay.")
                }
                TextField("Title", text: $edit.draft.title)
                TextField("Instructions", text: $edit.draft.instruction, axis: .vertical)
                    .lineLimit(2...5)
            } header: {
                Text("Step")
            } footer: {
                Text("Apply updates the draft. Save the plan to keep this step.")
            }

            if type.supportsSets || type.supportsReps {
                Section("Volume") {
                    if type.supportsSets {
                        NellOptionalStepper(title: "Sets", value: $edit.draft.sets, range: 1...20)
                    }
                    if type.supportsReps {
                        NellOptionalStepper(title: "Reps", value: $edit.draft.reps, range: 1...100)
                    }
                    Picker("Side", selection: $edit.draft.sideRaw) {
                        ForEach(WorkoutStepSide.allCases) { side in
                            Text(side.displayName).tag(side.rawValue)
                        }
                    }
                }
            }

            if type.supportsDuration {
                Section("Duration") {
                    Stepper("Minutes: \(edit.draft.minutes)", value: $edit.draft.minutes, in: 0...180)
                    Stepper("Seconds: \(edit.draft.seconds)", value: $edit.draft.seconds, in: 0...59)
                }
            }

            if type.supportsDistance {
                Section("Distance") {
                    TextField("Distance in meters", text: $edit.draft.distance)
                        .keyboardType(.decimalPad)
                }
            }

            if type.supportsLoad || type.supportsRestAfter {
                Section("Load and recovery") {
                    if type.supportsLoad {
                        TextField("Target weight (kg), optional", text: $edit.draft.weight)
                            .keyboardType(.decimalPad)
                    }
                    if type.supportsRestAfter {
                        NellOptionalStepper(title: "Rest after", value: $edit.draft.restSeconds,
                                            range: 0...600, step: 15, unit: " sec")
                    }
                }
            }

            Section("Equipment and notes") {
                TextField("Equipment, optional", text: $edit.draft.equipment)
                TextField("Notes", text: $edit.draft.notes, axis: .vertical)
                    .lineLimit(2...5)
            }
        }
        .navigationTitle(isNew ? "Add step" : "Edit step")
        .navigationBarTitleDisplayMode(.inline)
        .editorActions(edit, sheet: true, title: "Apply") {
            _ = try edit.draft.targets(comparedTo: edit.original)
            apply(edit.draft)
        }
    }
}

#Preview {
    NavigationStack { WorkoutPlansView() }
        .modelContainer(PersistenceController.preview.container)
}