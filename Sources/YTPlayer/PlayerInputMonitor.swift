import AppKit

extension NSView {
    /// True when a click at `point` (window coordinates) lands on this view or inside it; SwiftUI layers above it, such as the controls and the clipboard banner, make it false.
    func receivesClick(at point: NSPoint) -> Bool {
        guard let hit = window?.contentView?.superview?.hitTest(point) else { return false }
        return hit.isDescendant(of: self)
    }
}

/// Window-level mouse and key handling for the player. Presses on the video wait for the first move: a drag moves the window, a plain click is replayed to the page on release, or toggles play/pause when the backend owns the click.
@MainActor
final class PlayerInputMonitor {
    private let session: PlayerSession
    private weak var window: NSWindow?
    private var monitor: Any?
    private var pendingDown: NSEvent?

    init(session: PlayerSession) { self.session = session }

    func install(in window: NSWindow) {
        remove()
        self.window = window
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.swallows(event) ?? false } ? nil : event
        }
        session.inputMonitorInstalled = true
    }

    func remove() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        pendingDown = nil
        session.inputMonitorInstalled = false
    }

    /// True when the monitor consumes `event`.
    private func swallows(_ event: NSEvent) -> Bool {
        guard let window, event.window === window else { return false }
        return event.type == .keyDown ? handleKey(event, in: window) : handleMouse(event, in: window)
    }

    private func handleKey(_ event: NSEvent, in window: NSWindow) -> Bool {
        guard !session.panelOpen else { return false }
        let editing = window.firstResponder is NSText
        switch KeyCommand.decide(keyCode: event.keyCode, modifiers: event.modifierFlags, editingText: editing, isRepeat: event.isARepeat) {
        case .togglePlay: session.togglePlay()
        case .seek(let delta): session.seek(by: delta)
        case .volume(let delta): session.nudgeVolume(by: delta)
        case .ignore: break
        case nil: return false
        }
        return true
    }

    private func handleMouse(_ event: NSEvent, in window: NSWindow) -> Bool {
        guard let backend = session.backend else { return false }
        let content = backend.view
        let fullScreen = window.styleMask.contains(.fullScreen)
        // In full screen only a click the backend owns is ours; everything else goes to the page as before.
        guard !fullScreen || backend.ownsContentClick else { return false }
        // Keeps the window's own resize zones out of reach of the monitor.
        let bounds = content.convert(content.bounds, to: nil).insetBy(dx: 6, dy: 6)
        switch event.type {
        case .leftMouseDown:
            pendingDown = nil
            let point = event.locationInWindow
            let modifierDown = !event.modifierFlags.intersection([.control, .option, .command, .shift]).isEmpty
            guard event.clickCount == 1,
                  DragGesture.decide(down: point, current: point, bounds: bounds, overContent: content.receivesClick(at: point), modifierDown: modifierDown) == .pending
            else { return false }
            pendingDown = event
            return true
        case .leftMouseDragged:
            guard let down = pendingDown else { return false }
            if DragGesture.decide(down: down.locationInWindow, current: event.locationInWindow, bounds: bounds, overContent: true) == .startDrag {
                pendingDown = nil
                if !fullScreen { window.performDrag(with: down) }
            }
            return true
        case .leftMouseUp:
            guard let down = pendingDown else { return false }
            pendingDown = nil
            if backend.ownsContentClick {
                session.togglePlay()
            } else {
                window.sendEvent(down)
                window.sendEvent(event)
            }
            return true
        default:
            return false
        }
    }
}
