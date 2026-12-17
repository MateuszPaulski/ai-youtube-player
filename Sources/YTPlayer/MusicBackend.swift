@preconcurrency import AVFoundation
import AppKit

/// Plays the video's audio-only stream and shows live spectrum bars instead of a picture; see ADR-0004.
@MainActor
final class MusicBackend: PlayerBackend {
    let state = PlaybackState()
    var onEvent: (@MainActor (PlayerEvent) -> Void)?
    var view: NSView { spectrumView }
    var ownsContentClick: Bool { true }
    private let sink = TapSink()
    private let spectrumView: SpectrumView
    private let driver: AVPlaybackDriver
    private var loader: RangeLoader?
    private var loadTask: Task<Void, Never>?
    private var loadStarted = ContinuousClock.now
    private var source = "unknown"

    init() {
        let driver = AVPlaybackDriver(state: state, smoke: PlayerModel.smokeTestRequested)
        self.driver = driver
        spectrumView = SpectrumView(sink: sink) { driver.player.currentItem?.timebase }
        driver.onEvent = { [weak self] in self?.relay($0) }
    }

    /// Logs the one line per start that says how much of the file was read before the player was ready, then forwards.
    private func relay(_ event: PlayerEvent) {
        if case .ready = event, let loader { Log.event(String(format: "music ready after=%.2fs %@", loadStarted.duration(to: .now) / .seconds(1), loader.stats)) }
        // AVPlayer's own error for a refused range doesn't say why.
        if case .failed = event, let message = loader?.refusalMessage { return onEvent?(.failed(message)) ?? () }
        onEvent?(event)
    }

    func load(_ start: PlayerStart) {
        let id = start.request.id
        driver.setVolume(start.volume ?? 1)
        driver.setMuted(start.muted)
        state.currentTime = start.position
        // It autoplays once the address is read, so the first press while loading pauses.
        state.isPlaying = true
        loadTask = Task { [weak self] in
            do {
                let budget = try Self.audioBudget()
                let (url, source) = try await Self.source(id: id)
                // A switch or a failed run can tear this backend down while the address was still being read.
                guard !Task.isCancelled, let loader = self?.startLoader(url: url, source: source, id: id, budget: budget) else { return }
                // Only the loader is held across the wait, so a backend torn down meanwhile can be freed.
                let track = try await loader.asset.loadTracks(withMediaType: .audio).first
                guard !Task.isCancelled, let self else { return }
                guard let track else { return relay(.failed("This video has no audio track.")) }
                let item = AVPlayerItem(asset: loader.asset)
                item.audioMix = AudioTap.audioMix(track: track, sink: sink)
                driver.knownDuration = StreamURL.duration(url)
                driver.load(item)
            } catch {
                guard !Task.isCancelled else { return }
                let message = (error as? ExtractError)?.message ?? {
                    let error = error as NSError
                    return PlaybackRules.playbackMessage(domain: error.domain, code: error.code, httpStatus: nil)
                }()
                self?.relay(.failed(message))
            }
        }
    }

    private func startLoader(url: URL, source: String, id: String, budget: Int64) -> RangeLoader {
        self.source = source
        let loader = RangeLoader(source: url, loopbackOnly: source == "local", budget: budget) {
            // The loopback file has no address to renew.
            if source == "local" { return url }
            return try? await StreamExtractor.extract(id: id, audioOnly: true).url
        }
        loader.onProgress = { [weak self] in self?.relay(.progress) }
        loader.onRefusal = { [weak self] in self?.relay(.failed($0)) }
        loader.onGiveUp = { [weak self, weak loader] in
            // The text a failure of that kind shows before ready; `relay` swaps in the 403 message.
            let status = loader?.refusedStatus ?? 0
            self?.relay(.failed(status == 0 ? PlaybackRules.playbackMessage(domain: NSURLErrorDomain, code: URLError.networkConnectionLost.rawValue, httpStatus: nil) : PlaybackRules.playbackMessage(domain: "AVFoundationErrorDomain", code: -11800, httpStatus: status)))
        }
        self.loader = loader
        loadStarted = .now
        relay(.progress)
        return loader
    }

