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

    /// Native stays under the 30 s smoke deadline, so its own timeout is what ends a stuck run. Music downloads the whole track first (an hour is about 58 MB), so it gets longer and the smoke deadline ends its stuck runs.
    var loadTimeout: Duration {
        switch self {
        case .embed: .seconds(15)
        case .native: .seconds(20)
        case .music: .seconds(60)
        }
    }

    var layout: PlayerLayout { .video }

    /// The embed shows YouTube's own title on its page.
    var showsTitle: Bool { self != .embed }

    static func parse(_ s: String?) -> PlayerKind? { s.flatMap { PlayerKind(rawValue: $0.lowercased()) } }
    static func resolve(_ s: String?) -> PlayerKind { parse(s) ?? .embed }
}
