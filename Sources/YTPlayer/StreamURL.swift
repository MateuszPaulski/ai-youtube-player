import Foundation

enum StreamURL {
    static func query(_ url: URL, _ name: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    static func itag(_ url: URL) -> Int? {
        query(url, "itag").flatMap { Int($0) }
    }
}
