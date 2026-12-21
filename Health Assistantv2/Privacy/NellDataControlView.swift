import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The only copy held by Nell for export is an in-memory FileDocument. The
/// user explicitly chooses the destination through the system file exporter.
struct NellExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        data = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct NellDataControlView: View {
    @Environment(\.modelContext) private var context
    @State private var counts: [NellExportGroup: Int] = [:]
    @State private var selected: Set<NellExportGroup> = []
    @State private var loadFailed = false
    @State private var confirming = false
    @State private var exporting = false
    @State private var document: NellExportDocument?
    @State private var message: String?
    @State private var failed = false

    private var selectedCount: Int {
        selected.reduce(0) { $0 + (counts[$1] ?? 0) }
    }

    var body: some View {
        NellScreen {
            NellCompanionStage(pose: .guardian, size: 96) {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Label("Local health records", systemImage: "lock.shield")
                        .labelStyle(NellSettingsLabelStyle())
                        .font(Theme.FontToken.eyebrow)
                    if loadFailed {
                        Text("Record inventory unavailable. Refresh before exporting.")
                            .font(Theme.FontToken.secondaryBody)
                            .foregroundStyle(NellPalette.textSecondary)
                    } else {
                        Text("\(counts.values.reduce(0, +)) saved records")
                            .font(Theme.FontToken.tileValue)
                            .foregroundStyle(NellPalette.textPrimary)
                            .accessibilityIdentifier("privacy.data.total")
                        Text("Exporting does not use AI, credits or a Nell server.")
                            .font(Theme.FontToken.secondaryBody)
                            .foregroundStyle(NellPalette.textSecondary)
                    }
                }
            }

            NellCard {
                NavigationLink {
                    NellPDFReportView()
                } label: {
                    Label("Create a PDF report", systemImage: "doc.richtext")
                        .labelStyle(NellSettingsLabelStyle(tint: NellPalette.sleep))
                        .frame(maxWidth: .infinity, minHeight: NellLayout.minimumTouchTarget, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("privacy.pdf.report")
            }

            NellSectionHeader(title: "Choose records", subtitle: "Nothing is selected automatically.")
            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    ForEach(NellExportGroup.allCases) { group in
                        Toggle(isOn: Binding(
                            get: { selected.contains(group) },
                            set: { value in
                                if value { selected.insert(group) }
                                else { selected.remove(group) }
                                message = nil
                            }
                        )) {
                            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                                Text(group.title).font(Theme.FontToken.secondaryBody.weight(.semibold))
                                Text(group.description)
                                    .font(Theme.FontToken.caption)
                                    .foregroundStyle(NellPalette.textSecondary)
                                if let count = counts[group] {
                                    Text("\(count) records")
                                        .font(Theme.FontToken.eyebrow.monospacedDigit())
                                        .foregroundStyle(NellPalette.primary)
                                }
                            }
                        }
                        .disabled(loadFailed || counts[group] == nil)
                        .accessibilityIdentifier("privacy.export.\(group.rawValue)")
                        if group != NellExportGroup.allCases.last { Divider() }
                    }
                }
            }

            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Label("Export as JSON", systemImage: "doc.text")
                        .font(Theme.FontToken.sectionTitle)
                    Text("The file is readable data, not an encrypted backup. Keep it private. Choosing iCloud Drive or another destination may copy it outside this device. Selected notes may mention other sensitive topics.")
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                    Text("Does not include API credentials, AI usage, conversation memory, app preferences or raw Apple Health samples. Nell cannot restore from this file yet.")
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                    Button("Export \(selectedCount) records") { confirming = true }
                        .buttonStyle(.nellPrimary)
                        .disabled(selected.isEmpty || loadFailed || selectedCount == 0 || exporting)
                        .accessibilityIdentifier("privacy.export.prepare")
                    if let message {
                        Text(message)
                            .font(Theme.FontToken.caption)
                            .foregroundStyle(failed ? NellPalette.destructive : NellPalette.textSecondary)
                            .accessibilityIdentifier("privacy.export.status")
                    }
                }
            }

            NellSectionHeader(title: "Erase local records", subtitle: "Start over only if you no longer want your saved health history.")
            NellCard {
                NavigationLink {
                    NellDataResetView()
                } label: {
                    Label("Review local reset", systemImage: "trash")
                        .foregroundStyle(NellPalette.destructive)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("privacy.data.reset")
            }
        }
        .navigationTitle("Your data")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: reload) { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Refresh record inventory")
            }
        }
        .onAppear(perform: reload)
        .confirmationDialog("Export sensitive records?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Choose export location") { prepare() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Export \(selectedCount) records from \(selected.count) selected groups. The resulting file is not password-protected.")
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .json,
            defaultFilename: "Nell-personal-data-\(Date.now.formatted(.iso8601.year().month().day().dateSeparator(.dash)))") { result in
            document = nil
            switch result {
            case .success:
                failed = false
                message = "Export saved. Protect the file wherever you keep it."
            case .failure:
                failed = true
                message = "The file could not be saved."
            }
        }
    }

    private func reload() {
        do {
            var updated: [NellExportGroup: Int] = [:]
            for group in NellExportGroup.allCases {
                updated[group] = try NellDataExport.count(group, context: context)
            }
            counts = updated
            loadFailed = false
        } catch {
            counts = [:]
            selected = []
            loadFailed = true
        }
    }

    private func prepare() {
        failed = false
        message = nil
        document = nil
        do {
            let bytes = try NellDataExport.make(groups: selected, context: context)
            document = NellExportDocument(data: bytes)
            exporting = true
        } catch NellDataExportError.tooManyRecords, NellDataExportError.fileTooLarge {
            failed = true
            message = "This selection is too large for a single export. Select fewer record groups."
        } catch {
            failed = true
            message = "The records could not be exported. Refresh and try again."
        }
    }
}
