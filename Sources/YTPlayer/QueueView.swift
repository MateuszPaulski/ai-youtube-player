import SwiftUI

/// The URL field and the queue: the window's content with nothing playing, a panel over the video otherwise.
struct QueueView: View {
    enum Placement { case window, panel }

    @Environment(PlayerModel.self) private var model
    let placement: Placement
    var error: String? = nil
    @State private var text = ""
    @State private var parseError: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if placement == .panel {
                    Button { model.panelOpen = false } label: { Image(systemName: "chevron.backward").frame(width: 20) }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Back to Video")
                        .keyboardShortcut(model.clipboardOffer == nil ? .cancelAction : nil)
                }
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
            Text(parseError ?? error ?? " ")
                .font(.caption)
                .foregroundStyle(.red)
            if !model.queue.items.isEmpty {
                Button("Clear") { model.clearQueue() }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .help("Clear the queue")
                    .accessibilityLabel("Clear Queue")
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(model.queue.items) { QueueRow(item: $0) }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: model.queue.items.isEmpty ? .center : .top)
        .background { if placement == .panel { Rectangle().fill(.regularMaterial).ignoresSafeArea() } }
        .contentShape(Rectangle())
        .onAppear { focused = true }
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

struct QueueRow: View {
    @Environment(PlayerModel.self) private var model
    let item: QueueItem

    private var found: VideoTitle? {
        if case .found(let title) = item.title { title } else { nil }
    }

    private var current: Bool { item.id == model.currentItem }

    var body: some View {
        let name = found?.title ?? item.request.id
        HStack(spacing: 6) {
            Button { model.playQueued(item.id) } label: {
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
            .accessibilityValue(current ? "Playing" : item.played ? "Played" : "")
            Button { model.removeQueued(item.id) } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove from Queue")
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .opacity(item.played && !current ? 0.5 : 1)
    }
}
