import SwiftUI

/// Its own view, so SwiftUI tracks its reads of `playlists` in menus.
struct NewPlaylistItem: View {
    let model: PlayerModel
    var action: (() -> Void)? = nil

    var body: some View {
        Button(model.playlists.isFull ? "New Playlist… (the limit is \(Playlists.limit))" : "New Playlist…") {
            if let action { action() } else { model.askForNewPlaylist() }
        }
        .disabled(model.playlistsOff != nil || model.playlists.isFull)
    }
}
