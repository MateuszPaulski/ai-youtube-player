import AppKit
import UniformTypeIdentifiers

/// Links can change playlists while a panel is open, so both directions work on what is there when it closes.
extension PlayerModel {
    func askToImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        switch parseImport(url) {
        case .success(let parsed):
            let report = importPlaylists(parsed)
            tell(report.title, importDetails(report))
        case .failure(let refusal):
            Log.event("import refused reason=\(refusal.rawValue)")
            tell("The file could not be imported", refusal.message)
        }
    }

    /// Nil means every playlist there is when the panel closes.
    func askToExport(_ playlist: Playlist?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = playlist.map { PlaylistText.fileName(for: $0.name) } ?? PlaylistText.allFileName
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let current = playlists.items.filter { playlist == nil || $0.id == playlist?.id }
        do {
            try PlaylistText.export(current).write(to: url, atomically: true, encoding: .utf8)
            Log.event("export playlists=\(current.count) rows=\(current.reduce(0) { $0 + $1.rows.count })")
        } catch {
            Log.event("export failed")
            tell("The playlists could not be exported", "The file could not be written.")
        }
    }

    private func parseImport(_ url: URL) -> Result<PlaylistText.Parsed, PlaylistText.Refusal> {
        let data: Data?
        do {
            data = try AppFiles.read(url, maxBytes: PlaylistText.maxBytes)
        } catch {
            return .failure(error == .size ? .size : .read)
        }
        guard let data else { return .failure(.read) }
        return PlaylistText.parse(data, fileName: url.lastPathComponent)
    }

    private func tell(_ message: String, _ details: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = details
        NSApp.activate()
        alert.runModal()
    }
}
