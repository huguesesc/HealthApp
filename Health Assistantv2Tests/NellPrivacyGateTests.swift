import Foundation
import Testing
@testable import Health_Assistantv2

struct NellPrivacyGateTests {
    @Test func staleAuthenticationCannotUnlockAfterBackground() {
        var state = NellUnlockState()
        let old = state.begin()
        state.lock()
        let current = state.begin()
        let staleAccepted = state.finish(old, success: true)
        #expect(!staleAccepted)
        #expect(!state.unlocked)
        let accepted = state.finish(current, success: true)
        #expect(accepted)
        #expect(state.unlocked)
        state.lock()
        #expect(!state.unlocked)
    }

    @Test func failedAuthenticationStaysLocked() {
        var state = NellUnlockState()
        let id = state.begin()
        let accepted = state.finish(id, success: false)
        #expect(accepted)
        #expect(!state.unlocked)
        #expect(state.attempt == nil)
    }
}
