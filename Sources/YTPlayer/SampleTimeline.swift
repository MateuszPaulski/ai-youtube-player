/// Which stretch of the audio the tap has written, and where in the track it sits. Pure arithmetic, so the audio thread can call it and the tests need no Core Audio.
/// Indices count every sample ever written, never wrapping; the ring position is the index modulo its size.
struct SampleTimeline {
    /// A slice that starts at most this far (in seconds) from where the previous one ended continues it: 1 ms, or two ticks of the time range's own timescale when that is coarser.
    static func tolerance(timescale: Int32) -> Double { max(0.001, timescale > 0 ? 2 / Double(timescale) : 0) }
    /// A gap of at most this many samples (two slices) is a hole in the run, such as the tap leaves when it drops a slice; a longer one starts a new run.
    static let maxHole = 8192
    /// The tap's ring holds this many samples: 0.68 s at 96 kHz, 1.36 s at 48 kHz, against the 0.42 s the tap runs ahead of the playhead plus a window. A power of two, so an index maps to its slot with a mask.
    static let ringSize = 65536

    private(set) var sampleRate = 0.0
    /// The index the next sample gets.
    private(set) var writeIndex = 0
    /// The first sample of the newest slice with a valid time range, and that sample's position in the track in seconds.
    private(set) var anchor: (index: Int, time: Double)?
    /// Where the unbroken run of samples with a known position begins; anything older may belong to another stretch of the track.
    private(set) var contiguousFrom = 0
    /// The rate and times come from the stream, so none of them is trusted until it is a finite, positive number.
    private var rateIsUsable: Bool { sampleRate > 0 && sampleRate.isFinite }

    /// A new format starts a new run: samples of another rate can't share a timeline.
    mutating func prepare(sampleRate: Double) {
        self.sampleRate = sampleRate
        anchor = nil
        contiguousFrom = writeIndex
    }

    /// Takes in a slice of `frames` samples whose first one sits at `start` seconds (a time of `timescale` ticks per second), or at no known time when `start` is nil or not finite. Returns the index of the slice's first sample and the `hole` before it: samples the tap never delivered, which the caller must fill with silence.
    @discardableResult
    mutating func append(frames: Int, start: Double?, timescale: Int32, startOfStream: Bool) -> (first: Int, hole: Int) {
        guard let start, start.isFinite, rateIsUsable else {
            let first = writeIndex
            writeIndex += frames
            anchor = nil
            contiguousFrom = writeIndex
            return (first, 0)
        }
        var hole = 0
        var continues = false
        if let anchor, !startOfStream {
            let late = start - (anchor.time + Double(writeIndex - anchor.index) / sampleRate)
            if abs(late) <= Self.tolerance(timescale: timescale) {
                continues = true
            } else if late > 0, case let missing = (late * sampleRate).rounded(), missing >= 1, missing <= Double(Self.maxHole) {
                // A NaN or infinite gap fails both comparisons, so the conversion only sees 1...maxHole.
                continues = true
                hole = Int(missing)
            }
        }
        writeIndex += hole
        let first = writeIndex
        writeIndex += frames
        if !continues { contiguousFrom = first }
        anchor = (first, start)
        return (first, hole)
    }

    /// The index of the first of `window` samples centred on `mediaTime`, if all of them are written, unbroken and still in the ring.
    func firstIndex(around mediaTime: Double, window: Int) -> Int? {
        guard let anchor, rateIsUsable, mediaTime.isFinite else { return nil }
        let offset = ((mediaTime - anchor.time) * sampleRate).rounded()
        guard abs(offset) < 1e12 else { return nil }
        let first = anchor.index + Int(offset) - window / 2
        guard first >= max(contiguousFrom, writeIndex - Self.ringSize), first + window <= writeIndex else { return nil }
        return first
    }
}
