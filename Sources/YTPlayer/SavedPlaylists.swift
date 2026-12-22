import Foundation

/// The playlists as kept on disk. The file is input, checked row by row as `SavedLists` checks its own.
enum SavedPlaylists {
    static let version = 1
    static let maxBytes = 16 << 20
    /// Far below one oEmbed reply, so full playlists stay under `maxBytes`; a test builds that case.
    static let maxTitleBytes = 1024

    struct List: Codable { var name: String; var rows: [SavedLists.Row] }
    struct File: Codable { var version: Int; var playlists: [List] }
    struct Restored: Equatable { var playlists: Playlists; var dropped: Int }
    enum Unreadable: String, Error { case json, version, limits }

    private struct Header: Decodable { let version: Int }

    static func encode(_ playlists: Playlists) throws -> Data {
        let lists = playlists.items.map { list in
            List(name: list.name.text, rows: list.rows.map { SavedLists.row($0.request, storable($0.title)) })
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(File(version: version, playlists: lists))
    }

    static func decode(_ data: Data) -> Result<Restored, Unreadable> {
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data) else { return .failure(.json) }
        guard header.version <= version else { return .failure(.version) }
        guard header.version == version, let file = try? decoder.decode(File.self, from: data) else { return .failure(.json) }
        // Rows are counted before bad ones are dropped.
        guard file.playlists.count <= Playlists.limit, file.playlists.allSatisfy({ $0.rows.count <= Playlist.rowLimit }) else { return .failure(.limits) }

        var lists: [(name: PlaylistName, rows: [PlaylistRow])] = []
        for list in file.playlists {
            guard let name = PlaylistName(list.name) else { return .failure(.limits) }
            let rows = list.rows.compactMap { SavedLists.check($0, maxTitleBytes: maxTitleBytes) }
            lists.append((name, rows.map { PlaylistRow(request: $0.request, title: $0.title) }))
        }
        guard let playlists = Playlists(restoring: lists) else { return .failure(.limits) }

        let dropped = file.playlists.reduce(0) { $0 + $1.rows.count } - playlists.rowCount
        return .success(Restored(playlists: playlists, dropped: dropped))
    }

    /// A title too big to keep is saved as pending, so it is looked up again.
    private static func storable(_ title: TitleState) -> TitleState {
        guard let found = title.found, found.title.utf8.count + (found.author?.utf8.count ?? 0) > maxTitleBytes else { return title }
        return .pending
    }
}
