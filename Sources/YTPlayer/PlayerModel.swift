import AppKit
import Observation

@MainActor @Observable
final class PlayerModel {
    enum Phase: Equatable {
        case input(error: String?)
        case playing(VideoRequest)
    }

    /// `-smokeTest YES` runs invisibly and muted; read before the model exists so the app delegate can act on it.
    nonisolated static var smokeTestRequested: Bool {
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        return (arguments["smokeTest"] as? String).map { NSString(string: $0).boolValue } ?? false
    }

    /// Only a typed URL reaches `.playing` while an offer may be showing; `didSet` clears the offer for that video.
    var phase: Phase = .input(error: nil) {
        didSet {
            if case .playing(let request) = phase, request.id == clipboardOffer?.id { dismissOffer(reason: "playing") }
        }
    }
    var clipboardOffer: VideoRequest?
    let smokeTest: Bool
    private let argumentPlayer: String?
    @ObservationIgnored weak var window: NSWindow?
    let clipboard = ClipboardWatcher()
    @ObservationIgnored private var offerTimeout: Task<Void, Never>?

    /// Read from the argument domain only, so a stored default can't change a normal launch: `-url <string> -smokeTest YES`.
    init() {
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        smokeTest = Self.smokeTestRequested
        argumentPlayer = arguments["player"] as? String
        clipboard.playingID = { [weak self] in
            guard let self, case .playing(let request) = phase else { return nil }
            return request.id
        }
        clipboard.onOffer = { [weak self] in self?.offer($0) }
        if smokeTest, let argumentPlayer, PlayerKind.parse(argumentPlayer) == nil {
            fail("-player must be one of: \(PlayerKind.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        if let url = arguments["url"] as? String, let request = YouTubeURL.parse(url) {
            phase = .playing(request)
        } else if smokeTest {
            fail("-smokeTest needs a valid -url.")
        }
    }

    /// A smoke run plays what `-player` says (the embed without it), never the choice stored by the menu.
    func playerKind(stored: String) -> PlayerKind { PlayerKind.resolve(smokeTest ? argumentPlayer : stored) }

    /// Back to the URL field, with the window in front and ready for typing even if another app was active.
    func showURLField() {
        phase = .input(error: nil)
        NSApp.activate()
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    func setClipboardWatching(_ on: Bool) {
        clipboard.setEnabled(on && !smokeTest)
        if !on { dismissOffer(reason: "off") }
    }

    private func offer(_ request: VideoRequest) {
        guard request != clipboardOffer else { return }
        Log.event("clipboard offer")
        let wasShowing = clipboardOffer != nil
        clipboardOffer = request
        offerTimeout?.cancel()
        offerTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            self?.dismissOffer(reason: "timeout")
        }
        // Raises the window without activating the app, so typing elsewhere is not interrupted.
        if !wasShowing, let window, !window.isMiniaturized { window.orderFrontRegardless() }
    }

    func acceptOffer() {
        guard let request = clipboardOffer else { return }
        Log.event("clipboard play id=\(request.id)")
        clearOffer()
        phase = .playing(request)
    }

    func dismissOffer(reason: String) {
        guard clipboardOffer != nil else { return }
        Log.event("clipboard dismiss reason=\(reason)")
        clearOffer()
    }

    private func clearOffer() {
        offerTimeout?.cancel()
        offerTimeout = nil
        clipboardOffer = nil
    }

    func fail(_ message: String) {
        Log.event("failed: \(message)")
        phase = .input(error: message)
        if smokeTest { exit(2) }
    }
}
