import Foundation

enum StreamURL {
    static func query(_ url: URL, _ name: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    /// Only an https address is handed to AVPlayer.
    static func isPlayable(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https"
    }

    static func itag(_ url: URL) -> Int? {
        query(url, "itag").flatMap { Int($0) }
    }
}
