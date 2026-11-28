import ActivityKit
import Foundation

/// Only generic workout progress crosses the app-extension boundary.
/// No profile, measurements, cycle records or meal logs are included.
struct NellWorkoutActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let title: String?
        let exercise: String?
        let stepIndex: Int
        let stepCount: Int
        let setIndex: Int?
        let setCount: Int?
        let paused: Bool
        let elapsedAnchor: Date?
        let elapsedSeconds: Int
        let restEnd: Date?
        let pausedRestSeconds: Int?
    }

    let sessionID: UUID
}

enum NellWorkoutLink {
    static let url = URL(string: "nell://workout")!
}
