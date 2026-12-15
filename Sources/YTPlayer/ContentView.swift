import SwiftUI

struct ContentView: View {
    @Environment(PlayerModel.self) private var model
    @AppStorage("alwaysOnTop") private var alwaysOnTop = false
    @State private var text = ""
    @State private var parseError: String?
    @FocusState private var focused: Bool

    private var isCompact: Bool {
        if case .playing = model.phase { true } else { false }
    }

    var body: some View {
        Group {
            switch model.phase {
            case .playing(let request):
                ZStack(alignment: .top) {
                    YouTubePlayerView(request: request, model: model)
                    DragStrip().frame(height: 28)
                }
                .ignoresSafeArea()
            case .input(let phaseError):
                VStack(spacing: 6) {
                    TextField("Paste YouTube URL", text: $text)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 360)
                        .focused($focused)
                        .onSubmit(submit)
                        .onChange(of: text) { parseError = nil }
                    Text(parseError ?? phaseError ?? " ")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear { focused = true }
            }
        }
        .background(WindowAccessor(compact: isCompact, alwaysOnTop: alwaysOnTop))
    }

    private func submit() {
        guard let request = YouTubeURL.parse(text) else {
            parseError = "Not a YouTube URL"
            return
        }
        model.phase = .playing(request)
    }
}

struct WindowAccessor: NSViewRepresentable {
    let compact: Bool
    let alwaysOnTop: Bool

    final class Coordinator { var wasCompact: Bool? }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let coordinator = context.coordinator
        // The view has no window yet on the first pass, so apply on the next main-queue turn.
        Task { @MainActor [compact, alwaysOnTop] in
            guard let window = view.window else { return }
            window.styleMask.formUnion([.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView])
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.level = alwaysOnTop ? .floating : .normal
            for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(button)?.isHidden = compact
            }
            if compact {
                window.contentAspectRatio = NSSize(width: 16, height: 9)
                window.contentMinSize = NSSize(width: 356, height: 200)
                if coordinator.wasCompact != true {
                    let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
                    let width = window.contentRect(forFrameRect: window.frame).width
                    window.setContentSize(NSSize(width: width, height: width * 9 / 16))
                    window.setFrameTopLeftPoint(topLeft)
                }
            } else {
                window.contentResizeIncrements = NSSize(width: 1, height: 1)
            }
            coordinator.wasCompact = compact
        }
    }
}

struct DragStrip: NSViewRepresentable {
    func makeNSView(context: Context) -> DragStripView { DragStripView() }
    func updateNSView(_ view: DragStripView, context: Context) {}
}

final class DragStripView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { window?.zoom(nil) } else { window?.performDrag(with: event) }
    }
}
