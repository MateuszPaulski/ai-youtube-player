import SwiftUI

/// The URL field, the queue and History: the window's content with nothing playing, a panel over the video otherwise.
struct QueueView: View {
    enum Placement { case window, panel }
    enum ListChoice { case queue, history }

    /// The width inside the padding from which the lists sit side by side; each column then keeps about 224 pt.
    static let twoColumnMinWidth: CGFloat = 460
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
                    .onChange(of: text) { parseError = nil }
                Button("Play") { submit(queue: false) }
                    .buttonStyle(.borderedProminent)
                Button("Add to Queue") { submit(queue: true) }
                    .keyboardShortcut(.return, modifiers: .command)
            }
            .frame(maxWidth: 560)
            .padding(.trailing, placement == .panel ? Self.closeWidth + 6 : 0)
            Text(parseError ?? error ?? " ")
                .font(.caption)
                .foregroundStyle(.red)
            if hasRows {
                GeometryReader { proxy in
                    if proxy.size.width >= Self.twoColumnMinWidth {
                        HStack(alignment: .top, spacing: 12) {
                            column(.queue) { header("Queue") }
                            column(.history) { header("History") }
                        }
                    } else {
                        column(shown) {
                            Picker("List", selection: $shown) {
                                Text("Queue").tag(ListChoice.queue)
                                Text("History").tag(ListChoice.history)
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
        .onChange(of: model.queue.items.isEmpty, initial: true) { showNonEmptyList() }
        .onChange(of: model.history.items.isEmpty) { showNonEmptyList() }
    }

    /// In the narrow layout, leaves a list that has just run empty for the other one if that has rows.
    private func showNonEmptyList() {
        if shown == .queue, model.queue.items.isEmpty, !model.history.items.isEmpty { shown = .history }
        if shown == .history, model.history.items.isEmpty, !model.queue.items.isEmpty { shown = .queue }
    }

    private var hasRows: Bool { !model.queue.items.isEmpty || !model.history.items.isEmpty }

    private func header(_ title: String) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
    }

    private func column<Title: View>(_ list: ListChoice, @ViewBuilder title: () -> Title) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                clearButton(list)
                title()
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    switch list {
                    case .queue:
                        ForEach(model.queue.items) { item in
                            ListRow(request: item.request, title: item.title, played: item.played, current: item.id == model.currentItem,
                                    play: { model.playQueued(item.id) }, remove: { model.removeQueued(item.id) })
                        }
                    case .history:
                        ForEach(model.history.items) { item in
                            ListRow(request: item.request, title: item.title, play: { model.play(item.request) })
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

/// A row of the queue or of History; History rows have no remove button.
struct ListRow: View {
    let request: VideoRequest
    let title: TitleState
    var played = false
    var current = false
    let play: () -> Void
    var remove: (() -> Void)? = nil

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
                    .accessibilityLabel("Remove from Queue")
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .opacity(played && !current ? 0.5 : 1)
    }
}
