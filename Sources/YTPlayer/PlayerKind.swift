enum PlayerLayout: Equatable, Sendable {
    case video
}

enum PlayerKind: String, CaseIterable, Identifiable, Sendable {
    case embed
    case native

    var id: String { rawValue }

    var title: String {
        switch self {
        case .embed: "YouTube Embed"
        case .native: "Native (AVPlayer)"
        }
    }

    /// Native stays under the 30 s smoke deadline, so its own timeout is what ends a stuck run.
    var loadTimeout: Duration {
        switch self {
        case .embed: .seconds(15)
        case .native: .seconds(20)
        }
    }

    var layout: PlayerLayout { .video }

    static func parse(_ s: String?) -> PlayerKind? { s.flatMap { PlayerKind(rawValue: $0.lowercased()) } }
    static func resolve(_ s: String?) -> PlayerKind { parse(s) ?? .embed }
}
