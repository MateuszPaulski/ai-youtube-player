import Accelerate
import Foundation

/// Turns 2048 mono samples into 28 bar levels in 0...1. Every buffer is allocated once, so a call allocates nothing.
final class Spectrum {
    static let size = 2048
    static let bars = 28

    private let half = size / 2
    private let log2n = vDSP_Length(size.trailingZeroBitCount)
    private let setup: FFTSetup
    private let window: UnsafeMutablePointer<Float>
    private let windowed: UnsafeMutablePointer<Float>
    private let real: UnsafeMutablePointer<Float>
    private let imag: UnsafeMutablePointer<Float>
    private let magnitude: UnsafeMutablePointer<Float>
    private var rate = 0.0
    private var ranges: [Range<Int>] = []

    init() {
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        window = .allocate(capacity: Self.size)
        windowed = .allocate(capacity: Self.size)
        real = .allocate(capacity: half)
        imag = .allocate(capacity: half)
        magnitude = .allocate(capacity: half)
        vDSP_hann_window(window, vDSP_Length(Self.size), Int32(vDSP_HANN_DENORM))
    }

    deinit {
        vDSP_destroy_fftsetup(setup)
        [window, windowed, real, imag, magnitude].forEach { $0.deallocate() }
    }

    /// `samples` holds `Self.size` values and `out` `Self.bars`. A full-scale sine reads 1, one at -60 dBFS reads 0. A level that isn't finite, or any sample rate outside 8 to 384 kHz, reads 0.
    func levels(_ samples: UnsafeBufferPointer<Float>, sampleRate: Double, into out: inout [Float]) {
        guard (8_000...384_000).contains(sampleRate) else {
            for i in out.indices { out[i] = 0 }
            return
        }
        if sampleRate != rate {
            rate = sampleRate
            ranges = Self.binRanges(sampleRate: sampleRate)
        }
        vDSP_vmul(samples.baseAddress!, 1, window, 1, windowed, 1, vDSP_Length(Self.size))
        var split = DSPSplitComplex(realp: real, imagp: imag)
        windowed.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half)) }
        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
        vDSP_zvabs(&split, 1, magnitude, 1, vDSP_Length(half))
        // The real FFT of a Hann-windowed full-scale sine peaks at size / 2, so 2 / size makes it 1.
        let scale = 2 / Float(Self.size)
        for (bar, bins) in ranges.enumerated() {
            var peak: Float = 0
            if !bins.isEmpty { vDSP_maxv(magnitude + bins.lowerBound, 1, &peak, vDSP_Length(bins.count)) }
            let level = (20 * log10f(peak * scale) + 60) / 60
            out[bar] = level.isFinite ? min(max(level, 0), 1) : 0
        }
    }

    /// Log-spaced bar edges from 40 Hz to 16 kHz, or to the Nyquist frequency when that is lower. A range starts where the previous one ended and holds at least one bin, so the low bars take successive single bins. Bin 0 (DC and Nyquist) is never used.
    static func binRanges(sampleRate: Double) -> [Range<Int>] {
        let (low, high) = (40.0, min(16_000.0, sampleRate / 2))
        let binWidth = sampleRate / Double(size)
        var start = max(Int((low / binWidth).rounded()), 1)
        return (1...bars).map { i in
            let edge = low * pow(high / low, Double(i) / Double(bars))
            let end = min(max(Int((edge / binWidth).rounded()), start + 1), size / 2)
            defer { start = end }
            return start..<end
        }
    }

    /// Rises at once, falls at 1.5 per second whatever the frame rate: a full bar empties in about 0.7 s.
    static func fall(previous: Float, target: Float, dt: Double) -> Float {
        target >= previous ? target : max(target, previous - 1.5 * Float(dt))
    }
}
