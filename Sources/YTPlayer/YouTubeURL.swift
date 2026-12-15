import Foundation

struct VideoRequest: Equatable, Sendable {
    let id: String
    let start: Int
}

enum YouTubeURL {
    private static let hosts: Set<String> = [
        "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com",
        "youtube-nocookie.com", "www.youtube-nocookie.com", "youtu.be",
    ]
    private static let cap = 1_000_000_000
    private static let idPathPrefixes: Set<String> = ["shorts", "live", "embed", "v"]

    static func parse(_ input: String) -> VideoRequest? {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if isVideoID(s) { return VideoRequest(id: s, start: 0) }

        let hasScheme = s.range(of: "^[A-Za-z][A-Za-z0-9+.-]*://", options: .regularExpression) != nil
        let withScheme = hasScheme ? s : "https://" + s
        guard let c = URLComponents(string: withScheme),
              let scheme = c.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = c.host?.lowercased(), hosts.contains(host) else { return nil }

        let path = c.path.split(separator: "/").map(String.init)
        let query = c.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }

        let id: String?
        if host == "youtu.be" {
            id = path.first
        } else if path.first == "watch" {
            id = value("v")
        } else if path.count >= 2, idPathPrefixes.contains(path[0]) {
            id = path[1]
        } else {
            id = nil
        }
        guard let id, isVideoID(id) else { return nil }
        return VideoRequest(id: id, start: seconds(value("t") ?? value("start")))
    }

    /// Like `parse`, but a bare video id is nil: only something that is visibly a link counts.
    static func parseURL(_ input: String) -> VideoRequest? {
        isVideoID(input.trimmingCharacters(in: .whitespacesAndNewlines)) ? nil : parse(input)
    }

    private static func isVideoID(_ s: String) -> Bool {
        s.utf8.count == 11 && s.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "_" || $0 == "-" }
    }

    /// "90", "90s", "1m30s", "1m30", "1h2m3s"; anything else, including values over ~31 years, is 0.
    private static func seconds(_ s: String?) -> Int {
        guard let s, !s.isEmpty else { return 0 }
        if let n = Int(s) { return (0..<cap).contains(n) ? n : 0 }
        var total = 0, digits = ""
        for ch in s {
            if ch.isASCII, ch.isNumber { digits.append(ch); continue }
            guard digits.count <= 9, let n = Int(digits) else { return 0 }
            switch ch {
            case "h": total += n * 3600
            case "m": total += n * 60
            case "s": total += n
            default: return 0
            }
            guard total < cap else { return 0 }
            digits = ""
        }
        guard !digits.isEmpty else { return total }
        guard digits.count <= 9, let n = Int(digits), total + n < cap else { return 0 }
        return total + n
    }
}
