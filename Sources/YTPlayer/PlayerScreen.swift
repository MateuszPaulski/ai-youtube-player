import SwiftUI

struct PlayerScreen: View {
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
                PlayerControls(state: state, session: session)
            }
        }
        .task(id: [String(play.serial), kind.rawValue]) {
            session.start(play, kind: kind, model: model)
        }
        .onDisappear { session.tearDown() }
    }
}
