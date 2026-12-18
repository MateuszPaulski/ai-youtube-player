import SwiftUI

struct PlayerScreen: View {
    static let backButtonSize: CGFloat = 28
    static let backButtonInset: CGFloat = 8
    static let titleLeading = backButtonInset * 2 + backButtonSize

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
                PlayerControls(state: state, session: session, next: model.queue.next(after: model.currentItem) == nil ? nil : { model.playNext() })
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
            if let state = session.backend?.state, model.queue.previous(before: model.currentItem) != nil {
                roundButton("backward.end.fill", "Play Previous", state) { model.playPrevious() }
                    .frame(maxHeight: .infinity)
                    .ignoresSafeArea(edges: .top)
            }
        }
        .overlay(alignment: .trailing) {
            if let state = session.backend?.state, model.queue.next(after: model.currentItem) != nil {
                roundButton("forward.end.fill", "Play Next", state) { model.playNext() }
                    .frame(maxHeight: .infinity)
                    .ignoresSafeArea(edges: .top)
            }
        }
        .task(id: [String(play.serial), kind.rawValue]) {
            session.start(play, kind: kind, model: model)
        }
        .onDisappear { session.tearDown() }
    }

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
        .frame(height: Self.backButtonSize)
        .background(.ultraThinMaterial, in: Capsule())
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
        .accessibilityHidden(!visible)
        .padding(.leading, Self.titleLeading)
        .padding([.top, .trailing], Self.backButtonInset)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.2), value: visible)
    }

    private func roundButton(_ icon: String, _ label: String, _ state: PlaybackState, action: @escaping () -> Void) -> some View {
        let visible = chromeVisible(state) && !model.panelOpen
        return Button(action: action) { Image(systemName: icon).frame(width: 20, height: 20) }
            .buttonStyle(.borderless)
            .frame(width: Self.backButtonSize, height: Self.backButtonSize)
            .background(.ultraThinMaterial, in: Circle())
            .environment(\.colorScheme, .dark)
            .padding(Self.backButtonInset)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
            .animation(.easeInOut(duration: 0.2), value: visible)
            .accessibilityLabel(label)
    }
}
