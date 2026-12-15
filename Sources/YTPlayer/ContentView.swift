import SwiftUI

struct ContentView: View {
    @Environment(PlayerModel.self) private var model
    @AppStorage("alwaysOnTop") private var alwaysOnTop = false
    @AppStorage("watchClipboard") private var watchClipboard = true
    @State private var text = ""
    @State private var parseError: String?
    @FocusState private var focused: Bool

    @AppStorage("player") private var playerRaw = PlayerKind.embed.rawValue

    private var kind: PlayerKind { model.playerKind(stored: playerRaw) }

    private var layout: PlayerLayout? {
        if case .playing = model.phase { kind.layout } else { nil }
    }

    var body: some View {
        Group {
            switch model.phase {
            case .playing(let request):
                PlayerScreen(request: request, kind: kind, model: model)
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
        .overlay(alignment: .top) {
            if model.clipboardOffer != nil { banner }
        }
        .background(WindowAccessor(model: model, layout: layout, alwaysOnTop: alwaysOnTop))
        .onChange(of: watchClipboard, initial: true) { _, on in model.setClipboardWatching(on) }
    }

    private var banner: some View {
        HStack {
            Text("Play copied video?")
            Button("Play") { model.acceptOffer() }
            Button("Dismiss") { model.dismissOffer(reason: "button") }.keyboardShortcut(.cancelAction)
        }
        .padding(8)
        .background(.regularMaterial, in: Capsule())
        .padding(.top, 8)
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
    let model: PlayerModel
    let layout: PlayerLayout?
    let alwaysOnTop: Bool

    func makeNSView(context: Context) -> ChromeView {
        let view = ChromeView()
        view.model = model
        return view
    }

    func updateNSView(_ view: ChromeView, context: Context) {
        view.layout = layout
        view.alwaysOnTop = alwaysOnTop
        view.apply()
    }
}

/// Applies the window chrome; `viewDidMoveToWindow` covers the first pass, when the window isn't there yet.
final class ChromeView: NSView {
    var model: PlayerModel?
    var layout: PlayerLayout?
    var alwaysOnTop = false
    private var wasCompact = false
    private var needsFit = false

    override func viewDidMoveToWindow() {
        model?.window = window
        NotificationCenter.default.addObserver(self, selector: #selector(fitIfNeeded), name: NSWindow.didExitFullScreenNotification, object: window)
        apply()
    }

    func apply() {
        guard let window else { return }
        window.styleMask.formUnion([.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView])
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.level = alwaysOnTop ? .floating : .normal
        if model?.smokeTest == true {
            // Transparent but still on screen, so WebKit keeps treating the page as visible.
            window.alphaValue = 0
            window.ignoresMouseEvents = true
        }
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(button)?.isHidden = layout != nil
        }
        if layout == .video {
            window.contentAspectRatio = NSSize(width: 16, height: 9)
            window.contentMinSize = NSSize(width: 356, height: 200)
            if !wasCompact {
                needsFit = true
                // SwiftUI applies its own window frame after this pass, so fit on the next main-queue turn.
                Task { @MainActor [weak self] in self?.fitIfNeeded() }
            }
        } else {
            needsFit = false
            window.contentResizeIncrements = NSSize(width: 1, height: 1)
        }
        wasCompact = layout != nil
    }

    /// Keeps the width and the top-left corner where they fit; otherwise shrinks and moves the window onto the screen so the player controls stay reachable.
    @objc private func fitIfNeeded() {
        guard needsFit, let window, !window.styleMask.contains(.fullScreen) else { return }
        needsFit = false
        var size = NSSize(width: window.frame.width, height: window.frame.width * 9 / 16)
        let visible = window.screen?.visibleFrame
        if let visible {
            let scale = min(1, visible.width / size.width, visible.height / size.height)
            size = NSSize(width: size.width * scale, height: size.height * scale)
        }
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        if let visible {
            frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        }
        window.setFrame(frame, display: true)
    }
}
