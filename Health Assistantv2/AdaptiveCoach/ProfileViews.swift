import Foundation
import SwiftData
import SwiftUI

struct ProfileView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var initial: NellProfileDraft?
    @State private var readFailed = false

    var body: some View {
        Group {
            if let initial {
                ProfileForm(initial: initial)
            } else if readFailed {
                ContentUnavailableView {
                    Label("Couldn’t load your profile", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("Try again before editing your saved details.")
                } actions: {
                    Button("Try again", action: load)
                }
            } else {
                ProgressView("Loading your profile…").onAppear(perform: load)
            }
        }
        .navigationTitle("Profile & coaching")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func load() {
        do {
            let reader = ModelContext(modelContext.container)
            let profile = try HealthDataRepository(context: reader).existingProfileChecked()
            initial = NellProfileDraft(profile)
        } catch {
            readFailed = true
        }
    }
}

private struct ProfileForm: View {
    @Environment(\.modelContext) private var modelContext
    @State private var edit: NellEdit<NellProfileDraft>

    init(initial: NellProfileDraft) {
        _edit = State(initialValue: NellEdit(initial))
    }

    var body: some View {
        Form {
            Section {
                Picker("Units", selection: $edit.draft.unitSystemRaw) {
                    ForEach(CoachUnitSystem.allCases) { unit in
                        Text(unit.displayName).tag(unit.rawValue)
                    }
                }

                Picker("Primary goal", selection: $edit.draft.primaryGoalRaw) {
                    ForEach(CoachGoal.allCases) { goal in
                        Text(goal.displayName).tag(goal.rawValue)
                    }
                }

                if !edit.original.goalDetail.isEmpty || !edit.draft.goalDetail.isEmpty
                    || edit.draft.primaryGoalRaw == CoachGoal.custom.rawValue
                    || edit.draft.primaryGoalRaw == CoachGoal.returnToSport.rawValue {
                    TextField("Goal details", text: $edit.draft.goalDetail, axis: .vertical)
                        .lineLimit(2...4)
                }

                Picker("Experience", selection: $edit.draft.experienceLevelRaw) {
                    ForEach(CoachExperienceLevel.allCases) { level in
                        Text(level.displayName).tag(level.rawValue)
                    }
                }
            } header: {
                Text("Training profile")
            } footer: {
                Text("These details help the assistant make realistic suggestions. You remain in control of every saved plan or change.")
            }

            Section("Availability") {
                NellOptionalStepper(title: "Training days per week", value: $edit.draft.weeklyTrainingDays,
                                    range: 1...7)
                NellOptionalStepper(title: "Preferred session", value: $edit.draft.preferredSessionMinutes,
                                    range: 10...180, step: 5, unit: " min")
            }

            Section("Preferences") {
                TextField(
                    "Preferred activities, separated by commas",
                    text: $edit.draft.preferredActivitiesText,
                    axis: .vertical
                )
                .lineLimit(2...4)

                TextField(
                    "General preferences",
                    text: $edit.draft.generalPreferences,
                    axis: .vertical
                )
                .lineLimit(2...5)

                TextField("Private notes", text: $edit.draft.notes, axis: .vertical)
                    .lineLimit(2...5)
                    .accessibilityIdentifier("profile.coaching.notes")
            }

            Section("Your information") {
                NavigationLink {
                    HealthConsiderationsView()
                } label: {
                    Label("Movement considerations", systemImage: "figure.mind.and.body")
                }

                NavigationLink {
                    BodyMetricsView()
                } label: {
                    Label("Body measurements", systemImage: "scalemass")
                }

                NavigationLink {
                    WorkoutLocationsView()
                } label: {
                    Label("Workout locations & equipment", systemImage: "mappin.and.ellipse")
                }
            }
        }
        .editorActions(edit) {
            try HealthDataRepository(context: modelContext).saveProfile(edit)
        }
    }
}

// MARK: - Health considerations

struct HealthConsiderationsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \HealthConsideration.updatedAt, order: .reverse)
    private var considerations: [HealthConsideration]

    @State private var showingEditor = false
    @State private var archiveFailed = false
    @State private var editingConsideration: HealthConsideration?

    private var repo: HealthDataRepository { HealthDataRepository(context: modelContext) }

    var body: some View {
        List {
            Section {
                if active.isEmpty {
                    ContentUnavailableView(
                        "No considerations yet",
                        systemImage: "figure.mind.and.body",
                        description: Text("Add anything you want future workout suggestions to account for.")
                    )
                } else {
                    ForEach(active, id: \.id) { item in
                        considerationRow(item)
                            .swipeActions(edge: .trailing) {
                                Button("Archive") {
                                    do { try repo.archiveConsideration(item) }
                                    catch { archiveFailed = true }
                                }
                                .tint(.secondary)
                            }
                    }
                }
            } header: {
                Text("Active")
            } footer: {
                Text("These are your own reports and preferences, not medical assessments. The assistant may use them only for conservative adjustments.")
            }

            if !archived.isEmpty {
                Section("Archived") {
                    ForEach(archived, id: \.id) { item in
                        considerationRow(item)
                    }
                }
            }
        }
        .navigationTitle("Movement considerations")
        .alert("Couldn’t archive this consideration. Please try again.", isPresented: $archiveFailed) {
            Button("OK", role: .cancel) {}
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editingConsideration = nil
                    showingEditor = true
                } label: {
                    Label("Add consideration", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showingEditor) {
            NavigationStack {
                HealthConsiderationEditorView(consideration: editingConsideration)
            }
        }
    }

    private var active: [HealthConsideration] {
        considerations.filter { $0.status != .archived }
    }

    private var archived: [HealthConsideration] {
        considerations.filter { $0.status == .archived }
    }

    private func considerationRow(_ item: HealthConsideration) -> some View {
        Button {
            editingConsideration = item
            showingEditor = true
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(item.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(item.status.displayName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text([item.side == .unspecified ? nil : item.side.displayName, item.bodyArea.displayName, item.category.displayName]
                    .compactMap { $0 }
                    .joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(Theme.moss)
                Text(item.userDescription)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            .padding(.vertical, 3)
        }
        .buttonStyle(.plain)
    }
}

private struct HealthConsiderationEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let consideration: HealthConsideration?
    @State private var submission = NellManualSave()
    @State private var edited = false

    @State private var title: String
    @State private var bodyAreaRaw: String
    @State private var sideRaw: String
    @State private var categoryRaw: String
    @State private var descriptionText: String
    @State private var statusRaw: String
    @State private var approximateWhen: String
    @State private var guidance: String

    init(consideration: HealthConsideration?) {
        self.consideration = consideration
        _title = State(initialValue: consideration?.title ?? "")
        _bodyAreaRaw = State(initialValue: consideration?.bodyAreaRaw ?? HealthBodyArea.other.rawValue)
        _sideRaw = State(initialValue: consideration?.sideRaw ?? BodySide.unspecified.rawValue)
        _categoryRaw = State(initialValue: consideration?.categoryRaw ?? HealthConsiderationCategory.custom.rawValue)
        _descriptionText = State(initialValue: consideration?.userDescription ?? "")
        _statusRaw = State(initialValue: consideration?.statusRaw ?? HealthConsiderationStatus.active.rawValue)
        _approximateWhen = State(initialValue: consideration?.approximateWhen ?? "")
        _guidance = State(initialValue: consideration?.userGuidance ?? "")
    }

    private var repo: HealthDataRepository { HealthDataRepository(context: modelContext) }

    var body: some View {
        Form {
            Section("What should the coach account for?") {
                TextField("Short title, e.g. Left knee", text: $title)

                Picker("Body area", selection: $bodyAreaRaw) {
                    ForEach(HealthBodyArea.allCases) { area in
                        Text(area.displayName).tag(area.rawValue)
                    }
                }

                Picker("Side", selection: $sideRaw) {
                    ForEach(BodySide.allCases) { side in
                        Text(side.displayName).tag(side.rawValue)
                    }
                }

                Picker("Type", selection: $categoryRaw) {
                    ForEach(HealthConsiderationCategory.allCases) { category in
                        Text(category.displayName).tag(category.rawValue)
                    }
                }
            }

            Section {
                TextEditor(text: $descriptionText)
                    .accessibilityLabel("Your description")
                    .frame(minHeight: 100)
            } header: {
                Text("Your description")
            } footer: {
                Text("Use your own words. The app stores this as a user-reported fact, not a diagnosis.")
            }

            Section("Optional context") {
                TextField("When, approximately", text: $approximateWhen)
                TextField("Guidance you were given", text: $guidance, axis: .vertical)
                    .lineLimit(2...5)
                Picker("Status", selection: $statusRaw) {
                    ForEach(HealthConsiderationStatus.allCases) { status in
                        Text(status.displayName).tag(status.rawValue)
                    }
                }
            }
        }
        .navigationTitle(consideration == nil ? "Add consideration" : "Edit consideration")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save)
                    .disabled(submission.blocked || title.trimmed.isEmpty || descriptionText.trimmed.isEmpty)
            }
        }
        .onChange(of: [title, bodyAreaRaw, sideRaw, categoryRaw, descriptionText, statusRaw, approximateWhen, guidance]) {
            edited = true
        }
        .protectDraft(edited, closeTitle: "Cancel", message: submission.message)
    }

    private func save() {
        let saved = submission.submit {
            if let consideration {
                try repo.updateConsideration(consideration) {
                    consideration.confirmedByUser = true
                    consideration.title = title.trimmed
                    consideration.bodyAreaRaw = bodyAreaRaw
                    consideration.sideRaw = sideRaw
                    consideration.categoryRaw = categoryRaw
                    consideration.userDescription = descriptionText.trimmed
                    consideration.statusRaw = statusRaw
                    consideration.approximateWhen = approximateWhen.nilIfBlank
                    consideration.userGuidance = guidance.nilIfBlank
                }
            } else {
                try repo.addConsideration(
                    HealthConsideration(
                        title: title.trimmed,
                        bodyArea: HealthBodyArea(rawValue: bodyAreaRaw) ?? .other,
                        side: BodySide(rawValue: sideRaw) ?? .unspecified,
                        category: HealthConsiderationCategory(rawValue: categoryRaw) ?? .custom,
                        userDescription: descriptionText.trimmed,
                        status: HealthConsiderationStatus(rawValue: statusRaw) ?? .active,
                        approximateWhen: approximateWhen.nilIfBlank,
                        userGuidance: guidance.nilIfBlank
                    )
                )
            }
        }
        if saved { dismiss() }
    }
}

