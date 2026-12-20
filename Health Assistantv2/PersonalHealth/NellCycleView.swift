import SwiftData
import SwiftUI

/// UI-only value snapshot. Cycle data never enters the Coach's tools or chat.
private struct CycleDayRow: Identifiable {
    let id: UUID
    let dayKey: String
    let flow: NellCycleFlow
    let symptoms: Set<NellCycleSymptom>
    let note: String?

    init(_ entry: NellCycleDay) {
        id = entry.id
        dayKey = entry.dayKey
        flow = entry.flow
        symptoms = entry.symptoms
        note = entry.note
    }

    var dateLabel: String {
        NellCycleDate.date(for: dayKey)?.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year()) ?? dayKey
    }
}

struct NellCycleTodayCard: View {
    var body: some View {
        NavigationLink {
            NellCycleView()
        } label: {
            NellCard {
                HStack(spacing: Theme.Spacing.md) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.title2)
                        .foregroundStyle(NellPalette.training)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                        Text("Cycle tracking")
                            .font(Theme.FontToken.cardTitle)
                            .foregroundStyle(NellPalette.textPrimary)
                        Text("Log or review a private cycle day")
                            .font(Theme.FontToken.secondaryBody)
                            .foregroundStyle(NellPalette.textSecondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .foregroundStyle(NellPalette.textTertiary)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("today.cycle")
    }
}

struct NellCycleView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \HealthProfile.createdAt, order: .forward) private var profiles: [HealthProfile]
    @State private var records: [CycleDayRow] = []
    @State private var selectedDate = Date.now
    @State private var editing = false
    @State private var deleteAll = false
    @State private var pendingDelete: CycleDayRow?
    @State private var error: String?

    private var enabled: Bool { profiles.first?.isCycleTrackingEnabled == true }
    private var repo: HealthDataRepository { HealthDataRepository(context: modelContext) }
    private var selectedKey: String { NellCycleDate.key(for: selectedDate) }
    private var selectedRecord: CycleDayRow? { records.first { $0.dayKey == selectedKey } }

    var body: some View {
        NellScreen {
            header

            if enabled {
                weekStrip
                recordAction
            } else {
                NellEmptyState(
                    title: "Cycle tracking is off",
                    message: "Enable it in your personal health settings if relevant to you. Previously saved records remain available below.",
                    systemImage: "calendar.badge.clock"
                )
                NavigationLink {
                    NellPersonalHealthSettingsView()
                } label: {
                    Label("Personal health settings", systemImage: "gearshape")
                }
                .buttonStyle(.nellSecondary)
            }

            history

            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(Theme.FontToken.secondaryBody)
                    .foregroundStyle(NellPalette.destructive)
            }

            Text("This is a record of what you reported, not a prediction of your next period, ovulation, fertility or a medical assessment.")
                .font(Theme.FontToken.caption)
                .foregroundStyle(NellPalette.textSecondary)
        }
        .navigationTitle("Cycle")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .sheet(isPresented: $editing) {
            NavigationStack {
                NellCycleEditor(dayKey: selectedKey, existing: selectedRecord) {
                    reload()
                }
            }
        }
        .confirmationDialog("Delete all cycle records?", isPresented: $deleteAll, titleVisibility: .visible) {
            Button("Delete all records", role: .destructive) {
                do {
                    try repo.deleteAllCycleDays()
                    reload()
                } catch {
                    self.error = "Could not delete the records. Please try again."
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes your saved cycle history from Nell. It cannot be undone.")
        }
        .confirmationDialog("Delete this cycle day?", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible, presenting: pendingDelete) { entry in
            Button("Delete day", role: .destructive) {
                do {
                    try repo.deleteCycleDay(id: entry.id)
                    reload()
                } catch {
                    self.error = "Could not delete this day. Please try again."
                }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text("Your cycle")
                .font(Theme.FontToken.largeScreenTitle)
                .foregroundStyle(NellPalette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Label("Private, on-device records", systemImage: "lock.shield")
                .font(Theme.FontToken.secondaryBody)
                .foregroundStyle(NellPalette.textSecondary)
            if let last = records.first(where: { $0.flow.isBleeding }) {
                NellFeaturedCard(tint: NellPalette.training) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        Text("Last recorded period bleeding")
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                        Text(last.dateLabel)
                            .font(Theme.FontToken.sectionTitle)
                            .foregroundStyle(NellPalette.textPrimary)
                        Text("Based only on days you recorded.")
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(NellPalette.textSecondary)
                    }
                }
            }
        }
    }

    private var weekStrip: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            NellSectionHeader(title: "Last 7 days", subtitle: "Select a day to log or review.")
            NellCard(padding: Theme.Spacing.sm) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Spacing.xs) {
                        ForEach(recentDates, id: \.self) { date in
                            dayButton(date)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            Text("A dot shows recorded bleeding or spotting; a check marks another recorded day. Blank days are unknown.")
                .font(Theme.FontToken.caption)
                .foregroundStyle(NellPalette.textSecondary)
        }
    }

