import Foundation
import CoreFoundation

enum NellAIOperation: String, Codable, CaseIterable {
    case meal, workout, summary, coach, connectionTest
    var title: String {
        switch self {
        case .meal: return "Meal estimates"
        case .workout: return "Workout extraction"
        case .summary: return "Daily summaries"
        case .coach: return "Coach conversations"
        case .connectionTest: return "Connection tests"
        }
    }
}

/// Dollar rates per million tokens, numerically also micro-USD per token.
/// Dated illustrative standard rates, not a provider invoice. Cached reads
/// conservatively use the full input rate; Claude cache writes use the high
/// 2x input rate. No provider-side tools, media, priority or flex tier enabled.
struct NellAIPrice: Codable, Equatable {
    let input: Double
    let output: Double

    static let reviewed = "2026-12-05"

    var isValid: Bool {
        input.isFinite && output.isFinite && (0...100).contains(input) && (0...100).contains(output)
    }

    static func rate(provider: NellAIProvider, model: String) -> Self? {
        switch (provider, model) {
        case (.anthropic, "claude-haiku-4-5"): return .init(input: 1, output: 5)
        case (.anthropic, "claude-sonnet-4-6"): return .init(input: 3, output: 15)
        case (.openAI, "gpt-5.4-mini"): return .init(input: 1.5, output: 9)
        case (.gemini, "gemini-3.1-flash-lite"): return .init(input: 0.25, output: 1.5)
        default: return nil
        }
    }

    func microUSD(inputTokens: Int, outputTokens: Int, cacheWrites: Int = 0) -> Int64? {
        guard isValid, (0...10_000_000).contains(inputTokens), (0...10_000_000).contains(outputTokens),
              (0...10_000_000).contains(cacheWrites) else { return nil }
        let value = Double(inputTokens) * input + Double(outputTokens) * output + Double(cacheWrites) * input * 2
        guard value.isFinite, value >= 0, value < Double(Int64.max) else { return nil }
        return Int64(ceil(value))
    }
}

struct NellAITokens: Equatable {
    let input: Int
    let output: Int
    let cacheWrites: Int

    static func parse(_ root: [String: Any], provider: NellAIProvider) -> Self? {
        guard let usage = root["usage"] as? [String: Any] else { return nil }
        func count(_ field: String) -> Int? {
            guard let number = usage[field] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  let n = number as? Int, (0...10_000_000).contains(n) else { return nil }
            return n
        }
        if provider == .anthropic {
            guard let base = count("input_tokens"), let out = count("output_tokens") else { return nil }
            let reads = usage["cache_read_input_tokens"] == nil ? 0 : count("cache_read_input_tokens")
            let writes = usage["cache_creation_input_tokens"] == nil ? 0 : count("cache_creation_input_tokens")
            guard let reads, let writes, base + reads <= 10_000_000 else { return nil }
            return .init(input: base + reads, output: out, cacheWrites: writes)
        }
        guard let input = count("prompt_tokens"), let output = count("completion_tokens") else { return nil }
        return .init(input: input, output: output, cacheWrites: 0)
    }
}

enum NellAIUsageStatus: String, Codable {
    case reserved, reported, unconfirmed
}

/// Contains no prompts, health records, API keys, response text or provider IDs.
struct NellAIUsageEntry: Codable, Identifiable {
    let id: UUID
    let date: Date
    let provider: NellAIProvider
    let model: String
    let operation: NellAIOperation
    var microUSD: Int64
    var inputTokens: Int?
    var outputTokens: Int?
    var status: NellAIUsageStatus
    // Optional additive fields keep existing ledgers readable. Freeze pricing
    // at dispatch so future model/price changes do not rewrite usage history.
    var reservedMicroUSD: Int64? = nil
    var rateSnapshot: NellAIPrice? = nil
}

struct NellAIUsageLedger: Codable {
    var entries: [NellAIUsageEntry] = []

    var isValid: Bool {
        entries.count <= 50_000 &&
        Set(entries.map(\.id)).count == entries.count &&
        entries.allSatisfy { entry in
            (0...1_000_000_000).contains(entry.microUSD) &&
                !entry.model.isEmpty && entry.model.utf8.count <= 160 &&
                (entry.rateSnapshot?.isValid ?? true) &&
                (entry.reservedMicroUSD.map { (1...1_000_000_000).contains($0) } ?? true) &&
                entry.date.timeIntervalSince1970.isFinite &&
                (entry.inputTokens.map { (0...20_000_000).contains($0) } ?? true) &&
                (entry.outputTokens.map { (0...10_000_000).contains($0) } ?? true) &&
                (entry.status == .reported
                    ? entry.inputTokens != nil && entry.outputTokens != nil
                    : entry.inputTokens == nil && entry.outputTokens == nil)
        }
    }

