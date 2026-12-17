import Foundation
import os

enum Log {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "YTPlayer", category: "player")

    static func event(_ s: String) {
        logger.notice("\(s, privacy: .public)")
        FileHandle.standardOutput.write(Data((s + "\n").utf8))
    }
}
