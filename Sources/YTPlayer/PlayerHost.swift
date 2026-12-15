import AppKit
import SwiftUI

struct PlayerHost: NSViewRepresentable {
    let session: PlayerSession
    let backend: (any PlayerBackend)?

    func makeNSView(context: Context) -> HostView { HostView(session: session) }

    func updateNSView(_ host: HostView, context: Context) { host.show(backend?.view) }

    static func dismantleNSView(_ host: HostView, coordinator: ()) { host.input.remove() }
}

/// Holds the backend's view edge to edge and reports pointer movement over it, whatever view sits under the pointer.
final class HostView: NSView {
    private let session: PlayerSession
    let input: PlayerInputMonitor

    init(session: PlayerSession) {
        self.session = session
        input = PlayerInputMonitor(session: session)
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ content: NSView?) {
        guard subviews.first !== content else { return }
        subviews.forEach { $0.removeFromSuperview() }
        guard let content else { return }
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(content)
    }

    override func viewDidMoveToWindow() {
        if let window { input.install(in: window) } else { input.remove() }
    }

    override func mouseMoved(with event: NSEvent) { session.pointerMoved() }
    override func mouseEntered(with event: NSEvent) { session.pointerMoved() }
}