    private static func source(id: String) async throws -> (url: URL, source: String) {
        if let local = try localSource() {
            Log.event("extract skipped: -musicSource")
            return (local, "local")
        }
        let stream = try await StreamExtractor.extract(id: id, audioOnly: true)
        return (stream.url, stream.source)
    }

    func play() { driver.play() }
    func pause() { driver.pause() }
    func seek(to seconds: Double) { driver.seek(to: seconds) }
    func setVolume(_ volume: Double) { driver.setVolume(volume) }
    func setMuted(_ muted: Bool) { driver.setMuted(muted) }

    func smokeFacts() async -> (lines: [String], ok: Bool) {
        for _ in 0..<30 where spectrumView.renderOnce().calls == 0 { try? await Task.sleep(for: .milliseconds(100)) }
        let player = driver.player
        // The first moments after PLAYING may still be priming, so the rate is read once the timeline has moved.
        let first = player.currentTime().seconds
        for _ in 0..<30 where player.currentTime().seconds - first < 0.5 { try? await Task.sleep(for: .milliseconds(100)) }
        let (time0, clock0) = (player.currentTime().seconds, ContinuousClock.now)
        // A real track can be quiet at any one moment, so the loudest of the frames seen counts: for the 1 s clock window, and up to 5 s while nothing was heard.
        var (time, clock, measured) = (time0, 0.0, false)
        var (peak, tallest, bar) = (Float(0), CGFloat(0), 0)
        var last = spectrumView.renderOnce()
        while true {
            try? await Task.sleep(for: .milliseconds(100))
            last = spectrumView.renderOnce()
            tallest = max(tallest, last.tallest)
            if last.peak > peak { (peak, bar) = (last.peak, last.levels.indices.max { last.levels[$0] < last.levels[$1] } ?? 0) }
            let elapsed = clock0.duration(to: .now) / .seconds(1)
            if !measured && elapsed >= 1 {
                (time, measured) = (player.currentTime().seconds, true)
                clock = (time - time0) / elapsed
            }
            if measured && (peak > 0.01 || elapsed >= 5) { break }
        }
        let avDuration = player.currentItem?.duration.seconds ?? 0
        let line = String(format: "music source=%@ duration=%.1f avDuration=%.1f clock=%.2fx rate=%d taps=%d peak=%.2f bar=%d bars=%d tallest=%.0f time=%.1f %@", source, state.duration, avDuration, clock, Int(last.sampleRate), last.calls, peak, bar, last.bars, tallest, time, loader?.stats ?? "")
        return ([line], last.calls > 0 && peak > 0.01 && driver.isPlaying && (0.9...1.1).contains(clock) && tallest > SpectrumView.baseline)
    }

    func tearDown() {
        loadTask?.cancel()
        loadTask = nil
        onEvent = nil
        spectrumView.stop()
        // The mix owns the tap, whose finalize releases the sink.
        driver.player.currentItem?.audioMix = nil
        driver.tearDown()
        loader?.cancelAll()
    }

    /// Smoke runs only: `-musicBudget <MiB>` keeps that much audio instead of 128 MiB, so a short file is handled as a long track is.
    private static func audioBudget() throws(ExtractError) -> Int64 {
        guard PlayerModel.smokeTestRequested, let value = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["musicBudget"] as? String else { return ByteRange.memoryBudget }
        guard let mib = Int64(value), (1...128).contains(mib) else { throw ExtractError(message: "-musicBudget must be a whole number of MiB from 1 to 128.") }
        return mib << 20
    }

    /// Smoke runs only: `-musicSource <url>` plays a loopback file instead of reading YouTube, and never falls back to reading YouTube.
    private static func localSource() throws(ExtractError) -> URL? {
        guard PlayerModel.smokeTestRequested, let value = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["musicSource"] as? String else { return nil }
        guard let url = URL(string: value), url.scheme == "http", StreamURL.isLoopback(url) else {
            throw ExtractError(message: "-musicSource must be an http URL on 127.0.0.1 or localhost.")
        }
        return url
    }
}
