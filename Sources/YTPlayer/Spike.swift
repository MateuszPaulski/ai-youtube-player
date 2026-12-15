@preconcurrency import AVFoundation
import AVKit
import AppKit
import CoreMedia
import Accelerate
import Foundation
import MediaToolbox
import YouTubeKit

/// Throwaway spike: `-spike <id> [-spikeMode list|single|compose|hls] [-spikeSeek <sec>] [-spikeCodec avc1|av1|any] [-spikeTimeout <sec>]`
final class TapStats: @unchecked Sendable {
    private let lock = NSLock()
    private var prepared = "NOT PREPARED"
    private var calls = 0, frames = 0, minFrames = Int.max, maxFrames = 0
    private var first: Date?, last: Date?
    private var peakAll: Float = 0
    private var nonZeroCalls = 0
    private var lines: [String] = []
    private var latest = [Float](repeating: 0, count: 2048)
    private(set) var sampleRate = 44100.0
    private var isFloat = true, bits = 32, channels = 2, interleaved = false

    func prepare(maxFrames mf: Int, asbd: AudioStreamBasicDescription) {
        lock.lock(); defer { lock.unlock() }
        sampleRate = asbd.mSampleRate
        isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        interleaved = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        bits = Int(asbd.mBitsPerChannel)
        channels = Int(asbd.mChannelsPerFrame)
        prepared = "sampleRate=\(asbd.mSampleRate) channels=\(asbd.mChannelsPerFrame) float=\(isFloat) bits=\(asbd.mBitsPerChannel) interleaved=\(interleaved) formatID=\(asbd.mFormatID) flags=\(asbd.mFormatFlags) bytesPerFrame=\(asbd.mBytesPerFrame) maxFrames=\(mf)"
    }

    func process(frames n: Int, list: UnsafeMutableAudioBufferListPointer) {
        var peak: Float = 0
        var sumSq = 0.0
        var count = 0
        var copy = [Float](repeating: 0, count: 2048)
        let lock = self.lock
        lock.lock(); let isFloat = self.isFloat, bits = self.bits, channels = self.channels, interleaved = self.interleaved; lock.unlock()
        for (bi, b) in list.enumerated() {
            guard let data = b.mData else { continue }
            let chans = interleaved ? channels : 1
            let total = Int(b.mDataByteSize) / (bits / 8)
            for i in 0..<total {
                let v: Float
                if isFloat && bits == 32 { v = data.assumingMemoryBound(to: Float.self)[i] }
                else if bits == 16 { v = Float(data.assumingMemoryBound(to: Int16.self)[i]) / 32768 }
                else { v = 0 }
                peak = max(peak, abs(v)); sumSq += Double(v * v); count += 1
                if bi == 0, i % chans == 0, i / chans < 2048 { copy[i / chans] = v }
            }
        }
        let rms = count > 0 ? Float((sumSq / Double(count)).squareRoot()) : 0
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        if first == nil { first = now }
        last = now
        calls += 1; frames += n; minFrames = min(minFrames, n); maxFrames = max(maxFrames, n)
        peakAll = max(peakAll, peak)
        if peak > 0 { nonZeroCalls += 1; latest = copy }
        if calls <= 3 || calls % 40 == 0, lines.count < 12 {
            lines.append("call#\(calls) frames=\(n) buffers=\(list.count) rms=\(String(format: "%.5f", rms)) peak=\(String(format: "%.5f", peak))")
        }
    }

    func snapshot() -> [Float] { lock.lock(); defer { lock.unlock() }; return latest }

    func report() -> [String] {
        lock.lock(); defer { lock.unlock() }
        let dur = (first != nil && last != nil) ? last!.timeIntervalSince(first!) : 0
        var out = ["SPIKE tap prepare: \(prepared)",
                   "SPIKE tap summary: calls=\(calls) nonZeroCalls=\(nonZeroCalls) totalFrames=\(frames) framesPerCall(min/max/avg)=\(calls > 0 ? minFrames : 0)/\(maxFrames)/\(calls > 0 ? frames / calls : 0) callsPerSec=\(String(format: "%.1f", dur > 0 ? Double(calls) / dur : 0)) peakOverall=\(String(format: "%.5f", peakAll))"]
        out += lines.map { "SPIKE tap sample \($0)" }
        return out
    }

