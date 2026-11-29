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
        let resolvedStepCount: Int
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

    static func url(for sessionID: UUID) -> URL {
        URL(string: "nell://workout?session=\(sessionID.uuidString)") ?? url
    }

    static func sessionID(from url: URL) -> UUID? {
        guard url.scheme?.lowercased() == "nell", url.host == "workout" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first(where: { $0.name == "session" })?.value.flatMap(UUID.init(uuidString:))
    }
}
