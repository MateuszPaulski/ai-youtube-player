import Foundation

/// `<Application Support>/<bundle id>/<fileName>` inside the app's container. One read at launch, whole atomic writes. Logs counts only, never titles or paths.
struct ListStore {
    let url: URL

    init?(fileName: String) {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        url = base.appending(path: Bundle.main.bundleIdentifier ?? "YTPlayer", directoryHint: .isDirectory).appending(path: fileName)
    }

    /// Empty on any failure. A file that cannot be read stays where it is until the next save replaces it.
    func load() -> SavedLists.Restored {
        let empty = SavedLists.Restored(queue: PlayQueue(), history: PlayHistory(), dropped: 0)
        guard FileManager.default.fileExists(atPath: url.path) else {
            Log.event("store none")
            return empty
        }
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize else {
            Log.event("store unreadable reason=read")
            return empty
        }
        guard size <= SavedLists.maxBytes else {
            Log.event("store unreadable reason=size")
            return empty
        }
        guard let data = try? Data(contentsOf: url) else {
            Log.event("store unreadable reason=read")
            return empty
        }
        switch SavedLists.decode(data) {
        case .success(let restored):
            Log.event("store loaded \(counts(restored.queue, restored.history)) dropped=\(restored.dropped)")
            return restored
        case .failure(let reason):
            Log.event("store unreadable reason=\(reason.rawValue)")
            return empty
        }
    }

    func save(queue: PlayQueue, history: PlayHistory) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try SavedLists.encode(queue: queue, history: history).write(to: url, options: .atomic)
            Log.event("store saved \(counts(queue, history))")
        } catch {
            Log.event("store save failed")
        }
    }

    private func counts(_ queue: PlayQueue, _ history: PlayHistory) -> String {
        "queue=\(queue.items.count) played=\(queue.items.filter(\.played).count) history=\(history.items.count)"
    }
}
