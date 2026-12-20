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

struct NellAIConsent: Codable, Equatable, Sendable {
    let provider: NellAIProvider
    let revision: UUID
    let savedContext: Bool
    let version: Int
    var paidGeminiProject: Bool = false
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
              grant.version == 1,
              grant.provider != .gemini || grant.paidGeminiProject else { return nil }
        return grant
    }

    @MainActor
    static func authorize(_ provider: NellAIProvider, savedContext: Bool, paidGeminiProject: Bool = false,
                          defaults: UserDefaults = .standard) throws {
        guard NellAIProvider.directDeveloperAccess else { throw AIClientError.developmentOnly }
        guard provider != .gemini || paidGeminiProject else { throw AIClientError.contextNotAuthorized }
        let grant = NellAIConsent(provider: provider, revision: UUID(), savedContext: savedContext, version: 1,
                                  paidGeminiProject: paidGeminiProject)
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
        guard let old = consent() else { return }
        let updated = NellAIConsent(provider: old.provider, revision: UUID(),
            savedContext: old.savedContext, version: old.version,
            paidGeminiProject: old.paidGeminiProject)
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
