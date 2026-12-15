import SwiftUI

struct PlayerScreen: View {
    let request: VideoRequest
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
        .task(id: [request.id, String(request.start), kind.rawValue]) {
            session.start(request, kind: kind, model: model)
        }
        .onDisappear { session.tearDown() }
    }
}
