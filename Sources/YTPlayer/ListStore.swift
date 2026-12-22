import Foundation

/// `<Application Support>/<bundle id>/<fileName>` inside the app's container. One read at launch, whole atomic writes. Logs counts only, never titles or paths.
struct ListStore {
    let url: URL

    init?(fileName: String) {
        guard let url = AppFiles.url(fileName: fileName) else { return nil }
        self.url = url
    }

    /// Empty on any failure. A file that cannot be read stays where it is until the next save replaces it.
    func load() -> SavedLists.Restored {
        let empty = SavedLists.Restored(queue: PlayQueue(), history: PlayHistory(), dropped: 0)
        func refuse(_ reason: String) -> SavedLists.Restored {
            Log.event("store unreadable reason=\(reason)")
            return empty
        }
        let found: Data?
        do {
            found = try AppFiles.read(url, maxBytes: SavedLists.maxBytes)
        } catch {
            return refuse(error.rawValue)
        }
        guard let data = found else {
            Log.event("store none")
            return empty
        }
        switch SavedLists.decode(data) {
        case .success(let restored):
            Log.event("store loaded \(counts(restored.queue, restored.history)) dropped=\(restored.dropped)")
            return restored
        case .failure(let reason):
            return refuse(reason.rawValue)
        }
    }

    /// False when nothing was written; the caller keeps the change unsaved.
    func save(queue: PlayQueue, history: PlayHistory) -> Bool {
        do {
            let data = try SavedLists.encode(queue: queue, history: history)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            Log.event("store saved \(counts(queue, history))")
            return true
        } catch {
            Log.event("store save failed")
            return false
        }
    }

    private func counts(_ queue: PlayQueue, _ history: PlayHistory) -> String {
        "queue=\(queue.items.count) played=\(queue.items.filter(\.played).count) history=\(history.items.count)"
    }
}