    func bands(_ x: [Float]) -> [Float] {
        let n = 2048, log2n = vDSP_Length(11)
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return [] }
        defer { vDSP_destroy_fftsetup(setup) }
        var win = [Float](repeating: 0, count: n)
        vDSP_hann_window(&win, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        var xw = [Float](repeating: 0, count: n)
        vDSP_vmul(x, 1, win, 1, &xw, 1, vDSP_Length(n))
        var re = [Float](repeating: 0, count: n / 2), im = [Float](repeating: 0, count: n / 2)
        var mags = [Float](repeating: 0, count: n / 2)
        re.withUnsafeMutableBufferPointer { rp in
            im.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                xw.withUnsafeBufferPointer { xp in
                    xp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(n / 2)) }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(kFFTDirection_Forward))
                vDSP_zvabs(&split, 1, &mags, 1, vDSP_Length(n / 2))
            }
        }
        let edges: [Double] = [0, 150, 300, 600, 1200, 2400, 4800, 9600, 22050]
        let binHz = sampleRate / Double(n)
        return (0..<8).map { b in
            let lo = max(1, Int(edges[b] / binHz)), hi = max(lo + 1, min(n / 2, Int(edges[b + 1] / binHz)))
            return mags[lo..<hi].reduce(0, +) / Float(hi - lo) / Float(n)
        }
    }
}

func makeTap(stats: TapStats) -> MTAudioProcessingTap? {
    var callbacks = MTAudioProcessingTapCallbacks(
        version: kMTAudioProcessingTapCallbacksVersion_0,
        clientInfo: Unmanaged.passUnretained(stats).toOpaque(),
        init: { _, clientInfo, storageOut in storageOut.pointee = clientInfo },
        finalize: { _ in },
        prepare: { tap, maxFrames, fmt in
            Unmanaged<TapStats>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue().prepare(maxFrames: Int(maxFrames), asbd: fmt.pointee)
        },
        unprepare: { _ in },
        process: { tap, frames, _, bufferList, framesOut, flagsOut in
            let st = MTAudioProcessingTapGetSourceAudio(tap, frames, bufferList, flagsOut, nil, framesOut)
            guard st == noErr else { return }
            Unmanaged<TapStats>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue().process(frames: Int(framesOut.pointee), list: UnsafeMutableAudioBufferListPointer(bufferList))
        })
    var tap: MTAudioProcessingTap?
    let st = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PreEffects, &tap)
    guard st == noErr, let tap else { Log.event("SPIKE tap create failed status=\(st)"); return nil }
    return tap
}

/// Diagnostic: serves AVFoundation's byte-range requests with BOUNDED ranges (googlevideo throttles open-ended ones).
final class RangeProxy: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    let real: URL
    var total: Int64 = 0
    var contentType = "public.mpeg-4"
    var requests = 0, bytes: Int64 = 0
    var arg_cap: Int64 = Int64.max / 4
    let lock = NSLock()
    init(real: URL) { self.real = real }

    func fetch(_ lo: Int64, _ hi: Int64) async throws -> (Data, HTTPURLResponse) {
        var r = URLRequest(url: real)
        r.setValue("bytes=\(lo)-\(hi)", forHTTPHeaderField: "Range")
        let (d, resp) = try await URLSession.shared.data(for: r)
        let h = resp as! HTTPURLResponse
        lock.withLock { requests += 1; bytes += Int64(d.count) }
        return (d, h)
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource req: AVAssetResourceLoadingRequest) -> Bool {
        Task.detached { [self] in
            do {
                if let ci = req.contentInformationRequest {
                    let (_, h) = try await fetch(0, 1)
                    if let cr = h.value(forHTTPHeaderField: "Content-Range"), let t = cr.split(separator: "/").last, let n = Int64(t) { total = n }
                    let ct = h.value(forHTTPHeaderField: "Content-Type") ?? ""
                    contentType = ct.hasPrefix("audio/mp4") ? "com.apple.m4a-audio" : "public.mpeg-4"
                    ci.contentType = contentType; ci.contentLength = total; ci.isByteRangeAccessSupported = true
                }
                if let dr = req.dataRequest {
                    var pos = dr.requestedOffset
                    let cap: Int64 = arg_cap
                    let end = min(dr.requestsAllDataToEndOfResource ? total : min(total, dr.requestedOffset + Int64(dr.requestedLength)), dr.requestedOffset + cap)
                    while pos < end, !req.isCancelled {
                        let hi = min(end, pos + 2_000_000) - 1
                        let (d, _) = try await fetch(pos, hi)
                        dr.respond(with: d)
                        pos += Int64(d.count)
                        if d.isEmpty { break }
                    }
                }
                if !req.isCancelled { req.finishLoading() }
            } catch { req.finishLoading(with: error) }
        }
        return true
    }
}

