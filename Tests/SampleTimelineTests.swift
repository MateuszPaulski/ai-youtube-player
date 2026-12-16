import XCTest

final class SampleTimelineTests: XCTestCase {
    private let slice = 4096
    private let window = Spectrum.size

    /// The tap's slices, back to back, starting at `from` seconds into the track.
    private func timeline(rate: Double = 44_100, slices: Int, from: Double = 10) -> SampleTimeline {
        var timeline = SampleTimeline()
        timeline.prepare(sampleRate: rate)
        for k in 0..<slices { timeline.append(frames: slice, start: from + Double(k * slice) / rate, timescale: 44_100, startOfStream: false) }
        return timeline
    }

    func testMapsMediaTimeToIndexAtTheAnchor() {
        let timeline = timeline(slices: 3)
        // The anchor is the third slice, index 8192 at 10 + 8192 / 44100 s.
        let anchorTime = 10 + Double(2 * slice) / 44_100
        XCTAssertEqual(timeline.firstIndex(around: anchorTime + 1024.0 / 44_100, window: window), 2 * slice)
        XCTAssertEqual(timeline.firstIndex(around: anchorTime + 2048.0 / 44_100, window: window), 2 * slice + 1024)
    }

    func testWindowInsideTheWrittenRunIsFoundAndOneSampleBeyondIsNot() {
        let timeline = timeline(slices: 3)
        let end = 3 * slice
        let anchorTime = 10 + Double(2 * slice) / 44_100
        let lastCentre = anchorTime + Double(end - window / 2 - 2 * slice) / 44_100
        XCTAssertEqual(timeline.firstIndex(around: lastCentre, window: window), end - window)
        XCTAssertNil(timeline.firstIndex(around: lastCentre + 1.5 / 44_100, window: window))
    }

    func testTargetAheadOfTheNewestSampleIsNotFound() {
        let timeline = timeline(slices: 3)
        XCTAssertNil(timeline.firstIndex(around: 10 + 3 * Double(slice) / 44_100, window: window))
        XCTAssertNil(timeline.firstIndex(around: 20, window: window))
    }

    func testTargetOlderThanTheRingIsNotFound() {
        let (ring, slices) = (SampleTimeline.ringSize, SampleTimeline.ringSize / slice + 4)
        // Four slices more than the ring holds, so the first four have left it.
        let timeline = timeline(slices: slices)
        let oldest = 4 * slice
        XCTAssertNil(timeline.firstIndex(around: 10 + 2000.0 / 44_100, window: window))
        XCTAssertNotNil(timeline.firstIndex(around: 10 + Double(oldest + window / 2) / 44_100, window: window))
        XCTAssertNil(timeline.firstIndex(around: 10 + Double(oldest + window / 2 - 1) / 44_100, window: window))
        XCTAssertEqual(timeline.writeIndex - ring, oldest)
    }

    func testStartOfStreamBeginsANewRun() {
        var timeline = timeline(slices: 3)
        timeline.append(frames: slice, start: 10 + Double(3 * slice) / 44_100, timescale: 44_100, startOfStream: true)
        XCTAssertEqual(timeline.contiguousFrom, 3 * slice)
        XCTAssertNil(timeline.firstIndex(around: 10 + 2048.0 / 44_100, window: window))
        XCTAssertNotNil(timeline.firstIndex(around: 10 + Double(3 * slice + window) / 44_100, window: window))
    }

    func testSeekBeginsANewRun() {
        var timeline = timeline(slices: 3)
        timeline.append(frames: slice, start: 200, timescale: 44_100, startOfStream: false)
        XCTAssertEqual(timeline.contiguousFrom, 3 * slice)
        // The old position no longer reads as part of the stored run: its audio is of another stretch.
        XCTAssertNil(timeline.firstIndex(around: 10 + Double(slice) / 44_100, window: window))
        XCTAssertNotNil(timeline.firstIndex(around: 200 + 2048.0 / 44_100, window: window))
    }

    func testContinuousSlicesKeepOneRun() {
        XCTAssertEqual(timeline(slices: 5).contiguousFrom, 0)
        XCTAssertEqual(timeline(rate: 48_000, slices: 5).contiguousFrom, 0)
    }

    func testSubMillisecondJitterIsStillContinuous() {
        var timeline = timeline(slices: 2)
        timeline.append(frames: slice, start: 10 + Double(2 * slice) / 44_100 + 0.0005, timescale: 44_100, startOfStream: false)
        XCTAssertEqual(timeline.contiguousFrom, 0)
    }

