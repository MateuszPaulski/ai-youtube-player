@preconcurrency import AVFoundation
import MediaToolbox
import os

/// Where the audio thread leaves the mono samples, with their position in the track, for the main thread to analyse.
/// `@unchecked` is sound because every field below is touched only while `lock` is held.
final class TapSink: @unchecked Sendable {
    /// Holds the 0.42 s the tap runs ahead of the playhead, plus a window, at 48 kHz with margin.
    private static let ringSize = 32768
    private let lock = OSAllocatedUnfairLock()
    private let ring = UnsafeMutablePointer<Float>.allocate(capacity: ringSize)
    private var timeline = SampleTimeline()
    private var calls = 0
    private var supported = false

    init() { ring.initialize(repeating: 0, count: Self.ringSize) }

    deinit { ring.deallocate() }

    func prepare(sampleRate: Double, supported: Bool) {
        lock.withLockUnchecked {
            timeline.prepare(sampleRate: sampleRate)
            self.supported = supported
        }
    }

    /// Real-time: never blocks, so a slice that finds the lock held is dropped; the next slice's start time then shows the gap.
    func append(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int, start: CMTime, startOfStream: Bool) {
        _ = lock.withLockIfAvailableUnchecked {
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            var frames = frames
            for buffer in buffers { frames = min(frames, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size) }
            guard supported, frames > 0, buffers.count > 0 else { return }
            let first = timeline.append(frames: frames, start: start.isNumeric ? start.seconds : nil, startOfStream: startOfStream)
            let gain = 1 / Float(buffers.count)
            for frame in max(frames - Self.ringSize, 0)..<frames {
                var sum: Float = 0
                for buffer in buffers { if let data = buffer.mData { sum += data.assumingMemoryBound(to: Float.self)[frame] } }
                ring[(first + frame) & (Self.ringSize - 1)] = sum * gain
            }
            calls += 1
        }
    }

    /// Copies the `samples.count` samples centred on `mediaTime` (a position in the track, in seconds), oldest first, and returns their sample rate; nil, with `samples` untouched, when the tap hasn't delivered all of them in one unbroken run.
    func samples(around mediaTime: Double, into samples: inout [Float]) -> Double? {
        lock.withLockUnchecked {
            guard let first = timeline.firstIndex(around: mediaTime, window: samples.count, ringSize: Self.ringSize) else { return nil }
            for i in samples.indices { samples[i] = ring[(first + i) & (Self.ringSize - 1)] }
            return timeline.sampleRate
        }
    }

    /// Copies the newest `samples.count` samples (at most the ring size, oldest first).
    func latest(into samples: inout [Float]) -> (calls: Int, sampleRate: Double, peak: Float) {
        lock.withLockUnchecked {
            let first = timeline.writeIndex - samples.count
            var peak: Float = 0
            for i in samples.indices {
                let value = ring[(first + i) & (Self.ringSize - 1)]
                samples[i] = value
                peak = max(peak, abs(value))
            }
            return (calls, timeline.sampleRate, peak)
        }
    }

    /// Every slice handed over so far and the format's sample rate, for the smoke run's facts.
    var stats: (calls: Int, sampleRate: Double) {
        lock.withLockUnchecked { (calls, timeline.sampleRate) }
    }
}

enum AudioTap {
    /// A pre-volume tap on the track's decoded audio, so the bars keep moving while the player is muted. Nil, with audio still playing, when the tap can't be made.
    static func audioMix(track: AVAssetTrack, sink: TapSink) -> AVAudioMix? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passUnretained(sink).toOpaque(),
            init: tapInit, finalize: tapFinalize, prepare: tapPrepare, unprepare: nil, process: tapProcess)
        var created: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PreEffects, &created)
        guard status == noErr, let tap = created else {
            Log.event("music tap failed status=\(status)")
            return nil
        }
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        return mix
    }
}

// The callbacks are plain functions, never closures inside an actor-isolated type, so they stay nonisolated on the audio thread.
/// The tap takes its own retain on the sink here and gives it back in `tapFinalize`, so the sink can never die before the tap whatever creation does.
private func tapInit(_ tap: MTAudioProcessingTap, _ clientInfo: UnsafeMutableRawPointer?, _ storage: UnsafeMutablePointer<UnsafeMutableRawPointer?>) {
    storage.pointee = clientInfo.map { Unmanaged<TapSink>.fromOpaque($0).retain().toOpaque() }
}

private func tapFinalize(_ tap: MTAudioProcessingTap) {
    Unmanaged<TapSink>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
}

private func tapPrepare(_ tap: MTAudioProcessingTap, _ maxFrames: CMItemCount, _ format: UnsafePointer<AudioStreamBasicDescription>) {
    let format = format.pointee
    let planarFloat = format.mFormatID == kAudioFormatLinearPCM
        && format.mFormatFlags & kAudioFormatFlagIsFloat != 0
        && format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        && format.mBitsPerChannel == 32
    Unmanaged<TapSink>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue().prepare(sampleRate: format.mSampleRate, supported: planarFloat)
}

/// Real-time: audio must flow whatever happens after the source call, and nothing here allocates, blocks or logs.
private func tapProcess(_ tap: MTAudioProcessingTap, _ frames: CMItemCount, _ flags: MTAudioProcessingTapFlags, _ list: UnsafeMutablePointer<AudioBufferList>, _ framesOut: UnsafeMutablePointer<CMItemCount>, _ flagsOut: UnsafeMutablePointer<MTAudioProcessingTapFlags>) {
    var timeRange = CMTimeRange()
    guard MTAudioProcessingTapGetSourceAudio(tap, frames, list, flagsOut, &timeRange, framesOut) == noErr else { return }
    let startOfStream = (flags | flagsOut.pointee) & kMTAudioProcessingTapFlag_StartOfStream != 0
    Unmanaged<TapSink>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue().append(list, frames: framesOut.pointee, start: timeRange.start, startOfStream: startOfStream)
}
