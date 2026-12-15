import Foundation

enum StreamURL {
    static func query(_ url: URL, _ name: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    /// Only an https address is handed to AVPlayer.
    static func isPlayable(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https"
    }

    static func isLoopback(_ url: URL) -> Bool {
        ["127.0.0.1", "localhost"].contains(url.host)
    }

    /// A redirect keeps the original scheme, and a loopback source stays on loopback.
    static func isTrustedRedirect(from original: URL, to target: URL, loopbackOnly: Bool) -> Bool {
        guard let scheme = original.scheme?.lowercased(), target.scheme?.lowercased() == scheme else { return false }
        return !loopbackOnly || isLoopback(target)
    }

    static func itag(_ url: URL) -> Int? {
        query(url, "itag").flatMap { Int($0) }
    }

    /// The track length in seconds from the `dur` parameter of an audio stream address.
    static func duration(_ url: URL) -> Double? {
        query(url, "dur").flatMap { Double($0) }.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }
}
