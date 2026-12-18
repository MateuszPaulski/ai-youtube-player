import SwiftUI

struct PlayerScreen: View {
    static let roundButtonSize: CGFloat = 28
    static let roundButtonInset: CGFloat = 8
    static let titleLeading = roundButtonInset * 2 + roundButtonSize

    let play: Play
    let kind: PlayerKind
    let model: PlayerModel
    @State private var session = PlayerSession()

    var body: some View {
        ZStack(alignment: .bottom) {
            PlayerHost(session: session, backend: session.backend)
                .ignoresSafeArea()
            if let state = session.backend?.state {
                if state.isLoading {
                    ProgressView().frame(maxHeight: .infinity).allowsHitTesting(false)
                }
                PlayerControls(state: state, session: session, next: hasNext ? { model.playNext() } : nil)
            }
        }
        .overlay(alignment: .topLeading) {
            if let state = session.backend?.state {
                ZStack(alignment: .topLeading) {
                    roundButton("chevron.backward", "Show URL and Queue", state) { model.panelOpen = true }
                    if let title = model.nowPlayingTitle { titleLabel(title, visible: chromeVisible(state)) }
                }
                .ignoresSafeArea(edges: .top)
            }
        }
        .overlay(alignment: .leading) {
            if let state = session.backend?.state, hasPrevious {
                edgeButton("backward.end.fill", "Play Previous", state) { model.playPrevious() }
            }
        }
        .overlay(alignment: .trailing) {
            if let state = session.backend?.state, hasNext {
                edgeButton("forward.end.fill", "Play Next", state) { model.playNext() }
            }
        }
        .task(id: [String(play.serial), kind.rawValue]) {
            session.start(play, kind: kind, model: model)
        }
        .onDisappear { session.tearDown() }
    }

    private var hasNext: Bool { model.queue.next(after: model.currentItem) != nil }

    private var hasPrevious: Bool { model.queue.previous(before: model.currentItem) != nil }

    private func chromeVisible(_ state: PlaybackState) -> Bool {
        ControlsVisibility.isVisible(isPaused: state.isPaused, pointerRecent: session.controlsVisible, dragging: false, smoke: session.smoke)
    }

    private func titleLabel(_ title: VideoTitle, visible: Bool) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: title.title).lineLimit(1).layoutPriority(1)
            if let author = title.author { Text(verbatim: author).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .frame(height: Self.roundButtonSize)
        .background(.ultraThinMaterial, in: Capsule())
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
        .accessibilityHidden(!visible)
        .padding(.leading, Self.titleLeading)
        .padding([.top, .trailing], Self.roundButtonInset)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.2), value: visible)
    }

    private func roundButton(_ icon: String, _ label: String, _ state: PlaybackState, action: @escaping () -> Void) -> some View {
        let visible = chromeVisible(state) && !model.panelOpen
        return Button(action: action) { Image(systemName: icon).frame(width: 20, height: 20) }
            .buttonStyle(.borderless)
            .frame(width: Self.roundButtonSize, height: Self.roundButtonSize)
            .background(.ultraThinMaterial, in: Circle())
            .environment(\.colorScheme, .dark)
            .padding(Self.roundButtonInset)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
            .animation(.easeInOut(duration: 0.2), value: visible)
            .accessibilityLabel(label)
    }

    private func edgeButton(_ icon: String, _ label: String, _ state: PlaybackState, action: @escaping () -> Void) -> some View {
        roundButton(icon, label, state, action: action)
            .frame(maxHeight: .infinity)
            .ignoresSafeArea(edges: .top)
    }
}
