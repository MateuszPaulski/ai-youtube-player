import AppKit
import AVFoundation

final class VideoLayerView: NSView {
    /// Windowed clicks are taken by the input monitor; in full screen the monitor stands aside and the click arrives here.
    var onClick: (() -> Void)?
    var playerLayer: AVPlayerLayer? { layer as? AVPlayerLayer }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        playerLayer?.videoGravity = .resizeAspect
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) {
        guard window?.styleMask.contains(.fullScreen) == true, event.clickCount == 1 else { return super.mouseDown(with: event) }
        onClick?()
    }

    override func makeBackingLayer() -> CALayer {
        let layer = AVPlayerLayer()
        layer.backgroundColor = NSColor.black.cgColor
        return layer
    }
}

/// Plays the video's HLS stream in an AVPlayer, with no web view; see ADR-0003.
@MainActor
final class NativeVideoBackend: PlayerBackend {
    let state = PlaybackState()
    var onEvent: (@MainActor (PlayerEvent) -> Void)? {
        didSet { driver.onEvent = onEvent }
    }
    var view: NSView { layerView }
    var ownsContentClick: Bool { true }
    private let layerView = VideoLayerView()
    private let driver: AVPlaybackDriver
    private var loadTask: Task<Void, Never>?
    private var source = "unknown"

    init() {
        driver = AVPlaybackDriver(state: state, smoke: PlayerModel.smokeTestRequested)
        layerView.playerLayer?.player = driver.player
        layerView.onClick = { [weak self] in
            guard let self else { return }
            if state.isPlaying { pause() } else { play() }
        }
    }

    func load(_ start: PlayerStart) {
        let id = start.request.id
        driver.setVolume(start.volume ?? 1)
        driver.setMuted(start.muted)
        loadTask = Task { [weak self] in
            do {
                let stream = try await StreamExtractor.extract(id: id)
                // A switch or a failed run can tear this backend down while the extraction was still running.
                guard !Task.isCancelled, let self else { return }
                source = stream.source
                driver.load(stream.url, start: start.position)
            } catch {
                guard !Task.isCancelled else { return }
                let message = (error as? ExtractError)?.message ?? "Couldn't read this video's streams (YouTube may have changed)."
                self?.onEvent?(.failed(message))
            }
        }
    }

    func play() { driver.play() }
    func pause() { driver.pause() }
    func seek(to seconds: Double) { driver.seek(to: seconds) }
    func setVolume(_ volume: Double) { driver.setVolume(volume) }
    func setMuted(_ muted: Bool) { driver.setMuted(muted) }

    func smokeFacts() async -> (lines: [String], ok: Bool) {
        for _ in 0..<30 where driver.presentationSize == .zero { try? await Task.sleep(for: .milliseconds(100)) }
        let size = driver.presentationSize
        let duration = state.duration > 0 ? String(format: "%.1f", state.duration) : "unknown"
        return (["native source=\(source) size=\(Int(size.width))x\(Int(size.height)) duration=\(duration)"], size.width > 0 && driver.isPlaying)
    }

    func tearDown() {
        loadTask?.cancel()
        loadTask = nil
        onEvent = nil
        driver.tearDown()
        layerView.playerLayer?.player = nil
    }
}
