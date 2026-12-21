import Foundation
import SwiftData
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellOutboundDisclosureTests {
    @Test func eachGroupGrantsOnlyItsOwnTools() throws {
        let cases: [(Set<NellAIContextGroup>, Set<String>)] = [
            ([], []),
            ([.profile], ["get_health_profile"]),
            ([.summaries], ["get_recent_summaries"]),
            ([.environments], ["get_workout_locations"]),
            ([.programmes], ["get_workout_plans"]),
            ([.profile, .environments], ["get_health_profile", "get_workout_locations",
                                         "get_exercise_candidates", "propose_workout_plan"])
        ]
        for (groups, reads) in cases {
            let grant = NellAIConsent(provider: .openAI, revision: UUID(), savedContext: !groups.isEmpty,
                                      version: 2, contextGroups: groups)
            let request = try NellChatRequest(grant: grant, turns: ChatExchange(userText: "Test").turns,
                                              tools: ChatEngine.tools, system: "Test")
            let names = Set(request.tools.map(\.name))
            #expect(names == reads.union(["propose_meal", "propose_workout"]))
            let status = NellChatAvailability.connected(grant).message
            #expect(status.contains(grant.provider.name))
            #expect(status.contains("Saved data is off") == groups.isEmpty)
            for group in NellAIContextGroup.allCases {
                #expect(status.localizedCaseInsensitiveContains(group.title) == groups.contains(group))
            }
        }
    }

    @Test func legacyGrantsStayScopedAndMalformedGranularGrantsFailClosed() throws {
        let suite = "nell.test.disclosure." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for enabled in [false, true] {
            let legacy = NellAIConsent(provider: .anthropic, revision: UUID(), savedContext: enabled, version: 1)
            defaults.set(try JSONEncoder().encode(legacy), forKey: NellAIConnection.consentKey)
            let saved = try #require(NellAIConnection.consent(defaults: defaults))
            #expect(saved.groups == (enabled ? NellAIConsent.legacyGroups : []))
        }
        let missing = NellAIConsent(provider: .openAI, revision: UUID(), savedContext: true, version: 2)
        defaults.set(try JSONEncoder().encode(missing), forKey: NellAIConnection.consentKey)
        #expect(NellAIConnection.consent(defaults: defaults) == nil)
        #if DEBUG
        try NellAIConnection.authorize(.openAI, groups: [.programmes], defaults: defaults)
        let scoped = try #require(NellAIConnection.consent(defaults: defaults))
        #expect(scoped.groups == [.programmes])
        try NellAIConnection.authorize(.openAI, groups: [], defaults: defaults)
        let reduced = try #require(NellAIConnection.consent(defaults: defaults))
        #expect(reduced.groups.isEmpty && !reduced.savedContext)
        #expect(reduced.revision != scoped.revision)
        #else
        #expect(throws: AIClientError.self) {
            try NellAIConnection.authorize(.openAI, groups: [.summaries], defaults: defaults)
        }
        #expect(NellAIConnection.consent(defaults: defaults) == nil)
        #endif
    }

    #if DEBUG
    private var profileRead: ChatReply {
        ChatReply(text: "", toolCalls: [.init(id: "profile", name: "get_health_profile", inputJSON: "{}")])
    }

    @Test func providerSwitchAndSameProviderReductionStartFreshWithoutClearingUI() async throws {
        let session = SyntheticChatSession(provider: .anthropic, groups: [.profile])
        let engine = session.makeEngine()
        let old = try #require(session.grant)
        try await session.run(engine, "FirstProvider")
        let visible = engine.items.map(\.id)
        session.grant = .init(provider: .openAI, revision: UUID(), savedContext: true,
                              version: 2, contextGroups: [.summaries])
        engine.refreshAvailability()
        engine.draft = "Local"
        engine.sendDraft(to: old)
        #expect(engine.items.map(\.id) == visible && engine.contextBreaks.count == 1)
        #expect(session.requests.count == 1 && engine.draft.count == 5)
        try await session.run(engine, "SecondProvider")
        session.grant = .init(provider: .openAI, revision: UUID(), savedContext: false,
                              version: 2, contextGroups: [])
        engine.refreshAvailability()
        try await session.run(engine, "Reduced")
        let counts = session.requests.map { $0.turns.count }
        let providers = session.requests.map { $0.grant.provider }
        #expect(counts == [1, 1, 1])
        #expect(providers == [.anthropic, .openAI, .openAI])
        #expect(engine.items.count == 6 && engine.contextBreaks.count == 2)
        engine.clearConversation()
        #expect(engine.contextBreaks.isEmpty)
    }

    @Test func revocationDuringResponseSettlesButCannotReadToolsOrRestoreHistory() async throws {
        let session = SyntheticChatSession(groups: [.profile])
        let engine = session.makeEngine()
        try await session.run(engine)
        session.replies = [profileRead]
        session.duringExchange = { [weak session] in session?.grant = nil }
        try await session.run(engine)
        #expect(session.ledger.entries.count == 2 && session.ledger.entries.last?.status == .reported)
        #expect(session.requests.count == 2 && engine.items.count == 3)
        #expect(engine.availability == .disconnected && engine.errorMessage != nil)
        session.duringExchange = nil
        session.grant = .init(provider: .openAI, revision: UUID(), savedContext: false, version: 1)
        engine.refreshAvailability()
        try await session.run(engine)
        let count = session.requests.last?.turns.count
        #expect(count == 1)
    }

    @Test func demographicRevocationDropsPriorToolResultsAndExcludesPrivateRecords() async throws {
        let session = SyntheticChatSession(groups: [.profile])
        let repo = HealthDataRepository(context: session.context)
        let profile = try repo.currentProfile()
        profile.sharePersonalHealthContext = true
        profile.birthYear = 1996
        profile.birthDateKey = "1996-02-29"
        profile.sexForHealthRaw = NellSexForHealth.female.rawValue
        profile.cycleTrackingEnabled = true
        try session.context.save()
        try repo.saveCycleDay(dayKey: NellCycleDate.key(for: .now), flow: .light,
                              symptoms: [.cramps], note: "CycleMarker")
        let engine = session.makeEngine()
        session.replies = [profileRead]
        try await session.run(engine, "BeforeRevocation")
        let authorized = session.lastBodyContains("sexForHealthContext") && session.lastBodyContains("approximateAge")
            && !session.lastBodyContains("1996-02-29") && !session.lastBodyContains("CycleMarker")
        #expect(authorized)

        // Exercise the independent profile check even without a grant revision.
        session.duringExchange = {
            profile.sharePersonalHealthContext = false
            try profile.modelContext?.save()
        }
        session.replies = [profileRead]
        try await session.run(engine, "Interrupted")
        #expect(engine.errorMessage != nil && session.requests.count == 3)
        session.duringExchange = nil
        session.replies = [profileRead]
        try await session.run(engine, "AfterRevocation")
        let privateAgain = session.lastBodyContains("considerations")
            && !session.lastBodyContains("BeforeRevocation") && !session.lastBodyContains("sexForHealthContext")
            && !session.lastBodyContains("approximateAge") && !session.lastBodyContains("CycleMarker")
            && !session.lastBodyContains("1996-02-29")
        #expect(privateAgain)
        #expect(session.requests.count == 5 && engine.contextBreaks.count == 1)
    }

    @Test func deniedProfileReadAndPlanEnvironmentFieldsNeverLeaveDevice() async throws {
        let session = SyntheticChatSession(groups: [.programmes])
        let profile = HealthProfile()
        profile.generalPreferences = "ProfileMarker"
        profile.sharePersonalHealthContext = true
        session.context.insert(profile)
        let plan = WorkoutPlan(title: "PlanMarker", locationNameSnapshot: "LocationMarker",
                               equipmentSummarySnapshot: "InventoryMarker")
        plan.steps = [WorkoutStep(order: 0, type: .freeform, title: "Step", equipmentNameSnapshot: "GearMarker")]
        session.context.insert(plan)
        try session.context.save()
        let engine = session.makeEngine()
        let plans = ChatToolCall(id: "plans", name: "get_workout_plans", inputJSON: "{}")
        session.replies = [.init(text: "", toolCalls: profileRead.toolCalls + [plans])]
        try await session.run(engine)
        let scoped = session.lastBodyContains("PlanMarker") && !session.lastBodyContains("ProfileMarker")
            && !session.lastBodyContains("LocationMarker") && !session.lastBodyContains("InventoryMarker")
            && !session.lastBodyContains("GearMarker")
        #expect(scoped)
        #expect(session.requests.count == 2)
    }

    @Test func pastedOrSavedCredentialsStopBeforeNextReservation() async throws {
        let session = SyntheticChatSession(groups: [.profile])
        let engine = session.makeEngine()
        let marker = "github_" + "pat_" + String(repeating: "A", count: 40)
        let blocked = engine.send(marker) == nil
        #expect(blocked)
        #expect(session.requests.count == 0 && session.ledger.entries.isEmpty)
        let profile = HealthProfile()
        profile.generalPreferences = marker
        session.context.insert(profile)
        try session.context.save()
        session.replies = [profileRead]
        try await session.run(engine)
        #expect(engine.errorMessage != nil)
        #expect(session.requests.count == 1 && session.ledger.entries.count == 1)
        #expect(session.ledger.entries.first?.status == .reported)
    }
    #endif
}
