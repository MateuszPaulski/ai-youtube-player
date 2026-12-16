import Foundation

/// What an `aiytplayer://add?url=…&url=…` or `…://play?url=…` link asks for. The link is untrusted text from another app.
struct LinkCommand: Equatable {
    enum Action: Equatable { case add, play }

    static let schemes: Set<String> = ["aiytplayer", "aiytplayer-dbg"]
    static let maxLength = 8192
    static let maxItems = 20

    let action: Action
    let requests: [VideoRequest]
    /// Values that were not YouTube links, repeated ids, or over the per-link limit; for the log.
    let dropped: Int

    /// Nil when the scheme is not ours, the link is too long, or it is not a bare `add` or `play` address (user, password, port, path, fragment and percent-encoded host are all refused), or it holds no valid video.
    static func parse(_ url: URL) -> LinkCommand? {
        guard url.absoluteString.utf8.count <= maxLength,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), schemes.contains(scheme),
              components.user == nil, components.password == nil, components.port == nil, components.fragment == nil,
              components.percentEncodedPath.isEmpty || components.percentEncodedPath == "/",
              let action = components.percentEncodedHost.flatMap(action) else { return nil }
        var requests: [VideoRequest] = []
        var seen: Set<String> = []
        var dropped = 0
        for item in components.queryItems ?? [] where item.name == "url" {
            guard requests.count < maxItems,
                  let request = item.value.flatMap(YouTubeURL.parse),
                  seen.insert(request.id).inserted else {
                dropped += 1
                continue
            }
            requests.append(request)
        }
        return requests.isEmpty ? nil : LinkCommand(action: action, requests: requests, dropped: dropped)
    }

    private static func action(_ host: String) -> Action? {
        switch host.lowercased() {
        case "add": .add
        case "play": .play
        default: nil
        }
    }
}

/// A `play` link that follows another honoured one too closely is treated as `add`, so a caller cannot keep replacing what is on screen.
enum PlayPacing {
    static let window = Duration.seconds(5)

    static func action(for requested: LinkCommand.Action, now: ContinuousClock.Instant, lastPlay: ContinuousClock.Instant?) -> LinkCommand.Action {
        guard requested == .play, let lastPlay, lastPlay.duration(to: now) < window else { return requested }
        return .add
    }
}
