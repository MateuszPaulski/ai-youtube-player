@preconcurrency import AVFoundation
import MediaToolbox
import os

/// Where the audio thread leaves the newest mono samples for the main thread to analyse.
/// `@unchecked` is sound because every field below is touched only while `lock` is held.
final class TapSink: @unchecked Sendable {
    private static let ringSize = 8192
    private let lock = OSAllocatedUnfairLock()
    private let ring = UnsafeMutablePointer<Float>.allocate(capacity: ringSize)
    private var writeIndex = 0
    private var calls = 0
    private var sampleRate = 0.0
    private var supported = false

    init() { ring.initialize(repeating: 0, count: Self.ringSize) }

    deinit { ring.deallocate() }

    func prepare(sampleRate: Double, supported: Bool) {
        lock.withLockUnchecked {
            self.sampleRate = sampleRate
            self.supported = supported
        }
    }

    /// Real-time: never blocks, so a slice that finds the lock held is dropped.
    func append(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        _ = lock.withLockIfAvailableUnchecked {
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            var frames = frames
            for buffer in buffers { frames = min(frames, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size) }
            guard supported, frames > 0, buffers.count > 0 else { return }
            let gain = 1 / Float(buffers.count)
            for frame in max(frames - Self.ringSize, 0)..<frames {
                var sum: Float = 0
                for buffer in buffers { if let data = buffer.mData { sum += data.assumingMemoryBound(to: Float.self)[frame] } }
                ring[writeIndex & (Self.ringSize - 1)] = sum * gain
                writeIndex &+= 1
            }
            calls += 1
        }
    }

    /// Copies the newest `samples.count` samples (at most the ring size, oldest first).
    func latest(into samples: inout [Float]) -> (calls: Int, sampleRate: Double, peak: Float) {
        lock.withLockUnchecked {
            let first = writeIndex - samples.count
            var peak: Float = 0
            for i in samples.indices {
                let value = ring[(first + i) & (Self.ringSize - 1)]
                samples[i] = value
                peak = max(peak, abs(value))
            }
            return (calls, sampleRate, peak)
        }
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
    guard MTAudioProcessingTapGetSourceAudio(tap, frames, list, flagsOut, nil, framesOut) == noErr else { return }
    Unmanaged<TapSink>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue().append(list, frames: framesOut.pointee)
}
