/// Which stretch of the audio the tap has written, and where in the track it sits. Pure arithmetic, so the audio thread can call it and the tests need no Core Audio.
/// Indices count every sample ever written, never wrapping; the ring position is the index modulo its size.
struct SampleTimeline {
    /// A slice that starts this far (in seconds) from where the previous one ended is not its continuation.
    static let tolerance = 0.001
    /// The tap's ring holds this many samples: the 0.42 s the tap runs ahead of the playhead, plus a window, at 48 kHz with margin. A power of two, so an index maps to its slot with a mask.
    static let ringSize = 32768

    private(set) var sampleRate = 0.0
    /// The index the next sample gets.
    private(set) var writeIndex = 0
    /// The first sample of the newest slice with a valid time range, and that sample's position in the track in seconds.
    private(set) var anchor: (index: Int, time: Double)?
    /// Where the unbroken run of samples with a known position begins; anything older may belong to another stretch of the track.
    private(set) var contiguousFrom = 0

    /// A new format starts a new run: samples of another rate can't share a timeline.
    mutating func prepare(sampleRate: Double) {
        self.sampleRate = sampleRate
        anchor = nil
        contiguousFrom = writeIndex
    }

    /// Takes in a slice of `frames` samples whose first one sits at `start` seconds, or at no known time when `start` is nil or not finite. Returns the index of the slice's first sample.
    @discardableResult
    mutating func append(frames: Int, start: Double?, startOfStream: Bool) -> Int {
        let first = writeIndex
        writeIndex += frames
        guard let start, start.isFinite, sampleRate > 0 else {
            anchor = nil
            contiguousFrom = writeIndex
            return first
        }
        // Written positively: with no anchor there is nothing to continue.
        var continues = false
        if let anchor, !startOfStream {
            continues = abs(start - (anchor.time + Double(first - anchor.index) / sampleRate)) <= Self.tolerance
        }
        if !continues { contiguousFrom = first }
        anchor = (first, start)
        return first
    }

    /// The index of the first of `window` samples centred on `mediaTime`, if all of them are written, unbroken and still in the ring.
    func firstIndex(around mediaTime: Double, window: Int) -> Int? {
        guard let anchor, sampleRate > 0, mediaTime.isFinite else { return nil }
        let offset = ((mediaTime - anchor.time) * sampleRate).rounded()
        guard abs(offset) < 1e12 else { return nil }
        let first = anchor.index + Int(offset) - window / 2
        guard first >= max(contiguousFrom, writeIndex - Self.ringSize), first + window <= writeIndex else { return nil }
        return first
    }
}
