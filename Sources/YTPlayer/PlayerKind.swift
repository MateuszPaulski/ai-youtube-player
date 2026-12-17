enum PlayerLayout: Equatable, Sendable {
    case video
}

enum PlayerKind: String, CaseIterable, Sendable {
    case embed
    case native
    case music

    var title: String {
        switch self {
        case .embed: "YouTube Embed"
        case .native: "Native (AVPlayer)"
        case .music: "Music (spectrum)"
        }
    }

    /// Embed and native time the whole load; native stays under the 30 s smoke deadline, so its own timeout is what ends a stuck run. Music restarts its timeout when it reads the stream address and whenever a chunk arrives (`PlayerEvent.progress`), so it times a stall rather than the download of a long track, and stays under the smoke deadline so an offline run can check it.
    var loadTimeout: Duration {
        switch self {
        case .embed: .seconds(15)
        case .native: .seconds(20)
        case .music: .seconds(20)
        }
    }

    var layout: PlayerLayout { .video }

    /// The embed shows YouTube's own title on its page.
    var showsTitle: Bool { self != .embed }

    static func parse(_ s: String?) -> PlayerKind? { s.flatMap { PlayerKind(rawValue: $0.lowercased()) } }
    static func resolve(_ s: String?) -> PlayerKind { parse(s) ?? .embed }
}
