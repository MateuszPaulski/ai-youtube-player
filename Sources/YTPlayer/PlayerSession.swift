import AppKit
import Observation

@MainActor @Observable
final class PlayerSession {
    private(set) var backend: (any PlayerBackend)?
    private(set) var controlsVisible = false
    /// Set by the host's input monitor; read for the smoke run's dump.
    @ObservationIgnored var inputMonitorInstalled = false
    @ObservationIgnored private var model: PlayerModel?
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var loadTimeout = Duration.zero
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private var smokeStarted = false
    @ObservationIgnored private var loaded: Play?
    /// An ENDED before the first PLAYING says nothing about the end of the video.
    @ObservationIgnored private var reachedPlaying = false
    /// True for a restored play until it first plays, so a player switch before then stays paused.
    @ObservationIgnored private var heldPaused = false
    /// What the current backend was started with; its own state holds placeholders until it has loaded.
    @ObservationIgnored private var startedWith: (volume: Double?, muted: Bool) = (nil, false)
    var panelOpen: Bool { model?.panelOpen ?? false }
    var smoke: Bool { model?.smokeTest ?? false }

    /// Volume and mute carry over while a video is on screen, even one still loading (a player switch, a queued or copied link started mid-video); a video started with nothing on screen starts at full volume, or at its saved level if restored. The position carries only when the same play restarts in another player after its first load.
    func start(_ play: Play, kind: PlayerKind, model: PlayerModel) {
        let request = play.request
        let outgoing = backend?.state
        let settled = outgoing?.isLoading == false ? outgoing : nil
        var position = play.resume?.position ?? Double(request.start)
        if loaded == play, let settled {
            position = PlaybackRules.resumeTime(currentTime: settled.currentTime, duration: settled.duration, fallback: Double(request.start))
        }
        var carried: (volume: Double?, muted: Bool) = (play.resume?.volume, play.resume?.muted ?? false)
        if let outgoing { carried = outgoing.isLoading ? startedWith : (outgoing.volume, outgoing.isMuted) }
        tearDown()
        if loaded != play { heldPaused = play.resume != nil }
        loaded = play
        self.model = model
        smokeStarted = false
        reachedPlaying = false
        let backend = kind.makeBackend()
        backend.onEvent = { [weak self] in self?.handle($0) }
        self.backend = backend
        model.playerLoaded(play, state: backend.state)
        Log.event("load id=\(request.id) start=\(request.start) player=\(kind.rawValue)\(heldPaused ? " paused" : "")")
        startedWith = (carried.volume, smoke || carried.muted)
        backend.load(PlayerStart(request: request, position: position, volume: carried.volume, muted: smoke || carried.muted, paused: heldPaused))
        loadTimeout = kind.loadTimeout
        armWatchdog()
    }