    static func month(_ date: Date) -> DateInterval? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.dateInterval(of: .month, for: date)
    }

    func entriesThisMonth(now: Date = .now) -> [NellAIUsageEntry] {
        guard let month = Self.month(now) else { return [] }
        return entries.filter { $0.date >= month.start && $0.date < month.end }
    }

    func used(now: Date = .now) -> Int64 {
        entriesThisMonth(now: now).reduce(0) { total, entry in
            let (next, overflow) = total.addingReportingOverflow(max(entry.microUSD, 0))
            return overflow ? Int64.max : next
        }
    }

    mutating func reserve(provider: NellAIProvider, model: String, operation: NellAIOperation,
                          estimatedMicroUSD: Int64, budgetCents: Int, now: Date = .now) throws -> UUID {
        let budget = Int64(min(max(budgetCents, 0), 10_000)) * 10_000
        let consumed = used(now: now)
        guard estimatedMicroUSD > 0, budget > consumed,
              estimatedMicroUSD <= budget - consumed else { throw AIClientError.budgetExceeded }
        guard entries.count < 50_000, isValid,
              let rate = NellAIPrice.rate(provider: provider, model: model) else { throw AIClientError.storageFailure }
        let id = UUID()
        entries.append(.init(id: id, date: now, provider: provider, model: model,
            operation: operation, microUSD: estimatedMicroUSD, status: .reserved,
            reservedMicroUSD: estimatedMicroUSD, rateSnapshot: rate))
        return id
    }

    mutating func settle(_ id: UUID, tokens: NellAITokens?) {
        guard let index = entries.firstIndex(where: { $0.id == id && $0.status == .reserved }) else { return }
        let entry = entries[index]
        guard let tokens, let price = entry.rateSnapshot ?? NellAIPrice.rate(provider: entry.provider, model: entry.model),
              let amount = price.microUSD(inputTokens: tokens.input, outputTokens: tokens.output,
                                          cacheWrites: tokens.cacheWrites),
              amount <= 1_000_000_000 else {
            entries[index].status = .unconfirmed
            return
        }
        entries[index].inputTokens = tokens.input + tokens.cacheWrites
        entries[index].outputTokens = tokens.output
        entries[index].microUSD = amount
        entries[index].status = .reported
    }
}

/// Serialized read/modify/write with atomic file replacement before network I/O.
/// Ambiguous timeouts/crashes remain reserved, never interpreted as free calls.
/// A malformed or unavailable ledger blocks requests rather than resetting it.
@MainActor
final class NellAIUsageStore {
    static let shared = NellAIUsageStore()
    private let overrideURL: URL?
    init(fileURL: URL? = nil) { overrideURL = fileURL }

    private func url() throws -> URL {
        if let overrideURL { return overrideURL }
        let directory = try FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("NellAIUsage", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        return directory.appendingPathComponent("ledger-v1.json")
    }

    func snapshot() throws -> NellAIUsageLedger {
        let file = try url()
        do {
            let data = try Data(contentsOf: file)
            guard data.count <= 25_000_000 else { throw AIClientError.storageFailure }
            let ledger = try JSONDecoder().decode(NellAIUsageLedger.self, from: data)
            guard ledger.isValid else { throw AIClientError.storageFailure }
            return ledger
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return NellAIUsageLedger()
        }
    }

    private func persist(_ ledger: NellAIUsageLedger) throws {
        do {
            try JSONEncoder().encode(ledger).write(to: url(), options: [.atomic, .completeFileProtection])
        } catch { throw AIClientError.storageFailure }
    }

    func reserve(provider: NellAIProvider, model: String, operation: NellAIOperation,
                 estimatedMicroUSD: Int64) throws -> UUID {
        var ledger = try snapshot()
        let id = try ledger.reserve(provider: provider, model: model, operation: operation,
            estimatedMicroUSD: estimatedMicroUSD, budgetCents: NellAIConnection.budgetCents())
        try persist(ledger)
        return id
    }

    func settle(_ id: UUID, tokens: NellAITokens?) throws {
        var ledger = try snapshot()
        ledger.settle(id, tokens: tokens)
        try persist(ledger)
    }
}
