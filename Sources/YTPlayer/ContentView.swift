import SwiftUI

struct ContentView: View {
    @Environment(PlayerModel.self) private var model

    var body: some View {
        switch model.phase {
        case .playing(let request):
            YouTubePlayerView(request: request, model: model)
        case .input:
            Text("input")
        }
    }
}
