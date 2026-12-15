import AppKit

enum ClipboardOffer {
    private static let maxBytes = 2048

    static func decide(previousCount: Int, count: Int, text: String?, playingID: String?) -> VideoRequest? {
        guard count != previousCount, let text, text.utf8.count <= maxBytes,
              let request = YouTubeURL.parseURL(text), request.id != playingID else { return nil }
        return request
    }
}

/// Polls the pasteboard's change count, which is free, and reads its text only after a change.
@MainActor
final class ClipboardWatcher {
    var changeCount: () -> Int = { NSPasteboard.general.changeCount }
    var readLink: () async -> String? = { await ClipboardWatcher.readLink() }
    var playingID: () -> String? = { nil }
    var onOffer: (VideoRequest) -> Void = { _ in }

    private(set) var isWatching = false
    private var enabled: Bool?
    private var timer: Timer? { didSet { isWatching = timer != nil } }
    private var lastCount = 0
    private var isChecking = false

    /// The first call always logs, so a launch with the watch off leaves a line too.
    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        timer?.invalidate()
        timer = nil
        if on {
            lastCount = changeCount()
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.poll() }
            }
        }
        Log.event("clipboard watch=\(on ? "on" : "off")")
    }

    func poll() {
        guard isWatching, !isChecking else { return }
        let count = changeCount()
        guard count != lastCount else { return }
        isChecking = true
        Task { [weak self] in
            guard let self else { return }
            let text = await readLink()
            isChecking = false
            // A later change, or the watch being switched off meanwhile, is for the next poll to handle.
            guard isWatching, changeCount() == count else { return }
            let previous = lastCount
            lastCount = count
            if let request = ClipboardOffer.decide(previousCount: previous, count: count, text: text, playingID: playingID()) {
                onOffer(request)
            }
        }
    }

    static func readLink() async -> String? {
        let pasteboard = NSPasteboard.general
        if #available(macOS 15.4, *) {
            let count = pasteboard.changeCount
            guard await probableWebURL(), pasteboard.changeCount == count else { return nil }
        }
        return pasteboard.string(forType: .string)
    }

    /// Detection looks at the first item without reading it, so it raises no paste alert.
    @available(macOS 15.4, *)
    nonisolated static func probableWebURL() async -> Bool {
        let pattern = \NSPasteboard.DetectedValues.probableWebURL
        guard let found = try? await NSPasteboard.general.detectedPatterns(for: [pattern]) else { return false }
        return found.contains(pattern)
    }
}
