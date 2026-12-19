import ActivityKit
import Foundation
import Testing
@testable import Health_Assistantv2

@MainActor
struct NellWorkoutActivityProjectionTests {
    @Test func privateProjectionContainsOnlyGenericProgress() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let session = ActiveWorkoutSession(startedAt: date, titleSnapshot: "PRIVATE_TITLE", activeSegmentStartedAt: date)
        let privateState = try #require(NellWorkoutActivityProjection.make(session: session, revealNames: false, now: date))
        #expect(privateState.state.title == nil)
        #expect(privateState.state.exercise == nil)
        #expect(privateState.state.elapsedAnchor == date)
        let revealed = try #require(NellWorkoutActivityProjection.make(session: session, revealNames: true, now: date))
        #expect(revealed.state.title == "PRIVATE_TITLE")
        session.statusRaw = ActiveWorkoutStatus.completed.rawValue
        #expect(NellWorkoutActivityProjection.make(session: session, revealNames: true) == nil)
    }

    @Test func spotifyLinksAreRestrictedAndTrackingParametersRemoved() {
        let id = "37i9dQZF1DX76WlfdYCHE3"
        let url = NellSpotifyLink.playlistURL("https://open.spotify.com/playlist/\(id)?si=test")
        #expect(url?.absoluteString == "https://open.spotify.com/playlist/\(id)")
        #expect(NellSpotifyLink.playlistURL("https://example.com/playlist/\(id)") == nil)
        #expect(NellSpotifyLink.playlistURL("spotify:playlist:\(id)") == nil)
    }

    @Test func activePausedAndExpiredRestHaveDistinctWidgetStates() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let end = start.addingTimeInterval(60)
        let session = ActiveWorkoutSession(startedAt: start, titleSnapshot: "Private", activeSegmentStartedAt: start)
        session.restStartedAt = start
        session.restDurationSeconds = 60
        session.restEndsAt = end
        let live = try #require(NellWorkoutActivityProjection.make(session: session, revealNames: false, now: start))
        #expect(live.state.restPhase(at: start) == .countingDown(end))
        #expect(live.state.restPhase(at: end) == .expired)
        #expect(live.state.restPhase(at: start, isStale: true) == .expired)
        let expired = try #require(NellWorkoutActivityProjection.make(session: session, revealNames: false, now: end))
        #expect(expired.state.restEnd == nil && expired.state.restPhase(at: end) == .expired)
        session.statusRaw = ActiveWorkoutStatus.paused.rawValue
        session.restEndsAt = nil
        session.restDurationSeconds = 35
        session.accumulatedActiveSeconds = 25
        let paused = try #require(NellWorkoutActivityProjection.make(session: session, revealNames: false, now: end))
        #expect(paused.state.elapsedAnchor == nil && paused.state.elapsedSeconds == 25)
        #expect(paused.state.restEnd == nil && paused.state.restPhase(at: end, isStale: true) == .paused(35))
        session.restDurationSeconds = 0
        let done = try #require(NellWorkoutActivityProjection.make(session: session, revealNames: false, now: end))
        #expect(done.state.restPhase(at: end) == .expired)
        session.restStartedAt = nil
        let cleared = try #require(NellWorkoutActivityProjection.make(session: session, revealNames: false, now: end))
        #expect(cleared.state.restPhase(at: end) == .inactive)
    }

    @Test func projectionSwitchesSessionsAndEndsAfterCompletionOrAbandonment() throws {
        let now = Date.now
        let running = ActiveWorkoutSession(updatedAt: now, titleSnapshot: "Running", activeSegmentStartedAt: now)
        let paused = ActiveWorkoutSession(updatedAt: now, status: .paused, titleSnapshot: "Paused")
        let sessions = [paused, running]
        let active = try #require(NellWorkoutActivityProjection.make(sessions: sessions, revealNames: false, now: now))
        #expect(active.sessionID == running.id)
        #expect(NellWorkoutActivityCoordinator.shouldKeepActivity(
            sessionID: running.id, state: .stale, target: active, alreadyMatched: false
        ))
        #expect(!NellWorkoutActivityCoordinator.shouldKeepActivity(
            sessionID: running.id, state: .active, target: active, alreadyMatched: true
        ))
        running.statusRaw = ActiveWorkoutStatus.completed.rawValue
        running.workoutLogCreated = true
        let next = try #require(NellWorkoutActivityProjection.make(sessions: sessions, revealNames: false, now: now))
        #expect(next.sessionID == paused.id && next.state.paused)
        #expect(!NellWorkoutActivityCoordinator.shouldKeepActivity(
            sessionID: running.id, state: .active, target: next, alreadyMatched: false
        ))
        paused.statusRaw = ActiveWorkoutStatus.abandoned.rawValue
        let ended = NellWorkoutActivityProjection.make(sessions: sessions, revealNames: false)
        #expect(ended == nil)
        #expect(!NellWorkoutActivityCoordinator.shouldKeepActivity(
            sessionID: paused.id, state: .active, target: ended, alreadyMatched: false
        ))
        #expect(NellWorkoutActivityProjection.make(session: paused, revealNames: false) == nil)
    }
}
