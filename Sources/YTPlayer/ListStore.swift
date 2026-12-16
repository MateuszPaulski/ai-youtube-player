import Foundation

/// `<Application Support>/<bundle id>/<fileName>` inside the app's container. One read at launch, whole atomic writes. Logs counts only, never titles or paths.
struct ListStore {
    let url: URL

    init?(fileName: String) {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        url = base.appending(path: Bundle.main.bundleIdentifier ?? "YTPlayer", directoryHint: .isDirectory).appending(path: fileName)
    }

    /// Empty on any failure. A file that cannot be read stays where it is until the next save replaces it. Only a regular file is opened, and at most one byte past the cap is read, so a link, a pipe or a growing file cannot outrun the size check.
    func load() -> SavedLists.Restored {
        let empty = SavedLists.Restored(queue: PlayQueue(), history: PlayHistory(), dropped: 0)
        func refuse(_ reason: String) -> SavedLists.Restored {
            Log.event("store unreadable reason=\(reason)")
            return empty
        }
        let values: URLResourceValues
        do {
            values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            Log.event("store none")
            return empty
        } catch {
            return refuse("read")
        }
        guard values.isRegularFile == true, values.isSymbolicLink != true else { return refuse("read") }
        let data: Data
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            data = try handle.read(upToCount: SavedLists.maxBytes + 1) ?? Data()
        } catch {
            return refuse("read")
        }
        guard data.count <= SavedLists.maxBytes else { return refuse("size") }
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
