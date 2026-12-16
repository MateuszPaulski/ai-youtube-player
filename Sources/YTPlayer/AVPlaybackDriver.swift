@preconcurrency import AVFoundation

/// Drives one AVPlayer and mirrors it into a `PlaybackState`. No KVO: a 4 Hz poll reads the player, and only the end of an item and its failure arrive as notifications.
@MainActor
final class AVPlaybackDriver {
    let player = AVPlayer()
    var onEvent: (@MainActor (PlayerEvent) -> Void)?
    var isPlaying: Bool { player.timeControlStatus == .playing }
    var presentationSize: CGSize { player.currentItem?.presentationSize ?? .zero }

    private let state: PlaybackState
    /// A smoke run is never audible: the level stays 0 whatever is asked for.
    private let smoke: Bool
    private var pollTask: Task<Void, Never>?
    private var observers: [any NSObjectProtocol] = []
    private var ended = false
    private var failed = false
    /// While a seek is in flight the player may still report the old time, so the poll leaves `currentTime` alone.
    private var pendingSeeks = 0
    private var lastState: String?
    /// Measured: AVPlayer reports about twice the real length for YouTube's audio-only file, so such a player sets the true one and the end is detected from it.
    var knownDuration: Double?

    init(state: PlaybackState, smoke: Bool) {
        self.state = state
        self.smoke = smoke
    }

    /// Starts at `state.currentTime` and plays unless the user paused, so a seek or pause made while the address was still being read sticks.
    func load(_ item: AVPlayerItem) {
        observers = [
            NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.finish() }
            },
            NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] note in
                let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError
                MainActor.assumeIsolated { self?.fail(error) }
            },
        ]
        player.replaceCurrentItem(with: item)
        if state.currentTime > 0 { seek(to: state.currentTime) }
        if !state.isPaused { player.play() }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.poll()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    func play() {
        if ended || (state.duration > 0 && state.duration - state.currentTime < 0.3) { seek(to: 0) }
        state.isPlaying = true
        state.isPaused = false
        player.play()
    }

    func pause() {
        state.isPlaying = false
        state.isPaused = true
        player.pause()
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        ended = false
        state.currentTime = max(seconds, 0)
        guard player.currentItem != nil else { return }
        pendingSeeks += 1
        player.seek(to: CMTime(seconds: max(seconds, 0), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.pendingSeeks -= 1 }
        }
    }

    func setVolume(_ volume: Double) {
        state.volume = min(max(volume, 0), 1)
        applyLevel()
    }

    func setMuted(_ muted: Bool) {
        state.isMuted = muted
        applyLevel()
    }

    func tearDown() {
        pollTask?.cancel()
        pollTask = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func applyLevel() {
        player.volume = smoke || state.isMuted ? 0 : Float(state.volume)
    }

    private func poll() {
        guard let item = player.currentItem, !failed else { return }
        if item.status == .failed { return fail(item.error as NSError?) }
        if item.status == .readyToPlay, state.isLoading {
            state.isLoading = false
            onEvent?(.ready)
        }
        let time = player.currentTime().seconds
        if pendingSeeks == 0, time.isFinite {
            state.currentTime = time
            if let knownDuration, PlaybackRules.reachedEnd(time: time, duration: knownDuration) { return finish() }
        }
        let duration = item.duration.seconds
        state.duration = knownDuration ?? (duration.isFinite && duration > 0 ? duration : 0)
        let name: String
        switch player.timeControlStatus {
        case .playing: name = "PLAYING"
        case .waitingToPlayAtSpecifiedRate: name = "BUFFERING"
        default: name = ended ? "ENDED" : "PAUSED"
        }
        publish(name)
    }

    private func finish() {
        guard !ended else { return }
        ended = true
        player.pause()
        publish("ENDED")
    }

    private func fail(_ error: NSError?) {
        guard !failed else { return }
        failed = true
        let status = player.currentItem?.errorLog()?.events.last?.errorStatusCode
        onEvent?(.failed(PlaybackRules.playbackMessage(domain: error?.domain ?? "AVFoundation", code: error?.code ?? 0, httpStatus: status)))
    }

    /// Writes the flags the control bar reads and reports a state only when it changes.
    private func publish(_ name: String) {
        state.isPlaying = name == "PLAYING" || name == "BUFFERING"
        state.isPaused = name == "PAUSED" || name == "ENDED"
        guard name != lastState else { return }
        lastState = name
        onEvent?(.state(name))
    }
}
