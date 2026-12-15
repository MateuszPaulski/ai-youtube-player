import Foundation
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

    /// Launch arguments arrive through the UserDefaults argument domain: `-url <string> -smokeTest YES`.
    init() {
        let defaults = UserDefaults.standard
        smokeTest = defaults.bool(forKey: "smokeTest")
        if let url = defaults.string(forKey: "url"), let request = YouTubeURL.parse(url) {
            phase = .playing(request)
        }
    }

    func fail(_ message: String) {
        Log.event("failed: \(message)")
        phase = .input(error: message)
        if smokeTest { exit(2) }
    }
}
