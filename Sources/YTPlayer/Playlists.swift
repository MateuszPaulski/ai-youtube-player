import Foundation

struct PlaylistName: Equatable, Sendable {
    static let maxCharacters = 50
    /// A single character can hold any number of combining scalars, so the character limit alone does not bound a name.
    static let maxBytes = 2048
    let text: String

    /// Nil when nothing visible is left.
    init?(_ raw: String) {
        var name = raw
        // A cut can leave something a second cleaning would change, and the saved name must read back unchanged.
        while true {
            guard var next = TitleLookup.clean(name, limit: Self.maxCharacters) else { return nil }
            while next.utf8.count > Self.maxBytes { next.removeLast() }
            if next.unicodeScalars.elementsEqual(name.unicodeScalars) { break }
            name = next
        }
        text = name
    }

    /// Case and invisible characters do not make another playlist. Spaces are joined again, as dropping those can leave two together.
    var key: String {
        let visible = text.unicodeScalars.filter { !$0.properties.isDefaultIgnorableCodePoint }
        let words = visible.split { $0.properties.isWhitespace }.map { String(Substring($0)) }
        return words.joined(separator: " ").folding(options: .caseInsensitive, locale: nil)
    }

    func matches(_ other: PlaylistName) -> Bool { key == other.key }

    /// "<base> <n>", the base cut first so the whole fits both limits.
    func numbered(_ n: Int) -> PlaylistName {
        let suffix = " \(n)"
        var base = String(text.prefix(Self.maxCharacters - suffix.count))
        while base.utf8.count + suffix.utf8.count > Self.maxBytes { base.removeLast() }
        return PlaylistName(base + suffix)!
    }
}

typealias PlaylistRow = HistoryItem

struct Playlist: Identifiable, Equatable, Sendable {
    static let rowLimit = 100
    /// In memory only; a rename keeps it.
    let id: Int
    fileprivate(set) var name: PlaylistName
    fileprivate(set) var rows: [PlaylistRow]

    var isFull: Bool { rows.count >= Self.rowLimit }
    var countText: String { rows.count == 1 ? "1 video" : "\(rows.count) videos" }

    func contains(_ videoID: String) -> Bool { rows.contains { $0.id == videoID } }
}

struct PlaylistAdd: Equatable { var added = 0; var skipped = 0; var full = 0 }

struct Playlists: Equatable {
    static let limit = 50
    /// Always in list order.
    private(set) var items: [Playlist] = []
    private var lastID = 0

    init() {}

    /// Nil when a limit is broken or two names match. A repeated video keeps its first row.
    init?(restoring lists: [(name: PlaylistName, rows: [PlaylistRow])]) {
        for list in lists {
            guard list.rows.count <= Playlist.rowLimit, let id = create(list.name), let index = index(of: id) else { return nil }
            var seen = Set<String>()
            items[index].rows = list.rows.filter { seen.insert($0.id).inserted }
        }
    }

    var isFull: Bool { items.count >= Self.limit }
    var rowCount: Int { items.reduce(0) { $0 + $1.rows.count } }

    subscript(id: Playlist.ID) -> Playlist? { items.first { $0.id == id } }

    func named(_ name: PlaylistName) -> Playlist? { items.first { $0.name.matches(name) } }

    /// Nil when the name is taken or the limit is reached.
    mutating func create(_ name: PlaylistName) -> Playlist.ID? {
        guard !isFull, named(name) == nil else { return nil }
        lastID += 1
        items.append(Playlist(id: lastID, name: name, rows: []))
        sort()
        return lastID
    }

    /// False when another playlist has the name, or the id is gone.
    mutating func rename(_ id: Playlist.ID, to name: PlaylistName) -> Bool {
        guard let index = index(of: id), !items.contains(where: { $0.id != id && $0.name.matches(name) }) else { return false }
        items[index].name = name
        sort()
        return true
    }

    mutating func delete(_ id: Playlist.ID) -> Playlist? {
        index(of: id).map { items.remove(at: $0) }
    }

    mutating func add(_ requests: [VideoRequest], to id: Playlist.ID) -> PlaylistAdd {
        var result = PlaylistAdd()
        guard let index = index(of: id) else { return result }
        for request in requests {
            if items[index].contains(request.id) {
                result.skipped += 1
            } else if items[index].isFull {
                result.full += 1
            } else {
                items[index].rows.append(PlaylistRow(request: request, title: .pending))
                result.added += 1
            }
        }
        return result
    }

    mutating func removeRow(_ videoID: String, from id: Playlist.ID) -> Bool {
        guard let index = index(of: id), let row = items[index].rows.firstIndex(where: { $0.id == videoID }) else { return false }
        items[index].rows.remove(at: row)
        return true
    }

    /// `offset` means what it does in `onMove`: before the row that is there now, `rows.count` for the end. False when nothing moves.
    mutating func moveRow(_ videoID: String, in id: Playlist.ID, toOffset offset: Int) -> Bool {
        guard let index = index(of: id), let row = items[index].rows.firstIndex(where: { $0.id == videoID }),
              (0...items[index].rows.count).contains(offset), offset != row, offset != row + 1 else { return false }
        let moved = items[index].rows.remove(at: row)
        items[index].rows.insert(moved, at: offset > row ? offset - 1 : offset)
        return true
    }

    /// The first found title in any playlist.
    func title(for videoID: String) -> VideoTitle? {
        items.lazy.flatMap(\.rows).compactMap { $0.id == videoID ? $0.title.found : nil }.first
    }

    func needsTitle(_ videoID: String, in id: Playlist.ID?) -> Bool {
        id.flatMap { self[$0] }?.rows.contains { $0.id == videoID && $0.title == .pending } == true
    }

    func nextLookup(in id: Playlist.ID?) -> PlaylistRow? {
        id.flatMap { self[$0] }?.rows.first { $0.title == .pending }
    }

    /// Applies one answer to the video's row in every playlist.
    mutating func resolve(_ videoID: String, as answer: TitleState) {
        for list in items.indices {
            for row in items[list].rows.indices where items[list].rows[row].id == videoID {
                items[list].rows[row].title = items[list].rows[row].title.receiving(answer)
            }
        }
    }

    private func index(of id: Playlist.ID) -> Int? { items.firstIndex { $0.id == id } }

    private mutating func sort() {
        items.sort {
            switch $0.name.text.localizedStandardCompare($1.name.text) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: $0.name.text < $1.name.text
            }
        }
    }
}
