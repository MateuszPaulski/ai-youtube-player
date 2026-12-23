import Foundation

/// One start of a video; the serial tells two plays of the same request apart.
struct Play: Equatable, Sendable {
    let request: VideoRequest
    let serial: Int
    /// The queue row this start came from; nil for a direct start. Part of the identity.
    var item: QueueItem.ID? = nil
    var resume: ResumePoint? = nil
}

enum TitleState: Equatable, Sendable {
    case pending, found(VideoTitle), failed
    /// YouTube answered without a usable title; kept in the saved file, unlike `.failed`.
    case unavailable

    var found: VideoTitle? { if case .found(let title) = self { title } else { nil } }

    /// A found title replaces pending, failed and unavailable; unavailable replaces pending and failed; a failure replaces only pending; a found title stays.
    func receiving(_ answer: TitleState) -> TitleState {
        switch self {
        case .found: self
        case .failed: answer == .pending || answer == .failed ? self : answer
        case .unavailable: answer.found == nil ? self : answer
        case .pending: answer
        }
    }
}

struct QueueItem: Identifiable, Equatable, Sendable {
    let id: Int
    let request: VideoRequest
    var title: TitleState = .pending
    var played = false
}

struct BulkAdd: Equatable {
    var ids: [QueueItem.ID] = []
    var skipped = 0
    var full = 0
    var dropped: [QueueItem] = []

    var notice: String? {
        if full > 0 { return "Queued \(ids.count) of \(ids.count + full): the queue is full." }
        return ids.isEmpty && skipped > 0 ? "These videos are already waiting in the queue." : nil
    }
}

struct PlayQueue: Equatable {
    static let limit = 100
    private(set) var items: [QueueItem] = []
    private var lastID = 0

    /// Nil when the queue is full and no played row other than `current` can go; otherwise the new id and the played row dropped to make room.
    mutating func add(_ request: VideoRequest, keeping current: QueueItem.ID?) -> (id: QueueItem.ID, dropped: QueueItem?)? {
        var dropped: QueueItem?
        if items.count >= Self.limit {
            guard let index = items.firstIndex(where: { $0.played && $0.id != current }) else { return nil }
            dropped = items.remove(at: index)
        }
        lastID += 1
        items.append(QueueItem(id: lastID, request: request))
        return (lastID, dropped)
    }

    /// Videos already waiting are skipped; `firstAlways` still gives the first a new row, so it can be played.
    mutating func addAll(_ requests: [VideoRequest], keeping current: QueueItem.ID?, firstAlways: Bool = false) -> BulkAdd {
        let waiting = Set(items.filter { !$0.played }.map(\.request.id))
        var result = BulkAdd()
        for (index, request) in requests.enumerated() {
            if waiting.contains(request.id), !(firstAlways && index == 0) {
                result.skipped += 1
            } else if let added = add(request, keeping: current) {
                result.ids.append(added.id)
                if let row = added.dropped { result.dropped.append(row) }
            } else {
                result.full += 1
            }
        }
        return result
    }

    /// Nil when the item is already gone.
    mutating func remove(_ id: QueueItem.ID) -> QueueItem? {
        items.firstIndex { $0.id == id }.map { items.remove(at: $0) }
    }

    mutating func removeAll() { items.removeAll() }

    /// No-op for a gone id; the row keeps its place.
    mutating func markPlayed(_ id: QueueItem.ID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].played = true
    }

    /// The next unplayed row: the first below `current`, else the first from the top; nil when none is left. A nil `current`, or one that is no longer in the queue, counts from the top.
    func next(after current: QueueItem.ID?) -> QueueItem? {
        let start = current.flatMap { id in items.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0
        return items[start...].first(where: { !$0.played }) ?? items[..<start].first(where: { !$0.played })
    }

    /// The row directly above `current`, played or not; nil when `current` is nil, no longer in the queue, or the first row.
    func previous(before current: QueueItem.ID?) -> QueueItem? {
        guard let index = items.firstIndex(where: { $0.id == current }), index > 0 else { return nil }
        return items[index - 1]
    }

    /// Row ids are reassigned at launch but the order is kept, so a saved index counts only if that row holds the video.
    func item(at row: Int?, for videoID: String) -> QueueItem.ID? {
        guard let row, items.indices.contains(row), items[row].request.id == videoID else { return nil }
        return items[row].id
    }

    /// The first found title of that video.
    func title(for videoID: String) -> VideoTitle? {
        items.lazy.compactMap { $0.request.id == videoID ? $0.title.found : nil }.first
    }

    func needsTitle(_ videoID: String) -> Bool {
        items.contains { $0.request.id == videoID && $0.title == .pending }
    }

    /// Applies one answer to every row of that video.
    mutating func resolve(_ videoID: String, as answer: TitleState) {
        for index in items.indices where items[index].request.id == videoID { items[index].title = items[index].title.receiving(answer) }
    }

    /// The oldest row still waiting for its title, played ones included.
    var nextLookup: QueueItem? { items.first { $0.title == .pending } }
}

enum AutoAdvance {
    static let endTolerance = 5.0

    /// An unknown duration counts as the end.
    static func atEnd(time: Double, duration: Double) -> Bool {
        duration <= 0 || time >= duration - endTolerance
    }

    /// The IFrame API documents nothing about ads, so ENDED counts only for the play on screen and near its end.
    static func shouldAdvance(ended: Play, current: Play?, hasNext: Bool, time: Double, duration: Double) -> Bool {
        ended == current && hasNext && atEnd(time: time, duration: duration)
    }
}
