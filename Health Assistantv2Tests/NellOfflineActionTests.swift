import Foundation
import SwiftData
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellOfflineActionTests {
    @Test func manualRoutesStartBlankAndOpenTheWorkoutForm() {
        let actions = NellOfflineAction.allCases
        #expect(actions.map(\.destination) == [.meal(""), .workout(""), .sleep, .checkIn, .progress])
        #expect(Set(actions.map(\.title)).count == 5)
    }

    @Test func clearInvalidatesOutstandingCardsAndKeepsSavedMeals() async throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let engine = ChatEngine(modelContext: context)
        for id in ["first", "second"] {
            _ = await engine.execute(.init(id: id, name: "propose_meal",
                inputJSON: #"{"description":"Synthetic lunch"}"#))
        }
        let cards = engine.items.compactMap { item -> ChatProposal? in
            if case .proposal(let card) = item { return card }
            return nil
        }
        try #require(cards.count == 2)
        #expect(try context.fetchCount(FetchDescriptor<Meal>()) == 0)
        engine.confirm(cards[0])
        engine.confirm(cards[0])
        engine.draft = "Unsent"
        engine.clearConversation()
        #expect(engine.items.isEmpty)
        #expect(engine.draft.isEmpty)
        #expect(cards[0].status == .saved)
        #expect(cards[1].status == .discarded)
        engine.confirm(cards[1])
        #expect(try context.fetchCount(FetchDescriptor<Meal>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<ActivityEvent>()) == 1)
    }

    @Test func manualSavesProduceOneRecordAndEventEach() throws {
        let controller = PersistenceController(inMemory: true)
        let repo = HealthDataRepository(context: controller.container.mainContext)
        try repo.addMealChecked(Meal(rawText: "Synthetic meal"))
        try repo.addWorkoutChecked(WorkoutSession(type: "Synthetic session"))
        try repo.addSleepChecked(SleepEntry(perceivedQuality: 4))
        try repo.addCheckInChecked(DailyCheckIn(energy: 2))
        let reader = ModelContext(controller.container)
        let meals = try reader.fetch(FetchDescriptor<Meal>())
        #expect(meals.count == 1)
        #expect(meals.first?.calories == nil)
        #expect(try reader.fetchCount(FetchDescriptor<WorkoutSession>()) == 1)
        #expect(try reader.fetchCount(FetchDescriptor<SleepEntry>()) == 1)
        #expect(try reader.fetchCount(FetchDescriptor<DailyCheckIn>()) == 1)
        let events = try reader.fetch(FetchDescriptor<ActivityEvent>())
        #expect(events.count == 4)
        #expect(Set(events.compactMap(\.type)) == [.mealLogged, .workoutCompleted, .sleepLogged, .checkInCompleted])
    }

    @Test func pendingChangesAreNeitherCommittedNorDiscardedByManualActions() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.container.mainContext
        let repo = HealthDataRepository(context: context)
        context.insert(Meal(rawText: "Unrelated draft"))
        #expect(throws: NellCheckedWriteError.self) { try repo.addSleepChecked(SleepEntry()) }
        #expect(throws: NellCheckedWriteError.self) { try repo.addCheckInChecked(DailyCheckIn()) }
        #expect(throws: NellCheckedWriteError.self) {
            try repo.addWorkoutChecked(WorkoutSession(type: "Walk"))
        }
        #expect(context.hasChanges)
        #expect(try context.fetchCount(FetchDescriptor<ActivityEvent>()) == 0)
        #expect(try ModelContext(controller.container).fetchCount(FetchDescriptor<Meal>()) == 0)
        context.rollback()
    }

    #if DEBUG
    /// No defaults, Keychain, network or shared ledger. A call to reply would
    /// reserve usage here even if it never produced a visible reply.
    @MainActor
    private final class Fixture {
        let controller = PersistenceController(inMemory: true)
        var grant: NellAIConsent? = NellAIConsent(provider: .openAI, revision: UUID(),
                                                 savedContext: false, version: 1)
        var cents = 100
        var ledger = NellAIUsageLedger()
        var usageReads = 0
        var unreadable = false
        var requests: [[ChatTurn]] = []
        var toolNames: [String] = []
        var onReply: (@MainActor () -> Void)?
        var nextTools: [ChatToolCall] = []

        func makeEngine() -> ChatEngine {
            let service = NellChatService(
                active: { self.grant },
                budget: { self.cents },
                usage: {
                    self.usageReads += 1
                    if self.unreadable { throw AIClientError.storageFailure }
                    return self.ledger
                },
                reply: { grant, turns, tools, _ in
                    self.requests.append(turns)
                    self.toolNames = tools.map(\.name)
                    _ = try self.ledger.reserve(provider: grant.provider, model: grant.provider.coachModel,
                        operation: .coach, estimatedMicroUSD: 100, budgetCents: self.cents)
                    self.onReply?()
                    let calls = self.nextTools
                    self.nextTools = []
                    return ChatReply(text: "Synthetic reply", toolCalls: calls)
                }
            )
            return ChatEngine(modelContext: controller.container.mainContext, service: service)
        }
    }

    @Test func offlineAttemptsNeverReachHistoryProviderLedgerOrRecords() throws {
        let fixture = Fixture()
        let engine = fixture.makeEngine()
        let grant = try #require(fixture.grant)
        engine.draft = "Private unsent text"
        engine.refreshAvailability()
        #expect(engine.availability == .noNetwork)
        engine.sendDraft(to: grant)
        fixture.grant = nil
        engine.updateNetwork(true)
        #expect(engine.availability == .disconnected)
        #expect(engine.send("Offline attempt") == nil)
        fixture.grant = grant
        fixture.cents = 0
        engine.refreshAvailability()
        #expect(engine.availability == .paused)
        engine.sendDraft(to: grant)
        #expect(fixture.usageReads == 0)
        #expect(engine.draft == "Private unsent text")
        #expect(engine.items.isEmpty)
        #expect(engine.errorMessage == nil)
        #expect(!engine.isThinking)
        #expect(fixture.requests.isEmpty)
        #expect(fixture.ledger.entries.isEmpty)
        #expect(!fixture.controller.container.mainContext.hasChanges)
    }

    @Test func exhaustedAndUnreadableUsageFailClosedAndRecoverWithoutSending() throws {
        let fixture = Fixture()
        let grant = try #require(fixture.grant)
        let engine = fixture.makeEngine()
        _ = try fixture.ledger.reserve(provider: grant.provider, model: grant.provider.coachModel,
            operation: .coach, estimatedMicroUSD: 1_000_000, budgetCents: 100)
        engine.updateNetwork(true)
        #expect(engine.availability == .budgetReached)
        #expect(engine.send("No budget", to: grant) == nil)
        fixture.unreadable = true
        engine.refreshAvailability()
        #expect(engine.availability == .usageUnavailable)
        #expect(engine.send("No usage", to: grant) == nil)
        fixture.cents = 200
        fixture.unreadable = false
        engine.refreshAvailability()
        #expect(engine.availability == .connected(grant))
        #expect(fixture.requests.isEmpty)
        #expect(fixture.ledger.entries.count == 1)
    }

    @Test func reconnectPreservesTranscriptAndDraftButOnlySendsExplicitNewText() async throws {
        let fixture = Fixture()
        let engine = fixture.makeEngine()
        let grant = try #require(fixture.grant)
        engine.updateNetwork(true)
        let first = try #require(engine.send("First", to: grant))
        await first.value
        #expect(engine.items.count == 2)
        #expect(!fixture.toolNames.contains("get_health_profile"))
        #expect(fixture.toolNames.contains("propose_meal"))
        let ids = engine.items.map(\.id)
        engine.draft = "Do not forward"
        engine.updateNetwork(false)
        engine.sendDraft(to: grant)
        #expect(engine.send("Blocked", to: grant) == nil)
        fixture.grant = nil
        engine.refreshAvailability()
        let next = NellAIConsent(provider: .anthropic, revision: UUID(), savedContext: true, version: 1)
        fixture.grant = next
        engine.updateNetwork(true)
        engine.sendDraft(to: grant) // stale composer for a different provider
        #expect(engine.draft == "Do not forward")
        #expect(engine.items.map(\.id) == ids)
        #expect(fixture.requests.count == 1)
        #expect(engine.availability.message.contains(next.provider.name))
        let second = try #require(engine.send("Explicit suggestion", to: next))
        await second.value
        #expect(fixture.requests.count == 2)
        #expect(fixture.requests.last == [ChatTurn(role: .user, content: [.text("Explicit suggestion")])])
        #expect(fixture.toolNames.contains("get_health_profile"))
        #expect(engine.draft == "Do not forward")
    }

    @Test func rechecksConsentAndBudgetAtTapAndBeforeDispatch() async throws {
        let fixture = Fixture()
        let engine = fixture.makeEngine()
        let grant = try #require(fixture.grant)
        engine.updateNetwork(true)
        engine.draft = "Keep this draft"
        fixture.grant = nil
        engine.sendDraft(to: grant)
        #expect(engine.availability == .disconnected)
        #expect(engine.draft == "Keep this draft")
        fixture.grant = grant
        engine.refreshAvailability()
        let task = try #require(engine.send("Explicit", to: grant))
        fixture.cents = 0
        await task.value
        #expect(engine.availability == .paused)
        #expect(fixture.requests.isEmpty)
        #expect(fixture.ledger.entries.isEmpty)
        #expect(!engine.isThinking)
    }

    @Test func revokedGrantRejectsReplyAndPreventsReplay() async throws {
        let fixture = Fixture()
        let engine = fixture.makeEngine()
        engine.updateNetwork(true)
        fixture.onReply = { [weak fixture] in fixture?.grant = nil }
        let task = try #require(engine.send("Before revocation"))
        await task.value
        #expect(engine.availability == .disconnected)
        #expect(engine.items.count == 1)
        #expect(engine.errorMessage != nil)
        fixture.onReply = nil
        fixture.grant = NellAIConsent(provider: .openAI, revision: UUID(), savedContext: false, version: 1)
        engine.refreshAvailability()
        let fresh = try #require(engine.send("After revocation"))
        await fresh.value
        #expect(fixture.requests.last == [ChatTurn(role: .user, content: [.text("After revocation")])])
    }

    @Test func connectedProposalRemainsReviewableAfterNetworkLoss() async throws {
        let fixture = Fixture()
        let engine = fixture.makeEngine()
        let context = fixture.controller.container.mainContext
        let grant = try #require(fixture.grant)
        fixture.nextTools = [.init(id: "meal", name: "propose_meal",
            inputJSON: #"{"description":"Synthetic breakfast"}"#)]
        engine.updateNetwork(true)
        engine.draft = "  Draft breakfast  "
        let task = try #require(engine.sendDraft(to: grant))
        #expect(engine.draft.isEmpty)
        await task.value
        #expect(fixture.requests.count == 2)
        #expect(fixture.requests.first?.first?.content == [.text("Draft breakfast")])
        let cards = engine.items.compactMap { item -> ChatProposal? in
            if case .proposal(let card) = item { return card }
            return nil
        }
        let card = try #require(cards.first)
        engine.updateNetwork(false)
        #expect(engine.availability == .noNetwork)
        #expect(card.status == .pending)
        #expect(try context.fetchCount(FetchDescriptor<Meal>()) == 0)
        engine.confirm(card)
        engine.confirm(card)
        #expect(try context.fetchCount(FetchDescriptor<Meal>()) == 1)
        #expect(fixture.ledger.entries.count == 2)
        engine.updateNetwork(true)
        #expect(fixture.requests.count == 2)
    }

    @Test func blankOversizedAndRepeatedSendsDoNotConsumeAnotherRequest() async throws {
        let fixture = Fixture()
        let engine = fixture.makeEngine()
        let grant = try #require(fixture.grant)
        engine.updateNetwork(true)
        #expect(engine.send("  \n") == nil)
        engine.draft = String(repeating: "é", count: 6_001)
        engine.sendDraft(to: grant)
        #expect(engine.draft.utf8.count == 12_002)
        #expect(engine.items.isEmpty)
        let task = try #require(engine.send("One request"))
        #expect(engine.send("Second tap") == nil)
        engine.clearConversation()
        #expect(engine.items.count == 1)
        await task.value
        #expect(fixture.requests.count == 1)
        #expect(fixture.ledger.entries.count == 1)
    }
    #endif
}
