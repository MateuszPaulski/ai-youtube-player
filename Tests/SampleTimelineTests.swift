import XCTest

final class SampleTimelineTests: XCTestCase {
    private let slice = 4096
    private let window = 2048
    private let ring = 32768

    /// The tap's slices, back to back, starting at `from` seconds into the track.
    private func timeline(rate: Double = 44_100, slices: Int, from: Double = 10) -> SampleTimeline {
        var timeline = SampleTimeline()
        timeline.prepare(sampleRate: rate)
        for k in 0..<slices { timeline.append(frames: slice, start: from + Double(k * slice) / rate, startOfStream: false) }
        return timeline
    }

    func testMapsMediaTimeToIndexAtTheAnchor() {
        let timeline = timeline(slices: 3)
        // The anchor is the third slice, index 8192 at 10 + 8192 / 44100 s.
        let anchorTime = 10 + Double(2 * slice) / 44_100
        XCTAssertEqual(timeline.firstIndex(around: anchorTime + 1024.0 / 44_100, window: window, ringSize: ring), 2 * slice)
        XCTAssertEqual(timeline.firstIndex(around: anchorTime + 2048.0 / 44_100, window: window, ringSize: ring), 2 * slice + 1024)
    }

    func testWindowInsideTheWrittenRunIsFoundAndOneSampleBeyondIsNot() {
        let timeline = timeline(slices: 3)
        let end = 3 * slice
        let anchorTime = 10 + Double(2 * slice) / 44_100
        let lastCentre = anchorTime + Double(end - window / 2 - 2 * slice) / 44_100
        XCTAssertEqual(timeline.firstIndex(around: lastCentre, window: window, ringSize: ring), end - window)
        XCTAssertNil(timeline.firstIndex(around: lastCentre + 1.5 / 44_100, window: window, ringSize: ring))
    }

    func testTargetAheadOfTheNewestSampleIsNotFound() {
        let timeline = timeline(slices: 3)
        XCTAssertNil(timeline.firstIndex(around: 10 + 3 * Double(slice) / 44_100, window: window, ringSize: ring))
        XCTAssertNil(timeline.firstIndex(around: 20, window: window, ringSize: ring))
    }

    func testTargetOlderThanTheRingIsNotFound() {
        // 12 slices are 49152 samples, so the first 16384 have left a ring of 32768.
        let timeline = timeline(slices: 12)
        XCTAssertNil(timeline.firstIndex(around: 10 + 2000.0 / 44_100, window: window, ringSize: ring))
        XCTAssertNotNil(timeline.firstIndex(around: 10 + Double(16384 + window / 2) / 44_100, window: window, ringSize: ring))
        XCTAssertNil(timeline.firstIndex(around: 10 + Double(16384 + window / 2 - 1) / 44_100, window: window, ringSize: ring))
    }

    func testStartOfStreamBeginsANewRun() {
        var timeline = timeline(slices: 3)
        timeline.append(frames: slice, start: 10 + Double(3 * slice) / 44_100, startOfStream: true)
        XCTAssertEqual(timeline.contiguousFrom, 3 * slice)
        XCTAssertNil(timeline.firstIndex(around: 10 + 2048.0 / 44_100, window: window, ringSize: ring))
        XCTAssertNotNil(timeline.firstIndex(around: 10 + Double(3 * slice + window) / 44_100, window: window, ringSize: ring))
    }

    func testSeekBeginsANewRun() {
        var timeline = timeline(slices: 3)
        timeline.append(frames: slice, start: 200, startOfStream: false)
        XCTAssertEqual(timeline.contiguousFrom, 3 * slice)
        // The old position no longer reads as part of the stored run: its audio is of another stretch.
        XCTAssertNil(timeline.firstIndex(around: 10 + Double(slice) / 44_100, window: window, ringSize: ring))
        XCTAssertNotNil(timeline.firstIndex(around: 200 + 2048.0 / 44_100, window: window, ringSize: ring))
    }

    func testContinuousSlicesKeepOneRun() {
        XCTAssertEqual(timeline(slices: 5).contiguousFrom, 0)
        XCTAssertEqual(timeline(rate: 48_000, slices: 5).contiguousFrom, 0)
    }

