import AppKit

/// The music player's picture: 28 bars that follow the audio, above the control bar. Layers, not `draw`, so a large window costs compositing and no CPU fills.
@MainActor
final class SpectrumView: NSView {
    private static let inset: CGFloat = 16
    private static let gap: CGFloat = 2
    private static let minimumHeight: CGFloat = 2

    private let sink: TapSink
    private let spectrum = Spectrum()
    private let bars: [CALayer]
    private var samples = [Float](repeating: 0, count: Spectrum.size)
    private var target = [Float](repeating: 0, count: Spectrum.bars)
    private var levels = [Float](repeating: 0, count: Spectrum.bars)
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var lastCalls = 0
    private var lastAdvance: CFTimeInterval = 0

    init(sink: TapSink) {
        self.sink = sink
        let color = NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor
        bars = (0..<Spectrum.bars).map { _ in
            let bar = CALayer()
            bar.backgroundColor = color
            return bar
        }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        bars.forEach { layer?.addSublayer($0) }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// The link retains its target, so it is dropped as soon as there is no window to draw in.
    override func viewDidMoveToWindow() {
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        let link = displayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    override func layout() {
        super.layout()
        layoutBars()
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    /// One analysis of the newest samples without smoothing, for the smoke run's facts: the display link may not tick in an invisible window.
    func snapshot() -> (levels: [Float], calls: Int, sampleRate: Double, peak: Float) {
        let latest = sink.latest(into: &samples)
        var levels = [Float](repeating: 0, count: Spectrum.bars)
        if latest.calls > 0 { samples.withUnsafeBufferPointer { spectrum.levels($0, sampleRate: latest.sampleRate, into: &levels) } }
        return (levels, latest.calls, latest.sampleRate, latest.peak)
    }

    @objc private func tick(_ link: CADisplayLink) {
        let dt = lastTick > 0 ? link.timestamp - lastTick : 0
        lastTick = link.timestamp
        let latest = sink.latest(into: &samples)
        if latest.calls != lastCalls {
            lastCalls = latest.calls
            lastAdvance = link.timestamp
        }
        // No new audio (paused, seeking, buffering) lets the bars fall to the baseline instead of freezing.
        if latest.calls > 0, link.timestamp - lastAdvance < 0.2 {
            samples.withUnsafeBufferPointer { spectrum.levels($0, sampleRate: latest.sampleRate, into: &target) }
        } else {
            for i in target.indices { target[i] = 0 }
        }
        for i in levels.indices { levels[i] = Spectrum.fall(previous: levels[i], target: target[i], dt: dt) }
        layoutBars()
    }

    private func layoutBars() {
        let area = NSRect(x: Self.inset, y: PlayerControls.height, width: bounds.width - 2 * Self.inset, height: bounds.height - PlayerControls.height)
        guard area.width > 0, area.height > 0 else { return }
        let width = (area.width - Self.gap * CGFloat(bars.count - 1)) / CGFloat(bars.count)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, bar) in bars.enumerated() {
            let height = max(CGFloat(levels[i]) * area.height, Self.minimumHeight)
            bar.frame = CGRect(x: area.minX + CGFloat(i) * (width + Self.gap), y: area.minY, width: width, height: height)
        }
        CATransaction.commit()
    }
}
