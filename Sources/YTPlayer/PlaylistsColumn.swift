import SwiftUI

/// The third list: every playlist, or the rows of the open one.
struct PlaylistsColumn<Title: View>: View {
    @Environment(PlayerModel.self) private var model
    let title: Title

    private var open: Playlist? { model.openPlaylist.flatMap { model.playlists[$0] } }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch model.playlistsOff {
            case .newer: off("Your playlists were saved by a newer version of the app. Update the app to use them.")
            case .unreadable: off("Your playlists could not be read. The file was left as it is.")
            case .smoke, nil:
                if let open { rows(of: open) } else { list }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func off(_ message: String) -> some View {
        title
        note(message)
    }

    @ViewBuilder
    private var list: some View {
        HStack(spacing: 8) {
            NewPlaylistItem(model: model)
                .buttonStyle(.borderless)
                .font(.caption)
            title
        }
        saveWarning
        ScrollView {
            LazyVStack(spacing: 2) {
                if model.playlists.items.isEmpty { note("No playlists yet.") }
                ForEach(model.playlists.items) { playlist in
                    Button { model.openPlaylist = playlist.id } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: playlist.name.text).lineLimit(1)
                            Text(verbatim: playlist.countText).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                        .padding(.horizontal, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Rename…") { model.askToRename(playlist) }
                        Button("Export…") { model.askToExport([playlist], fileName: PlaylistText.fileName(for: playlist.name)) }
                        Button("Delete…") { model.askToDelete(playlist) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func rows(of playlist: Playlist) -> some View {
        title
        HStack(spacing: 8) {
            Button { model.openPlaylist = nil } label: { Image(systemName: "chevron.backward") }
                .accessibilityLabel("All Playlists")
            Text(verbatim: playlist.name.text)
                .fontWeight(.semibold)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Queue all") { model.queuePlaylist(playlist.id) }
            Button("Play all") { model.playPlaylist(playlist.id) }
        }
        .buttonStyle(.borderless)
        .font(.caption)
        saveWarning
        if playlist.rows.isEmpty {
            note("No videos yet.")
        } else {
            // A `List`, unlike the other columns, because only it can reorder by dragging.
            List {
                ForEach(playlist.rows) { row in
                    HStack(spacing: 0) {
                        // A button takes the mouse-down that starts a drag, so the row needs a part that is not one.
                        Image(systemName: "line.3.horizontal")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        ListRow(request: row.request, title: row.title, play: { model.play(row.request) },
                                remove: { model.removeFromPlaylist(row.id, playlist.id) }, removeLabel: "Remove from Playlist")
                    }
                    .padding(.vertical, 1)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                }
                .onMove { source, destination in
                    guard let from = source.first else { return }
                    model.movePlaylistRow(playlist.rows[from].id, in: playlist.id, toOffset: destination)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            // A plain `List` insets its rows by about this much; the other columns do not.
            .padding(.horizontal, -8)
        }
    }

    @ViewBuilder
    private var saveWarning: some View {
        if model.playlistsSaveFailed {
            Text("Playlists could not be saved. The app tries again when you change one and when it quits.")
                .font(.caption)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 6)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).padding(.vertical, 4).padding(.horizontal, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
