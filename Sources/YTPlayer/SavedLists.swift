import Foundation

/// The queue and History as kept on disk between launches. The file is input: `decode` checks every row as a pasted link is checked.
enum SavedLists {
    static let version = 1
    /// A file over this is refused unread, so `encode` must stay under it. A row holds one oEmbed reply's title and channel (under 16,384 bytes, even as a single character; `decode` accepts no more) plus under 400 bytes of escapes and keys: 200 rows are under 3.4 MB, and a test builds that case.
    static let maxBytes = 4 << 20

    struct Row: Codable, Equatable {
        var id: String
        var start: Int
        var played: Bool?
        var title: String?
        var author: String?
    }
    struct File: Codable { var version: Int; var queue: [Row]; var history: [Row] }
    struct Restored: Equatable { var queue: PlayQueue; var history: PlayHistory; var dropped: Int }
    enum Unreadable: String, Error { case json, version }

    private struct Header: Decodable { let version: Int }

    static func encode(queue: PlayQueue, history: PlayHistory) -> Data {
        func row(_ request: VideoRequest, _ title: TitleState, played: Bool? = nil) -> Row {
            Row(id: request.id, start: request.start, played: played, title: title.found?.title, author: title.found?.author)
        }
        let file = File(
            version: version,
            queue: queue.items.map { row($0.request, $0.title, played: $0.played) },
            history: history.items.map { row($0.request, $0.title) }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(file)) ?? Data()
    }

    static func decode(_ data: Data) -> Result<Restored, Unreadable> {
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data) else { return .failure(.json) }
        guard header.version == version else { return .failure(.version) }
        guard let file = try? decoder.decode(File.self, from: data) else { return .failure(.json) }

        var queue = PlayQueue()
        let queueRows = file.queue.compactMap { row in
            check(row).map { (played: row.played == true, request: $0.request, title: $0.title) }
        }
        for row in queueRows.prefix(PlayQueue.limit) {
            guard let id = queue.add(row.request, keeping: nil)?.id else { break }
            if row.played { queue.markPlayed(id) }
            if row.title != .pending { queue.resolve(row.request.id, as: row.title) }
        }

        var history = PlayHistory()
        let rows = file.history.compactMap(check)
        for checked in rows.reversed() { history.record(checked.request) }
        for checked in rows where checked.title != .pending { history.resolve(checked.request.id, as: checked.title) }

        let dropped = file.queue.count + file.history.count - queue.items.count - history.items.count
        return .success(Restored(queue: queue, history: history, dropped: dropped))
    }

    private static func check(_ row: Row) -> (request: VideoRequest, title: TitleState)? {
        guard YouTubeURL.isVideoID(row.id) else { return nil }
        let request = VideoRequest(id: row.id, start: (0..<YouTubeURL.cap).contains(row.start) ? row.start : 0)
        guard let title = row.title.flatMap({ TitleLookup.clean($0, limit: TitleLookup.maxTitle) }) else { return (request, .pending) }
        let author = row.author.flatMap { TitleLookup.clean($0, limit: TitleLookup.maxAuthor) }
        // A lookup never yields more bytes than one reply; characters alone would let a hand-edited file outgrow `maxBytes` once copied onto every row of that video.
        guard title.utf8.count + (author?.utf8.count ?? 0) <= TitleLookup.maxBytes else { return (request, .pending) }
        return (request, .found(VideoTitle(title: title, author: author)))
    }
}