    /// Restarted by `.progress`, so for the music player it times a stall rather than the whole download.
    private func armWatchdog() {
        watchdog?.cancel()
        let timeout = loadTimeout
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            Log.event("watchdog")
            self?.model?.fail("Player failed to load (check network).")
        }
    }

    private func stopWatchdog() {
        watchdog?.cancel()
        watchdog = nil
    }

    func tearDown() {
        stopWatchdog()
        hideTask?.cancel()
        hideTask = nil
        controlsVisible = false
        backend?.tearDown()
        backend = nil
    }

    func togglePlay() {
        guard let backend else { return }
        if backend.state.isPlaying { backend.pause() } else { backend.play() }
        pointerMoved()
    }

    func seek(to seconds: Double) { backend?.seek(to: seconds) }

    func seek(by delta: Double) {
        guard let state = backend?.state else { return }
        let end = state.duration > 0 ? state.duration : .infinity
        seek(to: min(max(state.currentTime + delta, 0), end))
        pointerMoved()
    }

    var isFullScreen: Bool { backend?.view.window?.styleMask.contains(.fullScreen) ?? false }
    func toggleFullScreen() { backend?.view.window?.toggleFullScreen(nil) }

    /// Raising the volume unmutes, whether it comes from a key or the slider.
    func setVolume(_ volume: Double) {
        guard let backend else { return }
        if volume > backend.state.volume, backend.state.isMuted { backend.setMuted(false) }
        backend.setVolume(volume)
    }
    func toggleMute() { backend.map { $0.setMuted(!$0.state.isMuted) } }

    func nudgeVolume(by delta: Double) {
        guard let backend else { return }
        setVolume(backend.state.volume + delta)
        pointerMoved()
    }

    /// Shows the controls and hides them again after 2.5 s without another call.
    func pointerMoved() {
        if !controlsVisible { controlsVisible = true }
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(2500))
            guard !Task.isCancelled else { return }
            self?.controlsVisible = false
        }
    }

    private func handle(_ event: PlayerEvent) {
        switch event {
        case .ready:
            Log.event("ready")
            // Once the player is up, a live premiere, consent prompt or pre-roll ad may legitimately delay PLAYING.
            if !smoke { stopWatchdog() }
        case .state(let name):
            Log.event("state=\(name)")
            if name == "PLAYING" {
                reachedPlaying = true
                heldPaused = false
                model?.playerPlaying()
                didStartPlaying()
            }
            if name == "ENDED", reachedPlaying, let loaded, let state = backend?.state {
                model?.playerEnded(loaded, time: state.currentTime, duration: state.duration)
            }
        case .failed(let message):
            stopWatchdog()
            model?.fail(message)
        case .progress:
            if watchdog != nil { armWatchdog() }
        }
    }

    private func didStartPlaying() {
        stopWatchdog()
        guard smoke, !smokeStarted, let backend else { return }
        // A smoke run ends on the first start that leaves no unplayed row, so every unplayed row, from `-openURL` or a restored `-store` file, plays first.
        guard model?.queue.next(after: nil) == nil else { return Log.event("smoke waits for the queue") }
        smokeStarted = true
        Task { await finishSmokeRun(backend) }
    }

    private func finishSmokeRun(_ backend: any PlayerBackend) async {
        let facts = await backend.smokeFacts()
        facts.lines.forEach(Log.event)
        guard facts.ok else { return fail("smoke check: backend facts") }
        guard !AppDelegate.everActive else { return fail("smoke run became active") }
        guard let window = backend.view.window else { return fail("smoke check: no window") }
        let frame = backend.view.convert(backend.view.bounds, to: nil)
        let hitContent = backend.view.receivesClick(at: NSPoint(x: frame.midX, y: frame.midY))
        let hitControls = backend.view.receivesClick(at: NSPoint(x: frame.midX, y: frame.minY + PlayerControls.height / 2))
        let back = NSPoint(x: frame.minX + PlayerScreen.roundButtonInset + PlayerScreen.roundButtonSize / 2, y: frame.maxY - PlayerScreen.roundButtonInset - PlayerScreen.roundButtonSize / 2)
        let hitBack = backend.view.receivesClick(at: back)
        let hitTitle = backend.view.receivesClick(at: NSPoint(x: frame.minX + PlayerScreen.titleLeading + 24, y: back.y))
        dump(window, muted: backend.state.isMuted, hitContent: hitContent, hitControls: hitControls, hitBack: hitBack, hitTitle: hitTitle)
        guard inputMonitorInstalled, hitContent, !hitControls, !hitBack, hitTitle else { return fail("smoke check: input") }
        // No other run ever reaches a backend's `tearDown`; the pause lets cancellations and AVFoundation's callbacks land, so a crash there fails the run.
        tearDown()
        try? await Task.sleep(for: .milliseconds(300))
        model?.saveNow()
        Log.event("teardown ok")
        Log.event("smoke ok")
        exit(0)
    }

    private func fail(_ message: String) {
        model?.fail(message)
    }

    private func dump(_ window: NSWindow, muted: Bool, hitContent: Bool, hitControls: Bool, hitBack: Bool, hitTitle: Bool) {
        let style = window.styleMask
        let buttonsHidden = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .allSatisfy { window.standardWindowButton($0)?.isHidden ?? true }
        Log.event("window titled=\(style.contains(.titled)) resizable=\(style.contains(.resizable)) fullSize=\(style.contains(.fullSizeContentView)) buttonsHidden=\(buttonsHidden) level=\(window.level.rawValue) frame=\(NSStringFromRect(window.frame)) alpha=\(window.alphaValue) policy=\(NSApp.activationPolicy() == .prohibited ? "prohibited" : "other") muted=\(muted) everActive=\(AppDelegate.everActive)")
        Log.event("drag monitor=\(inputMonitorInstalled ? "installed" : "missing") hitContent=\(hitContent) hitControls=\(hitControls) hitBack=\(hitBack) hitTitle=\(hitTitle) title=\(model?.nowPlayingTitle == nil ? "none" : "known")")
    }
}
