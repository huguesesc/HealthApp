import PDFKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct NellPDFReportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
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

struct NellPDFReportView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WorkoutPlan.updatedAt, order: .reverse) private var plans: [WorkoutPlan]
    @State private var kind: NellPDFReportKind
    @State private var selectedPlanID: UUID?
    @State private var period: NellPDFReportPeriod = .week
    @State private var end = Date.now
    @State private var descriptions = false
    @State private var preview: NellPDFReportDocument?
    @State private var showingPreview = false
    @State private var error: String?

    init(kind: NellPDFReportKind = .nutrition, planID: UUID? = nil) {
        _kind = State(initialValue: kind)
        _selectedPlanID = State(initialValue: planID)
    }

    private var selectedPlan: WorkoutPlan? { plans.first { $0.id == selectedPlanID } }

    var body: some View {
        NellScreen {
            NellSectionHeader(title: "Your reports", subtitle: "Create a printable record without sending anything to AI.")
            NellCard {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    Picker("Report", selection: $kind) {
                        ForEach(NellPDFReportKind.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("report.kind")
                    Text(kind.description)
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                    if kind == .programme {
                        Picker("Saved plan", selection: $selectedPlanID) {
                            Text("Choose a plan").tag(Optional<UUID>.none)
                            ForEach(plans) { plan in
                                Text(plan.title + (plan.isArchived ? " (archived)" : "")).tag(Optional(plan.id))
                            }
                        }
                        .accessibilityIdentifier("report.plan")
                        if let plan = selectedPlan {
                            Text("\(plan.orderedSteps.count) movements")
                                .font(Theme.FontToken.caption)
                                .foregroundStyle(NellPalette.textSecondary)
                        } else {
                            Text("Select a saved workout plan to preview it.")
                                .font(Theme.FontToken.caption)
                                .foregroundStyle(NellPalette.textSecondary)
                        }
                    } else {
                        Picker("Period", selection: $period) {
                            ForEach(NellPDFReportPeriod.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        DatePicker("Ending on", selection: $end, in: ...Date.now, displayedComponents: .date)
                    }
                    Toggle(kind == .programme ? "Include goals, location and notes" :
                           (kind == .nutrition ? "Include meal descriptions" : "Include workout and exercise names"),
                           isOn: $descriptions)
                        .accessibilityIdentifier("report.descriptions")
                    Text(kind == .programme
                         ? "The selected plan's title, movement names and targets are always included. Goals, locations, equipment labels and instructions are optional."
                         : "Off by default. Names and free text can reveal private information. Only the selected report's saved records are included.")
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                }
            }
            NellFeaturedCard(tint: NellPalette.primary) {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Label("Private, printable PDF", systemImage: "doc.richtext")
                        .font(Theme.FontToken.cardTitle)
                    Text("Nell builds a report locally from saved values. Missing data remains missing. No AI, credits, or external service is involved. Review the report before saving; the exported PDF is not encrypted.")
                        .font(Theme.FontToken.secondaryBody)
                        .foregroundStyle(NellPalette.textSecondary)
                    Button("Preview report", action: prepare)
                        .buttonStyle(.nellPrimary)
                        .accessibilityIdentifier("report.prepare")
                        .disabled(kind == .programme && selectedPlan == nil)
                    if let error {
                        Text(error).font(Theme.FontToken.secondaryBody)
                            .foregroundStyle(NellPalette.destructive)
                    }
                }
            }
        }
        .navigationTitle("PDF reports")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showingPreview) {
            if let preview { NellPDFReportPreview(document: preview, kind: kind) }
        }
        .onChange(of: showingPreview) { _, visible in
            if !visible { preview = nil }
        }
        .onChange(of: kind) { _, _ in
            // Explicit optional text sharing must not carry over to another report.
            descriptions = false
            error = nil
        }
        .onChange(of: selectedPlanID) { _, _ in
            descriptions = false
            error = nil
        }
    }

    private func prepare() {
        error = nil
        preview = nil
        do {
            let report: NellPDFReportSnapshot
            if kind == .programme {
                guard let plan = selectedPlan else { throw NellPDFReportError.missingPlan }
                report = try NellPDFReports.programme(plan: plan, includeNotes: descriptions)
            } else {
                report = try NellPDFReports.snapshot(kind: kind, period: period,
                    endingOn: end, includeDescriptions: descriptions, context: context)
            }
            preview = NellPDFReportDocument(data: try NellPDFReports.render(report))
            showingPreview = true
        } catch NellPDFReportError.tooManyRecords, NellPDFReportError.tooManyPages, NellPDFReportError.fileTooLarge {
            error = "This report is too large. Choose a shorter period or omit descriptions and notes."
        } catch {
            self.error = "The report could not be prepared. No file was saved."
        }
    }
}

private struct NellPDFReportPreview: View {
    let document: NellPDFReportDocument
    let kind: NellPDFReportKind
    @State private var exporting = false
    @State private var confirming = false
    @State private var message: String?

    var body: some View {
        VStack(spacing: Theme.Spacing.sm) {
            NellPDFReader(data: document.data)
                .accessibilityIdentifier("report.pdf.preview")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text("Review before sharing. The PDF contains personal records and is not password-protected.")
                .font(Theme.FontToken.caption)
                .foregroundStyle(NellPalette.textSecondary)
            Button("Save PDF") { confirming = true }
                .buttonStyle(.nellPrimary)
                .accessibilityIdentifier("report.save")
            if let message {
                Text(message).font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textSecondary)
            }
        }
        .padding(.horizontal, NellLayout.screenPadding)
        .padding(.bottom, Theme.Size.tabBarHeight + Theme.Spacing.md)
        .background(Theme.GradientToken.screen)
        .navigationTitle("Report preview")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Save this private report?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Choose file location") { exporting = true }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your selected destination may store a copy outside this device.")
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .pdf,
                      defaultFilename: "Nell-\(kind.rawValue)-report") { result in
            switch result {
            case .success: message = "PDF saved. Keep the file private."
            case .failure: message = "The PDF could not be saved."
            }
        }
    }
}

private struct NellPDFReader: UIViewRepresentable {
    let data: Data
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = .secondarySystemBackground
        view.document = PDFDocument(data: data)
        return view
    }
    func updateUIView(_ uiView: PDFView, context: Context) {}
}
