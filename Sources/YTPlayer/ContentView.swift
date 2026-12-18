import SwiftUI

struct ContentView: View {
    @Environment(PlayerModel.self) private var model
    @AppStorage("alwaysOnTop") private var alwaysOnTop = false
    @AppStorage("watchClipboard") private var watchClipboard = true
    @AppStorage("player") private var playerRaw = PlayerKind.embed.rawValue

    private var kind: PlayerKind { model.playerKind(stored: playerRaw) }

    private var layout: PlayerLayout? {
        if case .playing = model.phase { kind.layout } else { nil }
    }

    var body: some View {
        Group {
            switch model.phase {
            case .playing(let play):
                PlayerScreen(play: play, kind: kind, model: model)
                    .overlay { if model.panelOpen { QueueView(placement: .panel).ignoresSafeArea(edges: .top) } }
            case .input(let error):
                QueueView(placement: .window, error: error)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if queueShowing, model.clipboardOffer != nil { banner }
        }
        .overlay(alignment: .top) {
            if !queueShowing, model.clipboardOffer != nil { banner }
        }
        .background(WindowAccessor(model: model, layout: layout, alwaysOnTop: UpdaterRules.windowFloats(alwaysOnTop: alwaysOnTop, sparkleWindowShown: model.sparkleWindowShown)))
        .fullScreenEnabled()
        .onChange(of: watchClipboard, initial: true) { _, on in model.setClipboardWatching(on) }
    }

    /// The banner moves to the bottom, under the list, while the queue view's buttons are at the top.
    private var queueShowing: Bool {
        if case .playing = model.phase { model.panelOpen } else { true }
    }

    private var banner: some View {
        HStack {
            Text("Copied video").lineLimit(1).layoutPriority(-1)
            Button("Play") { model.acceptOffer() }
            Button("Add to Queue") { model.queueOffer() }
            Button("Dismiss") { model.dismissOffer(reason: "button") }.keyboardShortcut(.cancelAction)
        }
        .padding(8)
        .background(.regularMaterial, in: Capsule())
        .padding(queueShowing ? .bottom : .top, 8)
    }
}

private extension View {
    /// SwiftUI takes full screen away from a window above the normal level (Always on Top) and rewrites `collectionBehavior` on every update, so only its own modifier can keep it.
    @ViewBuilder func fullScreenEnabled() -> some View {
        if #available(macOS 15.0, *) { windowFullScreenBehavior(.enabled) } else { self }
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