    func testDroppedSliceIsAHoleThatKeepsTheRunAndTheTimeline() {
        var timeline = timeline(slices: 2)
        // The slice at 2 * slice never arrived; the next one starts one slice late.
        let placed = timeline.append(frames: slice, start: 10 + Double(3 * slice) / 44_100, timescale: 44_100, startOfStream: false)
        XCTAssertEqual(placed.hole, slice)
        XCTAssertEqual(placed.first, 3 * slice)
        XCTAssertEqual(timeline.writeIndex, 4 * slice)
        XCTAssertEqual(timeline.contiguousFrom, 0)
        // Samples before the gap, in it and after it all sit where their time says.
        for index in [1000, 2 * slice - window, 2 * slice, 3 * slice - window / 2, 3 * slice + 100] {
            let time = 10 + Double(index + window / 2) / 44_100
            XCTAssertEqual(timeline.firstIndex(around: time, window: window), index, "\(index)")
        }
    }

    func testTwoDroppedSlicesAreStillAHole() {
        var timeline = timeline(slices: 2)
        let placed = timeline.append(frames: slice, start: 10 + Double(4 * slice) / 44_100, timescale: 44_100, startOfStream: false)
        XCTAssertEqual(placed.hole, 2 * slice)
        XCTAssertEqual(placed.first, 4 * slice)
        XCTAssertEqual(timeline.contiguousFrom, 0)
        XCTAssertNotNil(timeline.firstIndex(around: 10 + Double(slice) / 44_100, window: window))
    }

    func testHoleSizeFollowsTheTimeNotTheSliceLength() {
        var timeline = timeline(slices: 2)
        let placed = timeline.append(frames: 1000, start: 10 + Double(2 * slice + 300) / 44_100, timescale: 44_100, startOfStream: false)
        XCTAssertEqual(placed.hole, 300)
        XCTAssertEqual(placed.first, 2 * slice + 300)
    }

    func testAGapOverTheLimitIsANewRun() {
        for gap in [3 * slice, SampleTimeline.maxHole + 100] {
            var timeline = timeline(slices: 2)
            let placed = timeline.append(frames: slice, start: 10 + Double(2 * slice + gap) / 44_100, timescale: 44_100, startOfStream: false)
            XCTAssertEqual(placed.hole, 0, "\(gap)")
            XCTAssertEqual(placed.first, 2 * slice, "\(gap)")
            XCTAssertEqual(timeline.contiguousFrom, 2 * slice, "\(gap)")
        }
    }

    func testAGapOfExactlyTheLimitIsAHole() {
        var timeline = timeline(slices: 2)
        let placed = timeline.append(frames: slice, start: 10 + Double(2 * slice + SampleTimeline.maxHole) / 44_100, timescale: 44_100, startOfStream: false)
        XCTAssertEqual(placed.hole, SampleTimeline.maxHole)
        XCTAssertEqual(timeline.contiguousFrom, 0)
    }

    func testABackwardJumpIsANewRun() {
        var timeline = timeline(slices: 3)
        let placed = timeline.append(frames: slice, start: 10 + Double(slice) / 44_100, timescale: 44_100, startOfStream: false)
        XCTAssertEqual(placed.hole, 0)
        XCTAssertEqual(timeline.contiguousFrom, 3 * slice)
    }

    func testStartOfStreamAheadOfThePredictionIsANewRunNotAHole() {
        var timeline = timeline(slices: 2)
        let placed = timeline.append(frames: slice, start: 10 + Double(3 * slice) / 44_100, timescale: 44_100, startOfStream: true)
        XCTAssertEqual(placed.hole, 0)
        XCTAssertEqual(timeline.contiguousFrom, 2 * slice)
    }

    func testRoundedStartTimesStayOneRunWithoutHoles() {
        // A time range in 600 ticks per second puts each start up to 1.7 ms off the exact time.
        var timeline = SampleTimeline()
        timeline.prepare(sampleRate: 44_100)
        for k in 0..<200 {
            let exact = 10 + Double(k * slice) / 44_100
            let placed = timeline.append(frames: slice, start: (exact * 600).rounded() / 600, timescale: 600, startOfStream: false)
            XCTAssertEqual(placed.hole, 0, "\(k)")
        }
        XCTAssertEqual(timeline.contiguousFrom, 0)
        XCTAssertEqual(timeline.writeIndex, 200 * slice)
    }

    func testToleranceIsAMillisecondOrTwoTimescaleTicks() {
        XCTAssertEqual(SampleTimeline.tolerance(timescale: 44_100), 0.001)
        XCTAssertEqual(SampleTimeline.tolerance(timescale: 600), 2.0 / 600)
        for bad in [Int32(0), -1] { XCTAssertEqual(SampleTimeline.tolerance(timescale: bad), 0.001) }
    }