    private func dayButton(_ date: Date) -> some View {
        let key = NellCycleDate.key(for: date)
        let row = records.first { $0.dayKey == key }
        let selected = key == selectedKey
        return Button {
            selectedDate = date
        } label: {
            VStack(spacing: Theme.Spacing.xs) {
                Text(date, format: .dateTime.weekday(.narrow))
                    .font(Theme.FontToken.caption)
                Text(date, format: .dateTime.day())
                    .font(Theme.FontToken.cardTitle)
                Image(systemName: daySymbol(row))
                    .font(.caption2)
                    .foregroundStyle(row?.flow.isBleeding == true || row?.flow == .spotting
                        ? NellPalette.training : NellPalette.textSecondary)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(NellPalette.textPrimary)
            .frame(minWidth: NellLayout.minimumTouchTarget, minHeight: 78)
            .background(selected ? NellPalette.primary.opacity(0.12) : Color.clear,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.small))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.small)
                    .stroke(selected ? NellPalette.primary : Color.clear)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(date.formatted(.dateTime.weekday(.wide).month().day())), \(row?.flow.title ?? "Not logged")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func daySymbol(_ record: CycleDayRow?) -> String {
        guard let record else { return "circle.dotted" }
        if record.flow.isBleeding || record.flow == .spotting { return "circle.fill" }
        return "checkmark"
    }

    private var recentDates: [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        return (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
    }

    private var recordAction: some View {
        NellCard {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                DatePicker("Record date", selection: $selectedDate, in: ...Date.now, displayedComponents: .date)
                    .accessibilityIdentifier("cycle.date")
                if let row = selectedRecord {
                    Text("Saved: \(row.flow.title)")
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                }
                Button(selectedRecord == nil ? "Log cycle day" : "Edit cycle day") {
                    editing = true
                }
                .buttonStyle(.nellPrimary)
                .accessibilityIdentifier("cycle.record")
            }
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            NellSectionHeader(title: "Recorded days", subtitle: "\(records.count) saved records")
            if records.isEmpty {
                NellEmptyState(
                    title: "No cycle records",
                    message: "Your recorded days will appear here. Unrecorded dates are left unknown.",
                    systemImage: "calendar"
                )
            } else {
                LazyVStack(spacing: Theme.Spacing.sm) {
                    ForEach(records) { row in
                        NellCard {
                            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(row.dateLabel)
                                        .font(Theme.FontToken.cardTitle)
                                        .foregroundStyle(NellPalette.textPrimary)
                                    Spacer()
                                    Text(row.flow.title)
                                        .font(Theme.FontToken.secondaryBody.weight(.semibold))
                                        .foregroundStyle(NellPalette.training)
                                }
                                if !row.symptoms.isEmpty {
                                    Text(NellCycleSymptom.allCases.filter { row.symptoms.contains($0) }.map(\.title).joined(separator: ", "))
                                        .font(Theme.FontToken.secondaryBody)
                                        .foregroundStyle(NellPalette.textSecondary)
                                }
                                if let note = row.note {
                                    Text(note)
                                        .font(Theme.FontToken.secondaryBody)
                                        .foregroundStyle(NellPalette.textSecondary)
                                }
                                HStack {
                                    if enabled, let date = NellCycleDate.date(for: row.dayKey) {
                                        Button("Edit") {
                                            selectedDate = date
                                            editing = true
                                        }
                                        .buttonStyle(.bordered)
                                    }
                                    Spacer()
                                    Button("Delete", role: .destructive) {
                                        pendingDelete = row
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                    }
                }
                Button("Delete all cycle records", role: .destructive) {
                    deleteAll = true
                }
                .font(Theme.FontToken.secondaryBody)
                .frame(minHeight: NellLayout.minimumTouchTarget)
            }
        }
    }

    private func reload() {
        do {
            // Fresh read context after deletion to avoid stale registered models.
            let reader = HealthDataRepository(context: ModelContext(modelContext.container))
            records = try reader.cycleDays().map(CycleDayRow.init)
            error = nil
        } catch {
            self.error = "Could not load your cycle records. Please try again."
        }
    }
}

private struct NellCycleEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    let dayKey: String
    let onSaved: () -> Void
    @State private var flow: NellCycleFlow
    @State private var symptoms: Set<NellCycleSymptom>
    @State private var note: String
    @State private var submission = NellManualSave()
    private let original: CycleDayRow?

    private var edited: Bool {
        flow != (original?.flow ?? .unspecified) || symptoms != (original?.symptoms ?? []) ||
        note != (original?.note ?? "")
    }

    init(dayKey: String, existing: CycleDayRow?, onSaved: @escaping () -> Void) {
        original = existing
        self.dayKey = dayKey
        self.onSaved = onSaved
        _flow = State(initialValue: existing?.flow ?? .unspecified)
        _symptoms = State(initialValue: existing?.symptoms ?? [])
        _note = State(initialValue: existing?.note ?? "")
    }

    var body: some View {
        Form {
            Section("Date") {
                Text(NellCycleDate.date(for: dayKey)?.formatted(.dateTime.weekday(.wide).month(.wide).day().year()) ?? dayKey)
            }
            Section {
                Picker("Bleeding", selection: $flow) {
                    ForEach(NellCycleFlow.allCases) { value in
                        Text(value.title).tag(value)
                    }
                }
                .accessibilityIdentifier("cycle.flow")
            } header: {
                Text("Flow")
            } footer: {
                Text("Choose no bleeding only if you actually observed it. Leave not recorded if unknown.")
            }
            Section("Symptoms (optional)") {
                ForEach(NellCycleSymptom.allCases) { symptom in
                    Toggle(symptom.title, isOn: Binding(
                        get: { symptoms.contains(symptom) },
                        set: { selected in
                            if selected { symptoms.insert(symptom) } else { symptoms.remove(symptom) }
                        }
                    ))
                }
            }
            Section("Notes (optional)") {
                TextField("Anything you want to remember", text: $note, axis: .vertical)
                    .lineLimit(3...6)
            }
            Section {
                Button("Save cycle day", action: save)
                    .disabled(submission.blocked || !edited || (flow == .unspecified && symptoms.isEmpty && note.trimmed.isEmpty))
                    .accessibilityIdentifier("cycle.save")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.GradientToken.grouped)
        .navigationTitle("Cycle day")
        .navigationBarTitleDisplayMode(.inline)
        .protectDraft(edited, closeTitle: "Cancel", message: submission.message)
    }

    private func save() {
        let saved = submission.submit {
            let repo = HealthDataRepository(context: modelContext)
            let current = try repo.cycleDays().first { $0.dayKey == dayKey }
            guard current?.id == original?.id, current?.flow == original?.flow,
                  current?.symptoms == original?.symptoms, current?.note == original?.note else {
                throw NellDraftError("This day changed. Review the saved entry before replacing it.")
            }
            try repo.saveCycleDay(dayKey: dayKey, flow: flow, symptoms: symptoms, note: note)
        }
        if saved {
            onSaved()
            dismiss()
        }
    }
}
