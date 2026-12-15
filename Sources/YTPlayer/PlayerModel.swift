import AppKit
import Observation
import os

enum Log {
    private static let logger = Logger(subsystem: "local.yt-player.YTPlayer", category: "player")

    static func event(_ s: String) {
        logger.notice("\(s, privacy: .public)")
        FileHandle.standardOutput.write(Data((s + "\n").utf8))
    }
}

@MainActor @Observable
final class PlayerModel {
    enum Phase: Equatable {
        case input(error: String?)
        case playing(VideoRequest)
    }

    var phase: Phase = .input(error: nil)
    let smokeTest: Bool
    @ObservationIgnored weak var window: NSWindow?

    /// Read from the argument domain only, so a stored default can't change a normal launch: `-url <string> -smokeTest YES`.
    init() {
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        smokeTest = (arguments["smokeTest"] as? String).map { NSString(string: $0).boolValue } ?? false
        if let url = arguments["url"] as? String, let request = YouTubeURL.parse(url) {
            phase = .playing(request)
        } else if smokeTest {
            fail("-smokeTest needs a valid -url.")
        }
    }

    /// Back to the URL field, with the window in front and ready for typing even if another app was active.
    func showURLField() {
        phase = .input(error: nil)
        NSApp.activate()
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    func fail(_ message: String) {
        Log.event("failed: \(message)")
        phase = .input(error: message)
        if smokeTest { exit(2) }
    }
}
