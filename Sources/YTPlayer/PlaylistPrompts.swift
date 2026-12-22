import AppKit

/// Links can change playlists while an alert is open, so what it showed is checked again when it closes.
extension PlayerModel {
    func askForNewPlaylist(adding request: VideoRequest? = nil) {
        askForName(title: "New Playlist", confirm: "Create", text: "") { createPlaylist($0, adding: request) != nil }
    }

    func askToRename(_ playlist: Playlist) {
        askForName(title: "Rename Playlist", confirm: "Rename", text: playlist.name.text) { renamePlaylist(playlist.id, to: $0) }
    }

    func askToDelete(_ playlist: Playlist) {
        let alert = NSAlert()
        alert.messageText = "Delete “\(playlist.name.text)”?"
        alert.informativeText = "The playlist and its \(playlist.countText) will be deleted. This cannot be undone."
        let delete = alert.addButton(withTitle: "Delete")
        delete.hasDestructiveAction = true
        delete.keyEquivalent = ""
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn, let current = playlists[playlist.id], current.name == playlist.name else { return }
        guard current.rows.count == playlist.rows.count else { return askToDelete(current) }
        deletePlaylist(playlist.id)
    }

    /// Asks again, keeping the typed text, while `apply` refuses the name for a reason the user can fix.
    private func askForName(title: String, confirm: String, text: String, apply: (PlaylistName) -> Bool) {
        var text = text
        var reason = ""
        while true {
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = reason
            alert.addButton(withTitle: confirm)
            alert.addButton(withTitle: "Cancel")
            let field = NSTextField(string: text)
            field.frame.size.width = 260
            alert.accessoryView = field
            alert.layout()
            alert.window.initialFirstResponder = field
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            text = field.stringValue
            if let name = PlaylistName(text) {
                if apply(name) { return }
                guard let taken = playlists.named(name) else { return }
                reason = "You already have a playlist named “\(taken.name.text)”."
            } else {
                reason = "Enter a name with at least one visible character."
            }
        }
    }
}
