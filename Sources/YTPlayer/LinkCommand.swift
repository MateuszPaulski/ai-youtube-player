import Foundation

/// What an `aiytplayer://add?url=…&url=…` or `…://play?url=…` link asks for, or one naming a `playlist=…`. The link is untrusted text from another app.
struct LinkCommand: Equatable {
    enum Action: Equatable { case add, play }
    /// Why a link is not honoured; the raw value goes to the log.
    enum Refusal: String, Error {
        case unusable
        case playlistRepeated = "playlist-repeated", playlistName = "playlist-name", playlistNoVideo = "playlist-novideo"
        case playlistMixed = "playlist-mixed", playlistMissing = "playlist-missing", playlistEmpty = "playlist-empty"
        case playlistLimit = "playlist-limit", playlistsOff = "playlists-off"

        var logLine: String { self == .unusable ? "link ignored" : "link ignored reason=\(rawValue)" }
    }

    static let schemes: Set<String> = ["aiytplayer", "aiytplayer-dbg"]
    static let maxLength = 8192
    static let maxItems = 20

    let action: Action
    let requests: [VideoRequest]
    /// Values that were not YouTube links, repeated ids, or over the per-link limit; for the log.
    let dropped: Int
    var playlist: PlaylistName? = nil

    /// `.unusable` unless the address text is exactly `scheme://add?…`, `scheme://play?…` or the same with `/` before the `?` (user info, password, port, path, fragment and a percent-encoded host are all refused), the scheme is ours, the link is not too long, and it holds a valid video or a `playlist`. The text itself is checked because URLComponents' decoded accessors report nil for invalid percent bytes.
    static func parse(_ url: URL) -> Result<LinkCommand, Refusal> {
        let text = url.absoluteString.lowercased()
        guard url.absoluteString.utf8.count <= maxLength,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), schemes.contains(scheme),
              let host = components.percentEncodedHost?.lowercased(), let action = action(host),
              !text.utf8.contains(UInt8(ascii: "#")),
              text.hasPrefix("\(scheme)://\(host)?") || text.hasPrefix("\(scheme)://\(host)/?") else { return .failure(.unusable) }
        let items = components.queryItems ?? []
        let names = items.filter { $0.name == "playlist" }
        var playlist: PlaylistName?
        if !names.isEmpty {
            guard names.count == 1 else { return .failure(.playlistRepeated) }
            guard let name = names[0].value.flatMap(PlaylistName.init) else { return .failure(.playlistName) }
            playlist = name
        }
        let values = items.filter { $0.name == "url" }
        if playlist != nil, action == .play, !values.isEmpty { return .failure(.playlistMixed) }
        var requests: [VideoRequest] = []
        var seen: Set<String> = []
        var dropped = 0
        for item in values {
            guard requests.count < maxItems,
                  let request = item.value.flatMap(YouTubeURL.parse),
                  seen.insert(request.id).inserted else {
                dropped += 1
                continue
            }
            requests.append(request)
        }
        if requests.isEmpty {
            if playlist == nil { return .failure(.unusable) }
            if !values.isEmpty { return .failure(.playlistNoVideo) }
        }
        return .success(LinkCommand(action: action, requests: requests, dropped: dropped, playlist: playlist))
    }

    /// Nil for a link with no playlist. A missing playlist is refused only when the link could not create it.
    func refusal(in playlists: Playlists) -> Refusal? {
        guard let playlist else { return nil }
        let existing = playlists.named(playlist)
        if !requests.isEmpty { return existing == nil && playlists.isFull ? .playlistLimit : nil }
        guard let existing else { return .playlistMissing }
        return action == .play && existing.rows.isEmpty ? .playlistEmpty : nil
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
