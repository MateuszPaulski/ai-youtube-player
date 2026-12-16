import AppKit
import CoreMedia

/// The music player's picture: 28 bars that follow the audio, above the control bar. Layers, not `draw`, so a large window costs compositing and no CPU fills.
@MainActor
final class SpectrumView: NSView {
    private static let inset: CGFloat = 16
    private static let gap: CGFloat = 2
    /// The height of a bar with no sound, in points.
    static let baseline: CGFloat = 2

    private let sink: TapSink
    private let spectrum = Spectrum()
    private let bars: [CALayer]
    private var samples = [Float](repeating: 0, count: Spectrum.size)
    private var target = [Float](repeating: 0, count: Spectrum.bars)
    private var levels = [Float](repeating: 0, count: Spectrum.bars)
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    /// The playing item's clock, read every frame: its time is the position in the track that the tap's sample times refer to. Nil, with no item, draws no sound.
    private let clock: @MainActor () -> CMTimebase?

    init(sink: TapSink, clock: @escaping @MainActor () -> CMTimebase?) {
        self.sink = sink
        self.clock = clock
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
        stop()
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

    /// One frame outside the display link, for the smoke run's facts: the link doesn't tick in an invisible window. It runs the same step as `tick`, aimed at the present instead of the next frame. `peak` is that of the samples drawn, 0 when none were.
    func renderOnce() -> (levels: [Float], calls: Int, sampleRate: Double, peak: Float, bars: Int, tallest: CGFloat) {
        let drawn = render(shownAt: CACurrentMediaTime(), dt: 1)
        let stats = sink.stats
        return (levels, stats.calls, stats.sampleRate, drawn ? samples.reduce(0) { max($0, abs($1)) } : 0, layer?.sublayers?.count ?? 0, bars.map(\.frame.height).max() ?? 0)
    }

    @objc private func tick(_ link: CADisplayLink) {
        render(shownAt: link.targetTimestamp, dt: lastTick > 0 ? link.timestamp - lastTick : 0)
        lastTick = link.timestamp
    }

    /// One frame: analyse the audio at the playhead, let the levels fall toward it, and place the bars. A paused or stopped player, or audio the tap hasn't delivered for that moment (after a seek, say), lets the bars fall to the baseline instead of freezing. Returns whether the bars were drawn from audio.
    @discardableResult
    private func render(shownAt: CFTimeInterval, dt: Double) -> Bool {
        var drawn = false
        if let timebase = clock(), case let rate = CMTimebaseGetRate(timebase), rate != 0 {
            // Aimed at the moment the frame reaches the screen, not the moment it is made.
            let time = CMTimebaseGetTime(timebase).seconds + (shownAt - CACurrentMediaTime()) * rate
            if let sampleRate = sink.samples(around: time, into: &samples) {
                samples.withUnsafeBufferPointer { spectrum.levels($0, sampleRate: sampleRate, into: &target) }
                drawn = true
            }
        }
        if !drawn { for i in target.indices { target[i] = 0 } }
        for i in levels.indices { levels[i] = Spectrum.fall(previous: levels[i], target: target[i], dt: dt) }
        layoutBars()
        return drawn
    }

    private func layoutBars() {
        let area = NSRect(x: Self.inset, y: PlayerControls.height, width: bounds.width - 2 * Self.inset, height: bounds.height - PlayerControls.height)
        guard area.width > 0, area.height > 0 else { return }
        let width = (area.width - Self.gap * CGFloat(bars.count - 1)) / CGFloat(bars.count)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, bar) in bars.enumerated() {
            let height = max(CGFloat(levels[i]) * area.height, Self.baseline)
            bar.frame = CGRect(x: area.minX + CGFloat(i) * (width + Self.gap), y: area.minY, width: width, height: height)
        }
        CATransaction.commit()
    }
}