    func testSubMillisecondJitterIsStillContinuous() {
        var timeline = timeline(slices: 2)
        timeline.append(frames: slice, start: 10 + Double(2 * slice) / 44_100 + 0.0005, startOfStream: false)
        XCTAssertEqual(timeline.contiguousFrom, 0)
    }

    func testDroppedSliceIsADiscontinuity() {
        var timeline = timeline(slices: 2)
        // The slice at 2 * slice never arrived; the next one starts one slice late.
        timeline.append(frames: slice, start: 10 + Double(3 * slice) / 44_100, startOfStream: false)
        XCTAssertEqual(timeline.contiguousFrom, 2 * slice)
        // Samples of the slice before the gap can't be told from the slice after it.
        XCTAssertNil(timeline.firstIndex(around: 10 + Double(2 * slice - 1) / 44_100, window: window, ringSize: ring))
        XCTAssertNotNil(timeline.firstIndex(around: 10 + Double(3 * slice + window) / 44_100, window: window, ringSize: ring))
    }

    func testInvalidRangeMakesItsSamplesUnusable() {
        for start in [nil, .nan, .infinity] as [Double?] {
            var timeline = timeline(slices: 3)
            timeline.append(frames: slice, start: start, startOfStream: false)
            XCTAssertEqual(timeline.writeIndex, 4 * slice)
            XCTAssertEqual(timeline.contiguousFrom, 4 * slice)
            XCTAssertNil(timeline.firstIndex(around: 10 + Double(3 * slice) / 44_100, window: window, ringSize: ring))
            XCTAssertNil(timeline.firstIndex(around: 10 + Double(slice) / 44_100, window: window, ringSize: ring))
        }
    }

    func testFirstValidSliceAfterAnInvalidOneStartsARunWithoutTheInvalidSamples() {
        var timeline = timeline(slices: 1)
        timeline.append(frames: slice, start: nil, startOfStream: false)
        // Its time would fit the old anchor, but the anchor was dropped with the invalid slice.
        timeline.append(frames: slice, start: 10 + Double(2 * slice) / 44_100, startOfStream: false)
        XCTAssertEqual(timeline.contiguousFrom, 2 * slice)
        XCTAssertNil(timeline.firstIndex(around: 10 + Double(slice + window) / 44_100, window: window, ringSize: ring))
        XCTAssertNotNil(timeline.firstIndex(around: 10 + Double(2 * slice + window) / 44_100, window: window, ringSize: ring))
    }

    func testNothingIsFoundBeforeAnyValidSliceOrForAnUnusableTime() {
        var empty = SampleTimeline()
        empty.prepare(sampleRate: 44_100)
        XCTAssertNil(empty.firstIndex(around: 0, window: window, ringSize: ring))
        let timeline = timeline(slices: 3)
        for time in [Double.nan, .infinity, -.infinity, 1e300, -1e300] {
            XCTAssertNil(timeline.firstIndex(around: time, window: window, ringSize: ring), "\(time)")
        }
    }

    func testANewFormatBeginsANewRun() {
        var timeline = timeline(slices: 3)
        timeline.prepare(sampleRate: 48_000)
        XCTAssertNil(timeline.firstIndex(around: 10 + 2048.0 / 44_100, window: window, ringSize: ring))
        timeline.append(frames: slice, start: 10 + Double(3 * slice) / 44_100, startOfStream: false)
        XCTAssertEqual(timeline.contiguousFrom, 3 * slice)
    }

    func testTheSameSecondsFindTheirSamplesAtEverySampleRate() {
        for rate in [44_100.0, 48_000.0] {
            let timeline = timeline(rate: rate, slices: 3)
            let anchorTime = 10 + Double(2 * slice) / rate
            XCTAssertEqual(timeline.firstIndex(around: anchorTime + 0.01, window: window, ringSize: ring), 2 * slice + Int((0.01 * rate).rounded()) - window / 2, "\(rate)")
            XCTAssertNil(timeline.firstIndex(around: anchorTime + 0.08, window: window, ringSize: ring), "\(rate)")
        }
    }
}
