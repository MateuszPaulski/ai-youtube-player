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

    /// Nil unless the address text is exactly `scheme://add?…`, `scheme://play?…` or the same with `/` before the `?` (user info, password, port, path, fragment and a percent-encoded host are all refused), the scheme is ours, the link is not too long, and it holds a valid video. The text itself is checked because URLComponents' decoded accessors report nil for invalid percent bytes.
    static func parse(_ url: URL) -> LinkCommand? {
        let text = url.absoluteString.lowercased()
        guard url.absoluteString.utf8.count <= maxLength,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), schemes.contains(scheme),
              let host = components.percentEncodedHost?.lowercased(), let action = action(host),
              !text.utf8.contains(UInt8(ascii: "#")),
              text.hasPrefix("\(scheme)://\(host)?") || text.hasPrefix("\(scheme)://\(host)/?") else { return nil }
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
        switch host {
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
