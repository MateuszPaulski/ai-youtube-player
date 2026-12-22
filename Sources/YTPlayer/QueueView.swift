import SwiftUI

/// The URL field, the queue, History and Playlists: the window's content with nothing playing, a panel over the video otherwise.
struct QueueView: View {
    enum Placement { case window, panel }
    enum ListChoice: CaseIterable { case queue, history, playlists }

    /// The width inside the padding from which the lists sit side by side; each column then keeps about 224 pt.
    static let columnsMinWidth: CGFloat = 696
    static let closeWidth: CGFloat = 20

    @Environment(PlayerModel.self) private var model
    let placement: Placement
    var error: String? = nil
    @State private var text = ""
    @State private var parseError: String?
    @FocusState private var focused: Bool
    @State private var shown = ListChoice.queue

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                TextField("Paste YouTube URL", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onSubmit { submit(queue: false) }
                    .onChange(of: text) {
                        parseError = nil
                        model.clearNotice()
                    }
                Button("Play") { submit(queue: false) }
                    .buttonStyle(.borderedProminent)
                Button("Add to Queue") { submit(queue: true) }
                    .keyboardShortcut(.return, modifiers: .command)
            }
            .frame(maxWidth: 560)
            .padding(.trailing, placement == .panel ? Self.closeWidth + 6 : 0)
            Text(parseError ?? model.notice ?? error ?? " ")
                .font(.caption)
                .foregroundStyle(.red)
            if let file = model.keptPlaylistsFile {
                HStack(spacing: 8) {
                    Text(verbatim: "The playlists file could not be read. It was kept as \(file).")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Dismiss") { model.dismissKeptPlaylistsFile() }.buttonStyle(.borderless)
                }
                .font(.caption)
            }
            if hasRows {
                GeometryReader { proxy in
                    if proxy.size.width >= Self.columnsMinWidth {
                        HStack(alignment: .top, spacing: 12) {
                            column(.queue) { header("Queue") }
                            column(.history) { header("History") }
                            column(.playlists) { header("Playlists") }
                        }
                    } else {
                        column(shown) {
                            Picker("List", selection: $shown) {
                                Text("Queue").tag(ListChoice.queue)
                                Text("History").tag(ListChoice.history)
                                Text("Playlists").tag(ListChoice.playlists)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .fixedSize()
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: hasRows ? .top : .center)
        .overlay(alignment: .topTrailing) {
            if placement == .panel {
                // The hidden field gives the X the URL row's height, so both share a centre line.
                TextField("", text: .constant("")).textFieldStyle(.roundedBorder).hidden().frame(width: Self.closeWidth)
                    .overlay {
                        Button { model.panelOpen = false } label: { Image(systemName: "xmark").frame(width: Self.closeWidth) }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Close")
                            .keyboardShortcut(model.clipboardOffer == nil ? .cancelAction : nil)
                    }
                    .padding(12)
            }
        }
        .background { if placement == .panel { Rectangle().fill(.regularMaterial).ignoresSafeArea() } }
        .contentShape(Rectangle())
        .onAppear { focused = true }
        .onChange(of: model.notice) { if model.notice != nil { parseError = nil } }
        .onChange(of: model.queue.items.isEmpty, initial: true) { showNonEmptyList() }
        .onChange(of: model.history.items.isEmpty) { showNonEmptyList() }
        .onChange(of: model.playlists.items.isEmpty) { showNonEmptyList() }
        .onChange(of: model.playlistsSaveFailed) { showNonEmptyList() }
    }

    /// In the narrow layout, leaves a list that has just run empty for the first one that has rows.
    private func showNonEmptyList() {
        guard !hasRows(shown), let list = ListChoice.allCases.first(where: hasRows) else { return }
        shown = list
    }

    private var hasRows: Bool { ListChoice.allCases.contains(where: hasRows) }

    /// A message that playlists are off or unsaved counts as a row, so that it can be seen.
    private func hasRows(_ list: ListChoice) -> Bool {
        switch list {
        case .queue: !model.queue.items.isEmpty
        case .history: !model.history.items.isEmpty
        case .playlists: !model.playlists.items.isEmpty || model.playlistsSaveFailed || model.playlistsOff == .newer || model.playlistsOff == .unreadable
        }
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func column<Title: View>(_ list: ListChoice, @ViewBuilder title: () -> Title) -> some View {
        if list == .playlists {
            PlaylistsColumn(title: title())
        } else {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    clearButton(list)
                    title()
                }
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if list == .queue {
                            ForEach(model.queue.items) { item in
                                ListRow(request: item.request, title: item.title, played: item.played, current: item.id == model.currentItem,
                                        play: { model.playQueued(item.id) }, remove: { model.removeQueued(item.id) })
                                    .contextMenu { AddToPlaylistMenu(model: model, title: "Add to Playlist", request: item.request) }
                            }
                        } else {
                            ForEach(model.history.items) { item in
                                ListRow(request: item.request, title: item.title, play: { model.play(item.request) })
                                    .contextMenu { AddToPlaylistMenu(model: model, title: "Add to Playlist", request: item.request) }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder
    private func clearButton(_ list: ListChoice) -> some View {
        let name = list == .queue ? "Queue" : "History"
        if (list == .queue ? model.queue.items.count : model.history.items.count) > 0 {
            Button("Clear") { if list == .queue { model.clearQueue() } else { model.clearHistory() } }
                .buttonStyle(.borderless)
                .font(.caption)
                .help("Clear the \(name.lowercased())")
                .accessibilityLabel("Clear \(name)")
        }
    }

    private func submit(queue: Bool) {
        // So that the same notice, set again, still counts as a change and clears this attempt's error.
        model.clearNotice()
        guard let request = YouTubeURL.parse(text) else {
            parseError = "Not a YouTube URL"
            return
        }
        if queue {
            guard model.enqueue(request) else {
                parseError = "The queue is full."
                return
            }
        } else {
            model.play(request)
        }
        text = ""
    }
}

/// A row of the queue, History or a playlist; History rows have no remove button.
struct ListRow: View {
    let request: VideoRequest
    let title: TitleState
    var played = false
    var current = false
    let play: () -> Void
    var remove: (() -> Void)? = nil
    var removeLabel = "Remove from Queue"

    private var found: VideoTitle? { title.found }

    var body: some View {
        let name = found?.title ?? request.id
        HStack(spacing: 6) {
            Button(action: play) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        if current { Image(systemName: "play.fill").font(.caption2) }
                        Text(verbatim: name).lineLimit(1)
                    }
                    if let author = found?.author {
                        Text(verbatim: author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: name))
            .accessibilityHint("Plays now")
            .accessibilityValue(current ? "Playing" : played ? "Played" : "")
            if let remove {
                Button(action: remove) { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(removeLabel)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .opacity(played && !current ? 0.5 : 1)
    }
}
