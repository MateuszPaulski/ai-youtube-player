enum PlayerLayout: Equatable, Sendable {
    case video
}

enum PlayerKind: String, Sendable {
    case embed

    var loadTimeout: Duration { switch self { case .embed: .seconds(15) } }
    var layout: PlayerLayout { switch self { case .embed: .video } }

    static func parse(_ s: String?) -> PlayerKind? { s.flatMap { PlayerKind(rawValue: $0.lowercased()) } }
    static func resolve(_ s: String?) -> PlayerKind { parse(s) ?? .embed }
}
