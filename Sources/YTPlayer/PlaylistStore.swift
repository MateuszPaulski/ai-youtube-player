import Foundation

enum PlaylistsOff: Equatable {
    case newer, unreadable, smoke

    /// Nil in a smoke run, which shows nothing about it.
    var message: String? {
        switch self {
        case .newer: "Your playlists were saved by a newer version of the app. Update the app to use them."
        case .unreadable: "Your playlists could not be read. The file was left as it is."
        case .smoke: nil
        }
    }
}

/// `playlists.json`. A store exists only once `open` has read the file, found none or moved it aside, so nothing can save over one that is being kept.
struct PlaylistStore {
    enum Opened { case ready(PlaylistStore, Playlists, keptAs: String?), off(PlaylistsOff) }

    private let url: URL

    private init(url: URL) { self.url = url }

    static func open(_ url: URL, now: Date = .now) -> Opened {
        let store = PlaylistStore(url: url)
        let data: Data?
        do {
            data = try AppFiles.read(url, maxBytes: SavedPlaylists.maxBytes)
        } catch {
            return error == .size ? store.setAside(error.rawValue, now: now) : off(error.rawValue, .unreadable)
        }
        guard let data else {
            Log.event("playlists none")
            return .ready(store, Playlists(), keptAs: nil)
        }
        switch SavedPlaylists.decode(data) {
        case .success(let restored):
            Log.event("playlists loaded \(counts(restored.playlists)) dropped=\(restored.dropped)")
            return .ready(store, restored.playlists, keptAs: nil)
        case .failure(.version):
            return off("version", .newer)
        case .failure(let reason):
            return store.setAside(reason.rawValue, now: now)
        }
    }

    /// False when nothing was written.
    func save(_ playlists: Playlists) -> Bool {
        do {
            let data = try SavedPlaylists.encode(playlists)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            Log.event("playlists saved \(Self.counts(playlists))")
            return true
        } catch {
            Log.event("playlists save failed")
            return false
        }
    }

    /// Renames the file, never over another one, and starts empty.
    private func setAside(_ reason: String, now: Date) -> Opened {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = "\(url.deletingPathExtension().lastPathComponent)-unreadable-\(formatter.string(from: now)).json"
        do {
            try FileManager.default.moveItem(at: url, to: url.deletingLastPathComponent().appending(path: name))
        } catch {
            return Self.off(reason, .unreadable)
        }
        Log.event("playlists unreadable reason=\(reason) kept=yes")
        return .ready(self, Playlists(), keptAs: name)
    }

    private static func off(_ reason: String, _ why: PlaylistsOff) -> Opened {
        Log.event("playlists unreadable reason=\(reason) kept=no")
        return .off(why)
    }

    private static func counts(_ playlists: Playlists) -> String {
        "count=\(playlists.items.count) rows=\(playlists.rowCount)"
    }
}
