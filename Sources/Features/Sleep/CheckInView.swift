import SwiftData
import SwiftUI

struct CheckInView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \DailyCheckIn.date, order: .reverse) private var checkIns: [DailyCheckIn]
    @State private var draft = NellCheckInDraft()
    @State private var submission = NellManualSave()

    var body: some View {
        Form {
            if submission.saved {
                Section {
                    Label("Check-in saved", systemImage: "checkmark.circle")
                    Button("Add another check-in") {
                        draft = NellCheckInDraft()
                        submission = NellManualSave()
                    }
                }
            } else {
                Section("How do you feel today?") {
                    NellRatingPicker(title: "Energy", value: $draft.energy)
                    NellRatingPicker(title: "Mood", value: $draft.mood)
                    NellRatingPicker(title: "Soreness", value: $draft.soreness)
                    NellRatingPicker(title: "Focus", value: $draft.focus)
                    NellRatingPicker(title: "Stress", value: $draft.stress)
                }
                Section("Note") {
                    TextField("Anything worth remembering", text: $draft.note, axis: .vertical)
                }
                Section {
                    Button("Save check-in") {
                        _ = submission.submit {
                            try HealthDataRepository(context: modelContext).addCheckInChecked(draft.record())
                        }
                    }
                    .disabled(submission.blocked || draft.isEmpty)
                } footer: {
                    Text("Choose at least one rating or add a note. You can check in again later today.")
                }
            }

            Section("History") {
                if checkIns.isEmpty {
                    Text("No check-ins yet.").foregroundStyle(.secondary)
                }
                ForEach(checkIns) { checkIn in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(checkIn.date, format: .dateTime.month().day().year().hour().minute())
                        let ratings = detail(checkIn)
                        if !ratings.isEmpty {
                            Text(ratings).font(.caption).foregroundStyle(.secondary)
                        }
                        if let note = checkIn.note, !note.isEmpty {
                            Text(note).font(.caption).italic()
                        }
                    }
                }
            }
        }
        .navigationTitle("Check-in")
        .onChange(of: draft) { submission.clearMessage() }
        .protectDraft(!submission.saved && draft != NellCheckInDraft(), message: submission.message)
    }

    private func detail(_ checkIn: DailyCheckIn) -> String {
        var parts = [String]()
        if let energy = checkIn.energy { parts.append("energy \(energy)/5") }
        if let mood = checkIn.mood { parts.append("mood \(mood)/5") }
        if let soreness = checkIn.soreness { parts.append("soreness \(soreness)/5") }
        if let focus = checkIn.focus { parts.append("focus \(focus)/5") }
        if let stress = checkIn.stress { parts.append("stress \(stress)/5") }
        return parts.joined(separator: " · ")
    }
}

#Preview {
    NavigationStack { CheckInView() }
        .modelContainer(PersistenceController.preview.container)
}
