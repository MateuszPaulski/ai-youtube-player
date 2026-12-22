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

struct AddToPlaylistMenu: View {
    let model: PlayerModel
    let title: String
    let request: VideoRequest?

    var body: some View {
        if let request, model.playlistsOff == nil {
            Menu(title) {
                ForEach(model.playlists.items) { playlist in
                    let holds = playlist.contains(request.id)
                    Toggle(isOn: Binding(get: { holds }, set: { _ in model.addToPlaylist(request, playlist.id) })) {
                        Text(verbatim: playlist.name.text)
                    }
                    .disabled(playlist.isFull && !holds)
                }
                if !model.playlists.items.isEmpty { Divider() }
                NewPlaylistItem(model: model) { model.askForNewPlaylist(adding: request) }
            }
        } else {
            // A disabled `Menu` in the menu bar greys its items but not its own title.
            Button(title) {}.disabled(true)
        }
    }
}

/// Its own view, so SwiftUI tracks its read of `phase` in menus.
struct AddPlayingVideoMenu: View {
    let model: PlayerModel

    var body: some View {
        AddToPlaylistMenu(model: model, title: "Add Playing Video to Playlist", request: model.playingRequest)
    }
}

/// Its own view, so SwiftUI tracks its reads of `playlists` in menus.
struct PlaylistFileItems: View {
    let model: PlayerModel

    var body: some View {
        Button("Import Playlists…") { model.askToImport() }
            .disabled(model.playlistsOff != nil)
        if model.playlists.items.isEmpty {
            // A disabled `Menu` in the menu bar greys its items but not its own title.
            Button("Export Playlist") {}.disabled(true)
        } else {
            Menu("Export Playlist") {
                ForEach(model.playlists.items) { playlist in
                    Button { model.askToExport([playlist], fileName: PlaylistText.fileName(for: playlist.name)) } label: {
                        Text(verbatim: playlist.name.text)
                    }
                }
            }
        }
        Button("Export All Playlists…") { model.askToExport(model.playlists.items, fileName: PlaylistText.allFileName) }
            .disabled(model.playlists.items.isEmpty)
    }
}
