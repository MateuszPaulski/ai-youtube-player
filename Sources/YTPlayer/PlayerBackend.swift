import AppKit
import Observation

@MainActor @Observable
final class PlaybackState {
    var isPlaying = false
    /// Paused or ended, as opposed to not started yet; only these pin the control bar.
    var isPaused = false
    var isLoading = true
    var currentTime: Double = 0
    /// 0 while unknown, which disables the seek slider.
    var duration: Double = 0
    /// 0...1.
    var volume: Double = 1
    var isMuted = false
}

enum PlayerEvent: Sendable {
    case ready
    /// "PLAYING", "PAUSED", "BUFFERING", "ENDED" ...
    case state(String)
    case failed(String)
    /// Something new arrived while loading; restarts the load watchdog (music only).
    case progress
}

struct PlayerStart: Sendable {
    var request: VideoRequest
    /// Seconds; differs from `request.start` when a player switch carries the position over.
    var position: Double
    /// 0...1, or nil to leave the player's own level.
    var volume: Double?
    var muted: Bool
    /// A restored video waits for its first play.
    var paused = false
}

@MainActor
protocol PlayerBackend: AnyObject {
    var state: PlaybackState { get }
    /// The host pins this view edge to edge; hit-tests on it decide what counts as "the video".
    var view: NSView { get }
    /// True when a plain click on the video toggles play/pause here; false when the click is replayed to the page. Read at each click.
    var ownsContentClick: Bool { get }
    var onEvent: (@MainActor (PlayerEvent) -> Void)? { get set }
    func load(_ start: PlayerStart)
    func play()
    func pause()
    func seek(to seconds: Double)
    func setVolume(_ volume: Double)
    func setMuted(_ muted: Bool)
    /// Called once after PLAYING in a smoke run: log lines for the backend's own checks, and whether they hold.
    func smokeFacts() async -> (lines: [String], ok: Bool)
    /// Idempotent.
    func tearDown()
}

extension PlayerBackend {
    var ownsContentClick: Bool { false }
}
