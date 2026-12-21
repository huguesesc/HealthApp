import Foundation

/// Fixed provider identities: no arbitrary endpoints or custom headers.
enum NellAIProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case anthropic, openAI, gemini
    var id: String { rawValue }
    var name: String {
        switch self {
        case .anthropic: return "Anthropic · Claude"
        case .openAI: return "OpenAI · GPT"
        case .gemini: return "Google · Gemini"
        }
    }
    var endpoint: URL {
        switch self {
        case .anthropic: return URL(string: "https://api.anthropic.com/v1/messages")!
        case .openAI: return URL(string: "https://api.openai.com/v1/chat/completions")!
        case .gemini: return URL(string: "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")!
        }
    }
    var extractionModel: String {
        switch self {
        case .anthropic: return "claude-haiku-4-5"
        case .openAI: return "gpt-5.4-mini"
        case .gemini: return "gemini-3.1-flash-lite"
        }
    }
    var coachModel: String {
        self == .anthropic ? "claude-sonnet-4-6" : extractionModel
    }
    var documentationURL: URL {
        switch self {
        case .anthropic: return URL(string: "https://platform.claude.com/docs/en/")!
        case .openAI: return URL(string: "https://developers.openai.com/api/docs/")!
        case .gemini: return URL(string: "https://ai.google.dev/gemini-api/docs")!
        }
    }
    var pricingURL: URL {
        switch self {
        case .anthropic: return URL(string: "https://platform.claude.com/docs/en/about-claude/pricing")!
        case .openAI: return URL(string: "https://developers.openai.com/api/docs/pricing")!
        case .gemini: return URL(string: "https://ai.google.dev/gemini-api/docs/pricing")!
        }
    }
    var privacyURL: URL {
        switch self {
        case .anthropic: return URL(string: "https://privacy.claude.com/")!
        case .openAI: return URL(string: "https://developers.openai.com/api/docs/guides/your-data")!
        case .gemini: return URL(string: "https://ai.google.dev/gemini-api/terms")!
        }
    }
    /// Research-stage client-key experiments, never an approved distribution
    /// configuration. A release-safe backend/account link needs a separate gate.
    static var directDeveloperAccess: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }
}

enum NellAIContextGroup: String, Codable, CaseIterable, Hashable, Sendable {
    case summaries, profile, environments, programmes

    var title: String {
        switch self {
        case .summaries: return "Health summaries"
        case .profile: return "Profile and health considerations"
        case .environments: return "Training locations and equipment"
        case .programmes: return "Saved workout plans"
        }
    }

    var disclosure: String {
        switch self {
        case .summaries:
            return "Up to 60 days of nutrition, workouts, sleep, check-ins, Apple Health and screen time summaries. Daily summaries can also send meal descriptions, check-in notes and your logging streak."
        case .profile:
            return "Goals, preferences, training experience, availability, body metric trends and reported injuries or other health notes."
        case .environments:
            return "Active location names, space limits, available equipment, weights and notes."
        case .programmes:
            return "Up to 20 active plans with goals, steps, instructions and step notes. Location and equipment fields require training location access."
        }
    }
}

struct NellAIConsent: Codable, Equatable, Sendable {
    let provider: NellAIProvider
    var revision: UUID
    let savedContext: Bool
    let version: Int
    var paidGeminiProject: Bool = false
    var contextGroups: Set<NellAIContextGroup>? = nil

    // Freeze the scope of legacy opt-ins. Future categories must be opt-in too.
    static let legacyGroups: Set<NellAIContextGroup> = [.summaries, .profile, .environments, .programmes]

    var hasValidScope: Bool {
        switch version {
        case 1: return contextGroups == nil
        case 2:
            guard let contextGroups else { return false }
            return savedContext == !contextGroups.isEmpty
        default: return false
        }
    }

    var groups: Set<NellAIContextGroup> {
        guard savedContext else { return [] }
        if version == 1 && contextGroups == nil { return Self.legacyGroups }
        return version == 2 ? contextGroups ?? [] : []
    }

    var sharingSummary: String {
        let titles = NellAIContextGroup.allCases.filter { groups.contains($0) }.map(\.title)
        return titles.isEmpty ? "Messages only. Saved data is off."
            : "Messages plus " + titles.joined(separator: ", ").lowercased() + "."
    }
}

/// Only non-secret consent/preferences are stored here. Existing API keys do
/// not confer permission to transmit any personal data.
enum NellAIConnection {
    static let consentKey = "nell.ai.consent.v1"
    static let monthlyBudgetKey = "nell.ai.monthlyBudgetCents.v1"
    static let defaultBudgetCents = 500

    static func consent(defaults: UserDefaults = .standard) -> NellAIConsent? {
        guard let data = defaults.data(forKey: consentKey),
              let grant = try? JSONDecoder().decode(NellAIConsent.self, from: data),
              grant.hasValidScope,
              grant.provider != .gemini || grant.paidGeminiProject else { return nil }
        return grant
    }

    @MainActor
    static func authorize(_ provider: NellAIProvider, savedContext: Bool, paidGeminiProject: Bool = false,
                          defaults: UserDefaults = .standard) throws {
        try authorize(provider, groups: savedContext ? NellAIConsent.legacyGroups : [],
                      paidGeminiProject: paidGeminiProject, defaults: defaults)
    }

    @MainActor
    static func authorize(_ provider: NellAIProvider, groups: Set<NellAIContextGroup>,
                          paidGeminiProject: Bool = false, defaults: UserDefaults = .standard) throws {
        guard NellAIProvider.directDeveloperAccess else { throw AIClientError.developmentOnly }
        guard provider != .gemini || paidGeminiProject else { throw AIClientError.contextNotAuthorized }
        let grant = NellAIConsent(provider: provider, revision: UUID(), savedContext: !groups.isEmpty, version: 2,
                                  paidGeminiProject: paidGeminiProject, contextGroups: groups)
        defaults.set(try JSONEncoder().encode(grant), forKey: consentKey)
        if defaults === UserDefaults.standard { NellAIRequestCoordinator.shared.cancelOutstanding() }
    }

    @MainActor
    static func disconnect(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: consentKey)
        if defaults === UserDefaults.standard { NellAIRequestCoordinator.shared.cancelOutstanding() }
    }

    /// Keep the user's existing consent choices, but invalidate pending calls
    /// and old outbound context after a sensitive profile permission change.
    @MainActor
    static func invalidateContext() {
        guard var updated = consent() else { return }
        updated.revision = UUID()
        if let data = try? JSONEncoder().encode(updated) {
            UserDefaults.standard.set(data, forKey: consentKey)
            NellAIRequestCoordinator.shared.cancelOutstanding()
        } else {
            disconnect()
        }
    }

    static var active: NellAIConsent? {
        #if DEBUG
        if NellScreenshotDemo.isActive { return nil }
        #endif
        guard NellAIProvider.directDeveloperAccess, let grant = consent(),
              APIKeyStore.read(provider: grant.provider) != nil else { return nil }
        return grant
    }

    static func budgetCents(defaults: UserDefaults = .standard) -> Int {
        guard defaults.object(forKey: monthlyBudgetKey) != nil else { return defaultBudgetCents }
        return min(max(defaults.integer(forKey: monthlyBudgetKey), 0), 10_000)
    }
}
