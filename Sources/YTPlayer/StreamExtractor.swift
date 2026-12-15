import Foundation
import YouTubeKit

struct ExtractedStream: Sendable {
    let url: URL
    /// "hls" or "itag18".
    let source: String
}

struct ExtractError: Error {
    let message: String
}

/// The only file that imports YouTubeKit.
enum StreamExtractor {
    /// Reads the video's own page and YouTube's player endpoints from this machine only; never the library's remote mode, which would send the video id to a third-party server.
    /// The HLS manifest comes from `livestreams`, which skips the ~4 s of JavaScript signature solving that `streams` does; `streams` runs only when there is no manifest.
    @concurrent static func extract(id: String) async throws -> ExtractedStream {
        let started = ContinuousClock.now
        do {
            let youTube = YouTube(videoID: id, methods: [.local])
            try await youTube.checkAvailability()
            let stream: ExtractedStream
            if let hls = try await youTube.livestreams.first(where: { $0.streamType == .hls }) {
                stream = ExtractedStream(url: hls.url, source: "hls")
            } else {
                Log.event("extract slow path: no HLS stream, reading the stream list")
                // Sequential on the same instance: the two getters must never run concurrently.
                let muxed = try await youTube.streams.first { StreamURL.itag($0.url) == 18 }
                guard let muxed else { throw YouTubeKitError.extractError }
                try await muxed.waitUntilAvailable()
                stream = ExtractedStream(url: muxed.url, source: "itag18")
            }
            guard StreamURL.isPlayable(stream.url) else { throw YouTubeKitError.extractError }
            Log.event(String(format: "extract took=%.2fs source=%@", seconds(since: started), stream.source))
            return stream
        } catch {
            let kind = (error as? YouTubeKitError)?.rawValue
            let nsError = error as NSError
            Log.event(String(format: "extract failed after %.2fs: %@", seconds(since: started), kind ?? "\(nsError.domain) \(nsError.code)"))
            throw ExtractError(message: PlaybackRules.extractMessage(kind: kind, isNetworkError: error is URLError))
        }
    }

    private static func seconds(since start: ContinuousClock.Instant) -> Double {
        let elapsed = start.duration(to: .now).components
        return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
    }
}
