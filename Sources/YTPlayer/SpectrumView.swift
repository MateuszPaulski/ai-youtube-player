import AppKit

/// Draws the music player's bars; black until the first audio arrives.
@MainActor
final class SpectrumView: NSView {
    private let sink: TapSink
    private let spectrum = Spectrum()
    private var samples = [Float](repeating: 0, count: Spectrum.size)

    init(sink: TapSink) {
        self.sink = sink
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func stop() {}

    /// One analysis of the newest samples without smoothing, for the smoke run's facts.
    func snapshot() -> (levels: [Float], calls: Int, sampleRate: Double, peak: Float) {
        let latest = sink.latest(into: &samples)
        var levels = [Float](repeating: 0, count: Spectrum.bars)
        if latest.calls > 0 { samples.withUnsafeBufferPointer { spectrum.levels($0, sampleRate: latest.sampleRate, into: &levels) } }
        return (levels, latest.calls, latest.sampleRate, latest.peak)
    }
}
