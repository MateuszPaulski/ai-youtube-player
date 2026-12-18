import Foundation

enum UpdaterRules {
    enum Decision: Equatable { case start, skip(reason: String) }

    private static let sparkleDomain = "SUSparkleErrorDomain"
    private static let noUpdateCode = 1001
    private static let installCancelledCode = 4007

    static func decide(smokeTest: Bool, feedURL: Any?) -> Decision {
        if smokeTest { return .skip(reason: "smoke") }
        guard let feed = feedURL as? String, !feed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .skip(reason: "nofeed") }
        return .start
    }

    static func skipLine(_ reason: String) -> String { "updater skipped reason=\(reason)" }

    static func startFailedLine(_ error: NSError) -> String {
        "updater start failed error=\(error.domain):\(error.code) \(error.localizedDescription)"
    }

    static func cycleLine(_ error: NSError?) -> String {
        guard let error else { return "update check done" }
        if error.domain == sparkleDomain {
            if error.code == noUpdateCode { return "update none" }
            if error.code == installCancelledCode { return "update cancelled" }
        }
        var line = "update failed error=\(error.domain):\(error.code)"
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError { line += " underlying=\(underlying.domain):\(underlying.code)" }
        return line
    }

    /// An Always on Top player window would hide Sparkle's update and progress windows.
    static func windowFloats(alwaysOnTop: Bool, sparkleWindowShown: Bool) -> Bool { alwaysOnTop && !sparkleWindowShown }
}
