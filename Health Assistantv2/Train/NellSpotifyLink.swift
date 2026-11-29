import Foundation

enum NellSpotifyLink {
    /// Only a valid Spotify playlist universal link. No credentials, external
    /// redirect URLs, or arbitrary URL schemes are accepted.
    static func playlistURL(_ input: String) -> URL? {
        guard let components = URLComponents(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme == "https", components.host?.lowercased() == "open.spotify.com",
              components.user == nil, components.password == nil, components.port == nil else { return nil }
        let parts = components.path.split(separator: "/")
        guard parts.count == 2, parts[0] == "playlist", parts[1].count == 22,
              parts[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return URL(string: "https://open.spotify.com/playlist/\(parts[1])")
    }
}