    func testJitterInsideTheToleranceIsNeverAHole() {
        for jitter in [-0.0009, 0.0009] {
            var timeline = timeline(slices: 2)
            let placed = timeline.append(frames: slice, start: 10 + Double(2 * slice) / 44_100 + jitter, timescale: 44_100, startOfStream: false)
            XCTAssertEqual(placed.hole, 0)
            XCTAssertEqual(placed.first, 2 * slice)
            XCTAssertEqual(timeline.contiguousFrom, 0)
        }
    }

    func testInvalidRangeMakesItsSamplesUnusable() {
        for start in [nil, .nan, .infinity] as [Double?] {
            var timeline = timeline(slices: 3)
            timeline.append(frames: slice, start: start, timescale: 44_100, startOfStream: false)
            XCTAssertEqual(timeline.writeIndex, 4 * slice)
            XCTAssertEqual(timeline.contiguousFrom, 4 * slice)
            XCTAssertNil(timeline.firstIndex(around: 10 + Double(3 * slice) / 44_100, window: window))
            XCTAssertNil(timeline.firstIndex(around: 10 + Double(slice) / 44_100, window: window))
        }
    }

    func testFirstValidSliceAfterAnInvalidOneStartsARunWithoutTheInvalidSamples() {
        var timeline = timeline(slices: 1)
        timeline.append(frames: slice, start: nil, timescale: 44_100, startOfStream: false)
        // Its time would fit the old anchor, but the anchor was dropped with the invalid slice.
        timeline.append(frames: slice, start: 10 + Double(2 * slice) / 44_100, timescale: 44_100, startOfStream: false)
        XCTAssertEqual(timeline.contiguousFrom, 2 * slice)
        XCTAssertNil(timeline.firstIndex(around: 10 + Double(slice + window) / 44_100, window: window))
        XCTAssertNotNil(timeline.firstIndex(around: 10 + Double(2 * slice + window) / 44_100, window: window))
    }

    func testNothingIsFoundBeforeAnyValidSliceOrForAnUnusableTime() {
        var empty = SampleTimeline()
        empty.prepare(sampleRate: 44_100)
        XCTAssertNil(empty.firstIndex(around: 0, window: window))
        let timeline = timeline(slices: 3)
        for time in [Double.nan, .infinity, -.infinity, 1e300, -1e300] {
            XCTAssertNil(timeline.firstIndex(around: time, window: window), "\(time)")
        }
    }

    func testANewFormatBeginsANewRun() {
        var timeline = timeline(slices: 3)
        timeline.prepare(sampleRate: 48_000)
        XCTAssertNil(timeline.firstIndex(around: 10 + 2048.0 / 44_100, window: window))
        timeline.append(frames: slice, start: 10 + Double(3 * slice) / 44_100, timescale: 44_100, startOfStream: false)
        XCTAssertEqual(timeline.contiguousFrom, 3 * slice)
    }

    func testTheSameSecondsFindTheirSamplesAtEverySampleRate() {
        for rate in [44_100.0, 48_000.0] {
            let timeline = timeline(rate: rate, slices: 3)
            let anchorTime = 10 + Double(2 * slice) / rate
            XCTAssertEqual(timeline.firstIndex(around: anchorTime + 0.01, window: window), 2 * slice + Int((0.01 * rate).rounded()) - window / 2, "\(rate)")
            XCTAssertNil(timeline.firstIndex(around: anchorTime + 0.08, window: window), "\(rate)")
        }
    }

    func testUnusableRatesAndTimesNeverTrapOrFindAnything() {
        for rate in [0, .nan, .infinity, -.infinity, -44_100, .leastNonzeroMagnitude, .leastNormalMagnitude] as [Double] {
            var timeline = SampleTimeline()
            timeline.prepare(sampleRate: rate)
            for start in [10, 10.1, .nan, .infinity, 1e300, -1e300] as [Double] {
                timeline.append(frames: slice, start: start, timescale: 44_100, startOfStream: false)
                for time in [10, 10.1, .nan, .infinity, 1e300, -1e300] as [Double] {
                    XCTAssertNil(timeline.firstIndex(around: time, window: window), "\(rate) \(start) \(time)")
                }
            }
        }
    }

    func testUnusableStartsNeverTrapAndNeverMakeAHole() {
        for start in [.nan, .infinity, -.infinity, 1e300, -1e300, .greatestFiniteMagnitude] as [Double] {
            var timeline = timeline(slices: 2)
            let placed = timeline.append(frames: slice, start: start, timescale: 44_100, startOfStream: false)
            XCTAssertEqual(placed.hole, 0, "\(start)")
            XCTAssertEqual(placed.first, 2 * slice, "\(start)")
            // A time that isn't a number leaves the slice unusable; a huge one only breaks the run.
            XCTAssertEqual(timeline.contiguousFrom, start.isFinite ? 2 * slice : 3 * slice, "\(start)")
        }
    }
}
