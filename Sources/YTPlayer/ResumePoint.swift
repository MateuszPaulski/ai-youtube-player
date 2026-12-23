import Foundation

/// The video that was on screen at quit. Its file is input: `decode` checks it as a saved row is checked.
struct ResumePoint: Equatable, Sendable {
    var request: VideoRequest
    var position: Double
    var volume: Double
    var muted: Bool
    /// Index of its queue row; nil when it was not started from the queue.
    var row: Int?

    private static let version = 1

    private struct File: Codable {
        var version: Int
        var id: String
        var start: Int
        var position: Double
        var volume: Double
        var muted: Bool
        var row: Int?
    }

    func encoded() throws -> Data {
        try JSONEncoder().encode(File(version: Self.version, id: request.id, start: request.start, position: position, volume: volume, muted: muted, row: row))
    }

    static func decode(_ data: Data) -> ResumePoint? {
        guard let file = try? JSONDecoder().decode(File.self, from: data), file.version == version,
              let request = SavedLists.check(SavedLists.Row(id: file.id, start: file.start))?.request else { return nil }
        return ResumePoint(
            request: request,
            position: (0..<Double(YouTubeURL.cap)).contains(file.position) ? file.position : 0,
            volume: (0...1).contains(file.volume) ? file.volume : 1,
            muted: file.muted,
            row: file.row
        )
    }
}

/// Kept from a quit to the next launch only, so a video that crashes the app cannot do it at every launch.
struct ResumeStore {
    static let maxBytes = 4096
    let url: URL

    /// The file never outlives the launch that looked for it, whether or not it can be read or decoded.
    func take() -> ResumePoint? {
        defer { try? FileManager.default.removeItem(at: url) }
        func refuse(_ reason: String) -> ResumePoint? {
            Log.event("resume unreadable reason=\(reason)")
            return nil
        }
        let found: Data?
        do {
            found = try AppFiles.read(url, maxBytes: Self.maxBytes)
        } catch {
            return refuse(error.rawValue)
        }
        guard let data = found else { return nil }
        return ResumePoint.decode(data) ?? refuse("json")
    }

    func save(_ point: ResumePoint) {
        do {
            let data = try point.encoded()
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            Log.event("resume saved")
        } catch {
            Log.event("resume save failed")
        }
    }
}
