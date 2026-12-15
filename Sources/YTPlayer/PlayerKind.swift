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

    /// Native and music stay under the 30 s smoke deadline, so their own timeout is what ends a stuck run. Music reads the full stream list and waits for the stream address to become usable; one measured start took about 18 s.
    var loadTimeout: Duration {
        switch self {
        case .embed: .seconds(15)
        case .native: .seconds(20)
        case .music: .seconds(25)
        }
    }

    var layout: PlayerLayout { .video }

    static func parse(_ s: String?) -> PlayerKind? { s.flatMap { PlayerKind(rawValue: $0.lowercased()) } }
    static func resolve(_ s: String?) -> PlayerKind { parse(s) ?? .embed }
}