@MainActor
final class Spike {
    static let shared = Spike()

    private let args = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
    private var window: NSWindow?
    private var player: AVPlayer?
    private var t0 = Date()
    private var ticker: Timer?
    private var tapStats: TapStats?

    static var requestedID: String? { (UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["spike"] as? String) }

    private func arg(_ k: String) -> String? { args[k] as? String }

    private func processStart() -> Date {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&mib, 4, &info, &size, nil, 0)
        let tv = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: TimeInterval(tv.tv_sec) + TimeInterval(tv.tv_usec) / 1_000_000)
    }

    private func since(_ d: Date) -> String { String(format: "%.2fs", Date().timeIntervalSince(d)) }

    func fail(_ msg: String) -> Never {
        Log.event("SPIKE FAIL: \(msg)")
        exit(2)
    }

    func start() {
        guard let id = Self.requestedID else { return }
        t0 = processStart()
        let timeout = Double(arg("spikeTimeout") ?? "") ?? 40
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [self] in
            fail("timeout after \(timeout)s since process start")
        }
        let mode = arg("spikeMode") ?? "single"
        Log.event("SPIKE start id=\(id) mode=\(mode) pid=\(getpid()) sinceLaunch=\(since(t0))")
        Task { @MainActor in
            do { try await run(id: id, mode: mode) } catch { fail("\(type(of: error)) \(error) | \(error.localizedDescription)") }
        }
    }

    // MARK: extraction

    nonisolated private static func fetch(id: String) async throws -> ([YouTubeKit.Stream], [Livestream], TimeInterval, TimeInterval) {
        let yt = YouTube(videoID: id, methods: [.local])
        let t = Date()
        let streams = try await yt.streams
        let took = Date().timeIntervalSince(t)
        let t2 = Date()
        var ls: [Livestream] = []
        do { ls = try await yt.livestreams } catch { Log.event("SPIKE livestreams error=\(error)") }
        return (streams, ls, took, Date().timeIntervalSince(t2))
    }

    private func attachTap(_ item: AVPlayerItem) async throws {
        let stats = TapStats()
        guard let track = try await item.asset.loadTracks(withMediaType: .audio).first else { fail("no audio track for tap") }
        guard let tap = makeTap(stats: stats) else { fail("tap creation failed") }
        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        item.audioMix = mix
        tapStats = stats
        Log.event("SPIKE tap attached (PreEffects) to item audio track id=\(track.trackID)")
    }

    private var proxies: [RangeProxy] = []

    private func attachTapLateHLS(_ item: AVPlayerItem, player p: AVPlayer) async throws {
        p.play()
        for _ in 0..<80 { if item.status == .readyToPlay { break }; try await Task.sleep(nanoseconds: 100_000_000) }
        let at = try await item.asset.loadTracks(withMediaType: .audio)
        Log.event("SPIKE hls late: status=\(item.status.rawValue) asset audio tracks=\(at.count) item.tracks=\(item.tracks.count) item audio assetTrack=\(item.tracks.compactMap { $0.assetTrack }.filter { $0.mediaType == .audio }.count)")
        let stats = TapStats()
        guard let tap = makeTap(stats: stats) else { fail("tap creation failed") }
        let params: AVMutableAudioMixInputParameters
        if let t = at.first ?? item.tracks.compactMap({ $0.assetTrack }).first(where: { $0.mediaType == .audio }) { params = AVMutableAudioMixInputParameters(track: t) } else { params = AVMutableAudioMixInputParameters(); Log.event("SPIKE hls late: using trackless params (trackID invalid)") }
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix(); mix.inputParameters = [params]
        item.audioMix = mix
        tapStats = stats
        Log.event("SPIKE tap attached late to HLS item")
    }

    private func makeAsset(_ url: URL) -> AVURLAsset {
        if arg("spikeProxy") != nil, url.path.contains("videoplayback"), url.absoluteString.contains("ratebypass") == false {
            let proxy = RangeProxy(real: url)
            if let c = Int64(arg("spikeCap") ?? "") { proxy.arg_cap = c }
            proxies.append(proxy)
            let a = AVURLAsset(url: URL(string: "ytproxy://spike/\(proxies.count)")!)
            a.resourceLoader.setDelegate(proxy, queue: DispatchQueue(label: "spike.loader"))
            return a
        }
        var opts: [String: Any] = [:]
        if let ua = arg("spikeUA") { opts[AVURLAssetHTTPUserAgentKey] = ua }
        return AVURLAsset(url: url, options: opts.isEmpty ? nil : opts)
    }

    private func tag(_ s: YouTubeKit.Stream) -> String {
        URLComponents(url: s.url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "itag" })?.value ?? "?"
    }

    private func extract(id: String) async throws -> ([YouTubeKit.Stream], [Livestream]) {
        let (streams, ls, took, lsTook) = try await Self.fetch(id: id)
        Log.event("SPIKE livestreams count=\(ls.count) took=\(String(format: "%.2f", lsTook))s \(ls.map { "\($0.streamType) \($0.url.absoluteString.prefix(120))" })")
        Log.event("SPIKE extraction took \(String(format: "%.2f", took))s streams=\(streams.count)")
        for s in streams.sorted(by: { ($0.videoResolution ?? 0, $0.bitrate ?? 0) < ($1.videoResolution ?? 0, $1.bitrate ?? 0) }) {
            Log.event("SPIKE stream itag=\(tag(s)) video=\(s.includesVideoTrack) audio=\(s.includesAudioTrack) res=\(s.videoResolution.map(String.init) ?? "-") vcodec=\(s.videoCodec.map { "\($0)" } ?? "-") acodec=\(s.audioCodec.map { "\($0)" } ?? "-") bitrate=\(s.bitrate ?? -1) avgBitrate=\(s.averageBitrate ?? -1) ext=\(s.fileExtension.rawValue) natively=\(s.isNativelyPlayable) availableIn=\(String(format: "%.1f", s.availableAt.timeIntervalSinceNow))s expire=\(expiry(s.url))")
        }
        return (streams, ls)
    }

    private func expiry(_ url: URL) -> String {
        guard let e = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "expire" })?.value, let secs = TimeInterval(e) else { return "none" }
        return "\(e)(in \(Int(Date(timeIntervalSince1970: secs).timeIntervalSinceNow))s)"
    }

    private func host(_ url: URL) -> String { url.host ?? "?" }

    private func probeHTTP(_ s: YouTubeKit.Stream) async {
        var r = URLRequest(url: s.url)
        r.setValue("bytes=0-1048575", forHTTPHeaderField: "Range")
        let th = Date()
        do {
            let (data, resp) = try await URLSession.shared.data(for: r)
            let h = resp as? HTTPURLResponse
            Log.event("SPIKE http itag=\(tag(s)) status=\(h?.statusCode ?? -1) type=\(h?.value(forHTTPHeaderField: "Content-Type") ?? "-") range=\(h?.value(forHTTPHeaderField: "Content-Range") ?? "-") host=\(host(s.url)) bytes=\(data.count) in=\(since(th)) c=\(URLComponents(url: s.url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "c" })?.value ?? "-") ua=\(r.value(forHTTPHeaderField: "User-Agent") ?? "default")")
        } catch { Log.event("SPIKE http itag=\(tag(s)) error=\(error)") }
    }

    private func fourcc(_ t: FourCharCode) -> String {
        String(bytes: [UInt8((t >> 24) & 255), UInt8((t >> 16) & 255), UInt8((t >> 8) & 255), UInt8(t & 255)], encoding: .macOSRoman) ?? "?"
    }

    private func probeAVAsset(_ s: YouTubeKit.Stream) async {
        let t = Date()
        let asset = makeAsset(s.url)
        do {
            let playable = try await asset.load(.isPlayable)
            let tracks = try await asset.loadTracks(withMediaType: .video) + asset.loadTracks(withMediaType: .audio)
            var out: [String] = []
            for tr in tracks { out.append(await describe(track: tr)) }
            let dur = try await asset.load(.duration)
            var trs: [String] = []
            for tr in tracks { let r = try await tr.load(.timeRange); trs.append("\(tr.mediaType.rawValue) range=\(String(format: "%.2f", r.start.seconds))+\(String(format: "%.2f", r.duration.seconds))") }
            Log.event("SPIKE avasset-duration itag=\(tag(s)) assetDuration=\(String(format: "%.2f", dur.seconds)) trackRanges=\(trs)")
            Log.event("SPIKE avasset itag=\(tag(s)) isPlayable=\(playable) loaded=\(since(t)) tracks=[\(out.joined(separator: " | "))]")
        } catch { Log.event("SPIKE avasset itag=\(tag(s)) error=\(error)") }
    }

    private func describe(track tr: AVAssetTrack) async -> String {
        do {
            let (fds, size, fps, rate) = try await tr.load(.formatDescriptions, .naturalSize, .nominalFrameRate, .estimatedDataRate)
            var codec = "-"
            var extra = ""
            if let fd = fds.first {
                codec = fourcc(CMFormatDescriptionGetMediaSubType(fd))
                if tr.mediaType == .audio, let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd)?.pointee {
                    extra = " sampleRate=\(asbd.mSampleRate) channels=\(asbd.mChannelsPerFrame)"
                }
            }
            return "\(tr.mediaType.rawValue) codec=\(codec) size=\(Int(size.width))x\(Int(size.height)) fps=\(String(format: "%.2f", fps)) estDataRate=\(Int(rate))\(extra)"
        } catch { return "\(tr.mediaType.rawValue) error=\(error)" }
    }

    // MARK: modes

    private func run(id: String, mode: String) async throws {
        let (streams, ls) = try await extract(id: id)
        let natively = streams.filter { $0.isNativelyPlayable }
        if arg("spikeDump") != nil {
            let dump = NSTemporaryDirectory() + "urls.txt"
            try? (streams.map { "\(tag($0)) \($0.url.absoluteString)" } + ls.map { "hls \($0.url.absoluteString)" }).joined(separator: "\n").write(toFile: dump, atomically: true, encoding: .utf8)
            Log.event("SPIKE dumped URLs to \(dump)")
        }

        switch mode {
        case "list":
            let only = (arg("spikeItags") ?? "").split(separator: ",").map(String.init)
            for s in streams.filter({ $0.includesAudioTrack && !$0.includesVideoTrack }) + natively.filter({ $0.includesVideoTrack }) where only.isEmpty || only.contains(tag(s)) {
                await probeAVAsset(s)
            }
            for s in streams.filter({ !$0.includesVideoTrack }).prefix(3) + natively.sorted(by: { ($0.videoResolution ?? 0) > ($1.videoResolution ?? 0) }).prefix(3) {
                await probeHTTP(s)
            }
            Log.event("SPIKE OK list")
            exit(0)
        case "hls":
            guard let l = ls.first else { fail("no HLS manifest for this video") }
            let hitem = AVPlayerItem(url: l.url)
            hitem.preferredMaximumResolution = CGSize(width: 3840, height: 2160)
            if arg("spikeTap") != nil { let tp = AVPlayer(playerItem: hitem); tp.volume = 0; try await attachTapLateHLS(hitem, player: tp); tp.pause() }
            play(item: hitem, label: "hls", streamURLs: [l.url])
        case "single":
            let muxed = natively.filter { $0.includesVideoAndAudioTrack }
            let forced = arg("spikeItag")
            guard let best = (forced != nil ? streams.first(where: { tag($0) == forced }) : muxed.max(by: { ($0.videoResolution ?? 0, $0.bitrate ?? 0) < ($1.videoResolution ?? 0, $1.bitrate ?? 0) })) else { fail("no natively playable muxed stream") }
            Log.event("SPIKE chose single itag=\(tag(best)) res=\(best.videoResolution ?? -1)")
            try await wait(best)
            let item = AVPlayerItem(asset: makeAsset(best.url))
            if arg("spikeTap") != nil { try await attachTap(item) }
            play(item: item, label: "single itag=\(tag(best))", streamURLs: [best.url])
        case "audio":
            let forced = arg("spikeItag")
            let pool = streams.filter { $0.includesAudioTrack && !$0.includesVideoTrack }
            guard let a = (forced != nil ? pool.first(where: { tag($0) == forced }) : natively.filter({ n in pool.contains(where: { $0.url == n.url }) }).max(by: { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) })) else { fail("no audio stream (forced=\(forced ?? "-"))") }
            Log.event("SPIKE chose audio itag=\(tag(a)) codec=\(String(describing: a.audioCodec)) bitrate=\(a.bitrate ?? -1) natively=\(a.isNativelyPlayable)")
            let item = AVPlayerItem(asset: makeAsset(a.url))
            if arg("spikeTap") != nil { try await attachTap(item) }
            play(item: item, label: "audio itag=\(tag(a))", streamURLs: [a.url])
        case "compose":
            let codecPref = arg("spikeCodec") ?? "any"
            let videos = natively.filter { $0.includesVideoTrack && !$0.includesAudioTrack && $0.fileExtension == .mp4 }
                .filter { s in
                    switch (codecPref, s.videoCodec) {
                    case ("avc1", .avc1?), ("av1", .av1?): return true
                    case ("any", _): return true
                    default: return false
                    }
                }
            let audios = natively.filter { $0.includesAudioTrack && !$0.includesVideoTrack && $0.fileExtension == .m4a }
            guard let v = videos.max(by: { ($0.videoResolution ?? 0, $0.bitrate ?? 0) < ($1.videoResolution ?? 0, $1.bitrate ?? 0) }) else { fail("no video-only mp4 stream (codec=\(codecPref))") }
            guard let a = audios.max(by: { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) }) else { fail("no audio-only m4a stream") }
            Log.event("SPIKE chose video itag=\(tag(v)) res=\(v.videoResolution ?? -1) codec=\(String(describing: v.videoCodec)) + audio itag=\(tag(a)) bitrate=\(a.bitrate ?? -1)")
            try await wait(v); try await wait(a)
            let tc = Date()
            let va = makeAsset(v.url), aa = makeAsset(a.url)
            let comp = AVMutableComposition()
            let vTrack = try await va.loadTracks(withMediaType: .video).first
            let aTrack = try await aa.loadTracks(withMediaType: .audio).first
            guard let vTrack, let aTrack else { fail("missing track v=\(vTrack != nil) a=\(aTrack != nil)") }
            let vDur = try await va.load(.duration), aDur = try await aa.load(.duration)
            let dur = CMTimeMinimum(vDur, aDur)
            Log.event("SPIKE composition assets loaded in \(since(tc)) videoDuration=\(vDur.seconds) audioDuration=\(aDur.seconds)")
            let range = CMTimeRange(start: .zero, duration: dur)
            try comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)?.insertTimeRange(range, of: vTrack, at: .zero)
            try comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)?.insertTimeRange(range, of: aTrack, at: .zero)
            Log.event("SPIKE composition built in \(since(tc))")
            let citem = AVPlayerItem(asset: comp)
            if arg("spikeTap") != nil { try await attachTap(citem) }
            play(item: citem, label: "compose v=\(tag(v)) a=\(tag(a))", streamURLs: [v.url, a.url])
        default:
            fail("unknown mode \(mode)")
        }
    }

    private func wait(_ s: YouTubeKit.Stream) async throws {
        let t = Date()
        let d = s.availableAt.timeIntervalSinceNow
        try await s.waitUntilAvailable()
        Log.event("SPIKE waitUntilAvailable itag=\(tag(s)) wasPending=\(String(format: "%.1f", max(d, 0)))s waited=\(since(t))")
    }

    // MARK: playback

    private func play(item: AVPlayerItem, label: String, streamURLs: [URL]) {
        let p = AVPlayer(playerItem: item)
        p.volume = 0
        player = p
        let view = AVPlayerView(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
        view.player = p
        view.controlsStyle = .none
        let w = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        w.contentView = view
        w.title = "spike"
        w.makeKeyAndOrderFront(nil)
        window = w
        let tPlay = Date()
        p.play()
        Log.event("SPIKE play label=\(label) sinceLaunch=\(since(t0)) url0=\(host(streamURLs[0]))")

        let seekTarget = Double(arg("spikeSeek") ?? "")
        var firstPlaying: Date?
        var base: Double?
        var seekStarted: Date?
        var seeked = false
        var done = false
        var lastLog = Date()

        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [self] _ in
            MainActor.assumeIsolated {
                if let err = item.error { Log.event("SPIKE item error=\(err) \((err as NSError).userInfo)"); fail("AVPlayerItem.error \(err.localizedDescription)") }
                if item.status == .failed { fail("item failed") }
                let t = p.currentTime().seconds
                if Date().timeIntervalSince(lastLog) > 3 {
                    lastLog = Date()
                    Log.event("SPIKE state status=\(p.timeControlStatus.rawValue) reason=\(p.reasonForWaitingToPlay?.rawValue ?? "-") t=\(String(format: "%.2f", t)) itemStatus=\(item.status.rawValue) size=\(Int(item.presentationSize.width))x\(Int(item.presentationSize.height)) indicated=\(Int(item.accessLog()?.events.last?.indicatedBitrate ?? 0))")
                }
                guard p.timeControlStatus == .playing else { return }
                if firstPlaying == nil {
                    firstPlaying = Date()
                    base = t
                    Log.event("SPIKE first playing: sinceLaunch=\(since(t0)) sincePlayCall=\(since(tPlay)) t=\(String(format: "%.2f", t))")
                }
                guard !done, let base else { return }
                if let seekTarget {
                    if !seeked, t - base >= 2 {
                        let ss = Date()
                        seeked = true; seekStarted = ss
                        Log.event("SPIKE advanced 2s (t=\(String(format: "%.2f", t))); seeking to \(seekTarget)")
                        p.seek(to: CMTime(seconds: seekTarget, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { ok in
                            MainActor.assumeIsolated { Log.event("SPIKE seek completion finished=\(ok) after \(self.since(ss))") }
                        }
                        return
                    }
                    if seeked, t >= seekTarget + 2, t < seekTarget + 30 {
                        done = true
                        Log.event("SPIKE seek OK: t=\(String(format: "%.2f", t)) reached \(self.since(seekStarted ?? Date())) after seek call")
                        finish(item: item, p: p)
                    }
                } else if t - base >= (Double(arg("spikeHold") ?? "") ?? (tapStats != nil ? 5 : 2)) {
                    done = true
                    finish(item: item, p: p)
                }
            }
        }
    }

    private func finish(item: AVPlayerItem, p: AVPlayer) {
        ticker?.invalidate()
        Task { @MainActor in
            Log.event("SPIKE advanced: currentTime=\(String(format: "%.2f", p.currentTime().seconds)) sinceLaunch=\(since(t0)) volume=\(p.volume)")
            Log.event("SPIKE presentationSize=\(Int(item.presentationSize.width))x\(Int(item.presentationSize.height)) duration=\(item.duration.seconds)")
            for tr in item.tracks {
                if let at = tr.assetTrack { Log.event("SPIKE item track enabled=\(tr.isEnabled) \(await describe(track: at))") }
            }
            if let ev = item.accessLog()?.events {
                for e in ev { Log.event("SPIKE accessLog indicated=\(Int(e.indicatedBitrate)) observed=\(Int(e.observedBitrate)) avgVideo=\(Int(e.averageVideoBitrate)) avgAudio=\(Int(e.averageAudioBitrate)) stalls=\(e.numberOfStalls) bytes=\(e.numberOfBytesTransferred) uri=\(e.uri.map { String($0.prefix(60)) } ?? "-")") }
            } else { Log.event("SPIKE accessLog none") }
            if let ev = item.errorLog()?.events { for e in ev { Log.event("SPIKE errorLog code=\(e.errorStatusCode) \(e.errorComment ?? "-")") } } else { Log.event("SPIKE errorLog none") }
            if let ts = tapStats {
                for l in ts.report() { Log.event(l) }
                for i in 0..<2 {
                    let b = ts.bands(ts.snapshot())
                    Log.event("SPIKE tap fft#\(i) bands(0-150,150-300,300-600,600-1200,1.2-2.4k,2.4-4.8k,4.8-9.6k,9.6k+)=\(b.map { String(format: "%.5f", $0) })")
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
            }
            for px in proxies { Log.event("SPIKE proxy requests=\(px.requests) bytes=\(px.bytes) total=\(px.total)") }
            Log.event("SPIKE OK")
            exit(0)
        }
    }
}
