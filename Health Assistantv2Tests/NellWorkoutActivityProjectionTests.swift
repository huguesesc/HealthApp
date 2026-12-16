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
}