// MARK: - Body metrics

struct BodyMetricsView: View {
    @Query(sort: \BodyMetricEntry.timestamp, order: .reverse) private var entries: [BodyMetricEntry]
    @Query(sort: \HealthProfile.createdAt, order: .forward) private var profiles: [HealthProfile]
    @State private var showingAdd = false

    private var unitSystem: CoachUnitSystem { profiles.first?.unitSystem ?? .metric }

    var body: some View {
        List {
            Section("Current") {
                if let trend = BodyMetricTrendSnapshot.trend(entries: entries, calendar: .current) {
                    if let weight = trend.latestWeightKilograms, let date = trend.latestWeightDate {
                        LabeledContent(weightText(weight)) { Text(date, style: .date) }
                    }
                    if let height = trend.latestHeightCentimeters, let date = trend.latestHeightDate {
                        LabeledContent(heightText(height)) { Text(date, style: .date) }
                    }
                    if trend.healthImportsMayBeStale == true {
                        Text("Includes saved Apple Health measurements. Check History for sync dates.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let text = trendText(trend) {
                        Label(text, systemImage: "chart.line.uptrend.xyaxis")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ContentUnavailableView(
                        "No measurements yet",
                        systemImage: "scalemass",
                        description: Text("Add a measurement to start a private on-device trend.")
                    )
                }
            }

            if !entries.isEmpty {
                Section("History") {
                    ForEach(entries, id: \.id) { entry in
                        metricRow(entry)
                    }
                }
            }
        }
        .navigationTitle("Body measurements")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingAdd = true
                } label: {
                    Label("Add measurement", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showingAdd) {
            NavigationStack {
                BodyMetricEditorView(unitSystem: unitSystem)
            }
        }
    }

    private func metricRow(_ entry: BodyMetricEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if let weight = entry.weightKilograms, BodyMetricTrendSnapshot.valid(weight) {
                    Text(weightText(weight))
                        .font(.headline)
                }
                if let height = entry.heightCentimeters, BodyMetricTrendSnapshot.valid(height) {
                    Text(heightText(height))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(entry.timestamp, format: .dateTime.day().month().year())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if entry.sourceRaw == BodyMetricSource.healthKit.rawValue {
                let day = entry.timestamp
                if entry.weightKilograms != nil {
                    Text("Weight · \(HealthSync.shared.detail(for: .weight, day: day))").font(.caption)
                }
                if entry.heightCentimeters != nil {
                    Text("Height · \(HealthSync.shared.detail(for: .height, day: day))").font(.caption)
                }
            }
            if let note = entry.note, !note.isEmpty {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func trendText(_ trend: BodyMetricTrendSnapshot) -> String? {
        guard let change = trend.weightChangeKilograms, let from = trend.comparisonWeightDate,
              let to = trend.latestWeightDate else { return nil }
        let displayed = unitSystem == .metric ? change : change * 2.204_622_621_8
        let unit = unitSystem == .metric ? "kg" : "lb"
        let dates = from.formatted(date: .abbreviated, time: .omitted) + " – " +
            to.formatted(date: .abbreviated, time: .omitted)
        let sign = displayed < 0 ? "−" : (displayed > 0 ? "+" : "")
        return "Weight change \(sign)\(NellMeasurementFormat.value(abs(displayed), unit: unit)) (\(dates))"
    }

    private func weightText(_ kilograms: Double) -> String {
        let displayed = unitSystem == .metric ? kilograms : kilograms * 2.204_622_621_8
        return NellMeasurementFormat.value(displayed, unit: unitSystem == .metric ? "kg" : "lb")
    }

    private func heightText(_ centimeters: Double) -> String {
        if unitSystem == .metric {
            return NellMeasurementFormat.value(centimeters, unit: "cm")
        }
        let totalInches = Int((centimeters / 2.54).rounded())
        return "\(totalInches / 12) ft \(totalInches % 12) in"
    }
}

private struct BodyMetricEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let unitSystem: CoachUnitSystem

    @State private var draft = NellMeasurementDraft()
    @State private var submission = NellManualSave()

    private var repo: HealthDataRepository { HealthDataRepository(context: modelContext) }

    var body: some View {
        Form {
            Section("Measurement") {
                DatePicker("Date", selection: $draft.date, in: ...Date.now, displayedComponents: .date)
                TextField(
                    unitSystem == .metric ? "Weight (kg)" : "Weight (lb)",
                    text: $draft.weight
                )
                .keyboardType(.decimalPad)

                TextField(
                    unitSystem == .metric ? "Height (cm)" : "Height (inches)",
                    text: $draft.height
                )
                .keyboardType(.decimalPad)
            }

            Section {
                TextField("Optional note", text: $draft.note, axis: .vertical)
                    .lineLimit(2...4)
            } footer: {
                Text("Measurements are stored locally. BMI is not stored; it can be derived later if you choose to view it.")
            }
        }
        .onChange(of: draft) { submission.clearMessage() }
        .navigationTitle("Add measurement")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    if submission.submit({ try repo.addBodyMetricChecked(draft.record(units: unitSystem)) }) {
                        dismiss()
                    }
                }
                .disabled(submission.blocked)
            }
        }
        .protectDraft(!draft.weight.isEmpty || !draft.height.isEmpty || !draft.note.isEmpty ||
                      !Calendar.current.isDateInToday(draft.date), closeTitle: "Cancel", message: submission.message)
    }
}

private extension String {
    var nilIfBlank: String? {
        let value = trimmed
        return value.isEmpty ? nil : value
    }
}

#Preview {
    NavigationStack { ProfileView() }
        .modelContainer(PersistenceController.preview.container)
}
