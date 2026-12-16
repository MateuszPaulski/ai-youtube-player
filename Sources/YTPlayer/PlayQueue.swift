import Foundation

/// One start of a video; the serial tells two plays of the same request apart.
struct Play: Equatable, Sendable {
    let request: VideoRequest
    let serial: Int
    /// The queue row this start came from; nil for a direct start. Part of the identity.
    var item: QueueItem.ID? = nil
}

enum TitleState: Equatable, Sendable {
    case pending, found(VideoTitle), failed
}

struct QueueItem: Identifiable, Equatable, Sendable {
    let id: Int
    let request: VideoRequest
    var title: TitleState = .pending
    var played = false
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

    /// Ignored for an item that has left the queue.
    mutating func setTitle(_ title: TitleState, for id: QueueItem.ID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].title = title
    }

    /// Copies a found title to every waiting item for the same video, so one video is asked about once. A failed lookup is not copied: that video is asked again.
    mutating func copyKnownTitles() {
        var found: [String: TitleState] = [:]
        for item in items { if case .found = item.title { found[item.request.id] = item.title } }
        for index in items.indices where items[index].title == .pending {
            if let title = found[items[index].request.id] { items[index].title = title }
        }
    }

    /// The oldest item still waiting for its title.
    var nextLookup: QueueItem? { items.first { $0.title == .pending } }
}

enum AutoAdvance {
    static let endTolerance = 5.0

    /// The IFrame API documents nothing about ads, so ENDED counts only for the play on screen and near its end; an unknown duration counts as the end.
    static func shouldAdvance(ended: Play, current: Play?, hasNext: Bool, time: Double, duration: Double) -> Bool {
        ended == current && hasNext && (duration <= 0 || time >= duration - endTolerance)
    }
}
