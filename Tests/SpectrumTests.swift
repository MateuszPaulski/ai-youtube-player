import XCTest

final class SpectrumTests: XCTestCase {
    private func sine(_ frequency: Double, amplitude: Double, rate: Double) -> [Float] {
        (0..<Spectrum.size).map { Float(amplitude * sin(2 * .pi * frequency * Double($0) / rate)) }
    }

    private func levels(_ samples: [Float], rate: Double = 44_100) -> [Float] {
        var out = [Float](repeating: 0, count: Spectrum.bars)
        samples.withUnsafeBufferPointer { Spectrum().levels($0, sampleRate: rate, into: &out) }
        return out
    }

    func testBinRangesAreNonEmptyContiguousAndInsideTheSpectrum() {
        for rate in [44_100.0, 48_000.0] {
            let ranges = Spectrum.binRanges(size: Spectrum.size, sampleRate: rate)
            XCTAssertEqual(ranges.count, 28)
            XCTAssertTrue(ranges.allSatisfy { !$0.isEmpty && $0.lowerBound >= 1 && $0.upperBound <= 1024 })
            for (previous, next) in zip(ranges, ranges.dropFirst()) { XCTAssertEqual(previous.upperBound, next.lowerBound) }
        }
    }

    func testFullScaleSineLightsTheBarHoldingItsBin() throws {
        let ranges = Spectrum.binRanges(size: Spectrum.size, sampleRate: 44_100)
        let expected = try XCTUnwrap(ranges.firstIndex { $0.contains(51) })
        let result = levels(sine(1100, amplitude: 1, rate: 44_100))
        XCTAssertEqual(result.indices.max { result[$0] < result[$1] }, expected)
        XCTAssertGreaterThanOrEqual(result[expected], 0.95)
        for bar in result.indices where abs(bar - expected) >= 2 { XCTAssertLessThanOrEqual(result[bar], 0.5) }
    }

    func testQuietSineReadsItsLevel() throws {
        let expected = try XCTUnwrap(Spectrum.binRanges(size: Spectrum.size, sampleRate: 44_100).firstIndex { $0.contains(51) })
        XCTAssertEqual(levels(sine(1100, amplitude: 0.01, rate: 44_100))[expected], 0.33, accuracy: 0.05)
    }

    func testSilenceIsZero() {
        XCTAssertEqual(levels([Float](repeating: 0, count: Spectrum.size)), [Float](repeating: 0, count: Spectrum.bars))
    }

    func testFall() {
        XCTAssertEqual(Spectrum.fall(previous: 0.2, target: 0.7, dt: 0.5), 0.7)
        XCTAssertEqual(Spectrum.fall(previous: 1, target: 0, dt: 0.1), 0.85, accuracy: 1e-6)
        XCTAssertEqual(Spectrum.fall(previous: 0.1, target: 0, dt: 1), 0)
        XCTAssertEqual(Spectrum.fall(previous: 1, target: 0.9, dt: 1), 0.9)
    }
}
