import Foundation

struct HistoryItem: Identifiable, Equatable, Sendable {
    let request: VideoRequest
    var title: TitleState
    var id: String { request.id }
}

/// Every video started, most recent first, one row per video; kept between launches by `PlayerModel`'s store.
struct PlayHistory: Equatable {
    static let limit = 100
    private(set) var items: [HistoryItem] = []

    /// Moves the video to the top. The row takes the newest request (its start time) and keeps the old row's title; a new row is pending. The oldest row falls off past the limit.
    mutating func record(_ request: VideoRequest) {
        var title = TitleState.pending
        if let index = items.firstIndex(where: { $0.id == request.id }) { title = items.remove(at: index).title }
        items.insert(HistoryItem(request: request, title: title), at: 0)
        if items.count > Self.limit { items.removeLast() }
    }

    mutating func removeAll() { items.removeAll() }

    func title(for videoID: String) -> VideoTitle? {
        items.first { $0.id == videoID }?.title.found
    }

    func needsTitle(_ videoID: String) -> Bool {
        items.contains { $0.id == videoID && $0.title == .pending }
    }

    /// Applies one answer to the video's row.
    mutating func resolve(_ videoID: String, as answer: TitleState) {
        for index in items.indices where items[index].id == videoID { items[index].title = items[index].title.receiving(answer) }
    }

    /// Top-down, so the video on screen comes first.
    var nextLookup: HistoryItem? { items.first { $0.title == .pending } }
}
