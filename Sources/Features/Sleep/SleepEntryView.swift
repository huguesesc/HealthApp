import SwiftData
import SwiftUI

struct SleepEntryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SleepEntry.date, order: .reverse) private var entries: [SleepEntry]
    @State private var draft = NellSleepDraft()
    @State private var submission = NellManualSave()

    var body: some View {
        Form {
            NellCompanionStage(pose: .resting, size: 88, tint: NellPalette.sleep) {
                NellSectionHeader(title: "Rest and recovery", subtitle: "Log your sleep, a nap or how you felt on waking.")
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if submission.saved {
                Section {
                    Label("Sleep saved", systemImage: "checkmark.circle")
                    Button("Log another sleep entry") {
                        draft = NellSleepDraft()
                        submission = NellManualSave()
                    }
                }
            } else {
                Section {
                    if draft.wakeTime == nil {
                        DatePicker("Sleep date", selection: Binding(
                            get: { draft.ratingDate ?? .now },
                            set: { draft.ratingDate = min($0, .now) }
                        ), in: ...Date.now, displayedComponents: .date)
                    }
                    timeField("Bedtime", date: $draft.bedtime)
                    timeField("Wake time", date: $draft.wakeTime)
                } header: {
                    Text("Sleep times (optional)")
                } footer: {
                    Text("Sleep counts on the date you wake up. Adjust the wake date and time above, or choose a sleep date for ratings and naps alone.")
                }
                Section {
                    NellRatingPicker(title: "Quality", value: $draft.quality)
                    TextField("Nap minutes (optional)", text: $draft.naps)
                        .keyboardType(.numberPad)
                    NellRatingPicker(title: "Tiredness on waking", value: $draft.tiredness)
                    Button("Save sleep") {
                        _ = submission.submit {
                            try HealthDataRepository(context: modelContext).addSleepChecked(draft.record())
                        }
                    }
                    .disabled(submission.blocked || draft == NellSleepDraft())
                }
            }

            Section("History") {
                if entries.isEmpty {
                    Text("No sleep logged yet.").foregroundStyle(.secondary)
                }
                ForEach(entries.sorted { $0.reportingDate > $1.reportingDate }) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.reportingDate, style: .date)
                        Text(detail(entry))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(NellAtmosphere())
        .navigationTitle("Sleep")
        .onChange(of: draft) { submission.clearMessage() }
        .protectDraft(!submission.saved && draft != NellSleepDraft(), message: submission.message)
    }

    @ViewBuilder
    private func timeField(_ title: String, date: Binding<Date?>) -> some View {
        if let current = date.wrappedValue {
            DatePicker(title, selection: Binding(
                get: { date.wrappedValue ?? current },
                set: { date.wrappedValue = $0 }
            ), in: ...Date.now)
            Button("Clear \(title.lowercased())") { date.wrappedValue = nil }
        } else {
            Button("Add \(title.lowercased())") {
                date.wrappedValue = Calendar.current.dateInterval(of: .minute, for: draft.ratingDate ?? .now)?.start
            }
            .accessibilityHint("Adds a date and time you can adjust before saving.")
        }
    }

    private func detail(_ entry: SleepEntry) -> String {
        var parts = [String]()
        if let quality = entry.perceivedQuality { parts.append("quality \(quality)/5") }
        if let hours = entry.recordedHours { parts.append(String(format: "%.1f h", hours)) }
        if let naps = entry.napMinutes { parts.append("naps \(naps) min") }
        if let tiredness = entry.tiredness { parts.append("tiredness \(tiredness)/5") }
        return parts.isEmpty ? "No details recorded" : parts.joined(separator: " · ")
    }
}

#Preview {
    NavigationStack { SleepEntryView() }
        .modelContainer(PersistenceController.preview.container)
}
