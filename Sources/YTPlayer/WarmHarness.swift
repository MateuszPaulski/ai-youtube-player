@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import QuartzCore
import YouTubeKit

/// Throwaway start-time harness, headless (no window, no Dock icon, volume 0). Local extraction only.
///
/// - `-warm seq -ids A,B,A [-gap 3] [-retained YES]`: fresh `YouTube` per id; times watch page, `livestreams`, then `streams` on the same instance.
/// - `-warm intent -intent ID [-warmup ID] [-warmAV YES] [-intentAt s] [-commitAfter s] [-prefetch none|buffer|preroll] [-thenStreams YES]`:
///   optional warm-up, then T0 = intent (clipboard / field), HLS-only extraction, optional paused prefetch, commit at T0 + commitAfter.
/// - `-warm cached -id ID[,ID…] [-media hls|audio] [-prefetch …] [-commitAfter s] [-repeat n] [-avWarm ID -avWarmMode load|ready|play]`:
///   play persisted URLs without extracting; round k plays the k-th id (cycling).
///   `-testFile path` replaces every cached URL with a local file (offline smoke test of the player paths).
/// - `-warm solver [-player ID] [-n 3]`: offline solver timing, see `SolverBench`.
/// Common: `-warmURLCache big`, `-warmTimeout s`, `-hold s`, `-fwd s` (preferredForwardBufferDuration).
enum W {
    static var args: [String: Any] { UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain) }
    static var requested: Bool { args["warm"] != nil }
    static func s(_ k: String) -> String? { args[k] as? String }
    static func d(_ k: String) -> Double? { s(k).flatMap(Double.init) }
    static func b(_ k: String) -> Bool { s(k).map { NSString(string: $0).boolValue } ?? false }

    static let launch: Date = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&mib, 4, &info, &size, nil, 0)
        let tv = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: TimeInterval(tv.tv_sec) + TimeInterval(tv.tv_usec) / 1_000_000)
    }()

    static func f(_ x: Double) -> String { String(format: "%.3f", x) }
    static func since(_ d: Date?) -> String { d.map { f(Date().timeIntervalSince($0)) } ?? "-" }

    static func log(_ s: String) {
        let line = "W \(f(Date().timeIntervalSince(launch))) epoch=\(String(format: "%.2f", Date().timeIntervalSince1970)) \(s)\n"
        FileHandle.standardOutput.write(Data(line.utf8))
    }

    /// Process CPU (user + system) in seconds.
    static func cpu() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1_000_000
    }

    /// `expire` is a query item on stream URLs and a path segment on HLS manifest URLs.
    static func expiry(_ url: URL) -> Double? {
        if let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "expire" })?.value { return Double(q) }
        let parts = url.path.split(separator: "/").map(String.init)
        if let i = parts.firstIndex(of: "expire"), i + 1 < parts.count { return Double(parts[i + 1]) }
        return nil
    }

    static func itag(_ url: URL) -> String {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "itag" })?.value ?? "?"
    }

    /// Names only (no values): the URLs carry the client IP.
    static func describe(_ url: URL) -> String {
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) ?? []
        let path = url.path.split(separator: "/").map(String.init)
        let ipPinned = q.contains("ip") || path.contains("ip")
        let exp = expiry(url).map { "\(Int($0 - Date().timeIntervalSince1970))s" } ?? "none"
        return "host=\(url.host ?? "?") len=\(url.absoluteString.count) expiresIn=\(exp) ipPinned=\(ipPinned) pathKeys=\(stride(from: 3, to: path.count, by: 2).map { path[$0] }.prefix(30)) queryKeys=\(q.prefix(30))"
    }
}

struct Extracted: Codable, Sendable {
    var id: String
    var hls: String?
    var audio140: String?
    var availableAt: Double?
    var extractedAt: Double
}

enum Store {
    static var url: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("warm-results.json") }

    static func load() -> [String: Extracted] {
        (try? JSONDecoder().decode([String: Extracted].self, from: Data(contentsOf: url))) ?? [:]
    }

    static func save(_ e: Extracted) {
        var all = load()
        all[e.id] = e
        do { try JSONEncoder().encode(all).write(to: url, options: .atomic); W.log("store saved id=\(e.id) path=\(url.path)") }
        catch { W.log("store ERROR \(error)") }
    }
}

enum Extractor {
    static func timed<T: Sendable>(_ label: String, _ body: () async throws -> T) async throws -> T {
        let w0 = Date(), c0 = W.cpu()
        let r = try await body()
        W.log("phase \(label) wall=\(W.since(w0)) cpu=\(W.f(W.cpu() - c0))")
        return r
    }

    /// `split`: watch page (`checkAvailability`) timed on its own before `livestreams`.
    static func extract(_ yt: YouTube, label: String, split: Bool, streams: Bool) async throws -> Extracted {
        let id = yt.videoID
        let w0 = Date(), c0 = W.cpu()
        if split { try await timed("\(label) id=\(id) watchPage") { try await yt.checkAvailability() } }
        let ls = try await timed("\(label) id=\(id) livestreams") { try await yt.livestreams }
        let hlsAt = Date()
        W.log("hls-ready \(label) id=\(id) sinceStart=\(W.since(w0)) cpu=\(W.f(W.cpu() - c0)) count=\(ls.count) \(ls.first.map { W.describe($0.url) } ?? "NO HLS")")
        var e = Extracted(id: id, hls: ls.first?.url.absoluteString, audio140: nil, availableAt: nil, extractedAt: Date().timeIntervalSince1970)
        if streams {
            let st = try await timed("\(label) id=\(id) streams") { try await yt.streams }
            let audio = st.first { W.itag($0.url) == "140" }
            e.audio140 = audio?.url.absoluteString
            let avail = st.map(\.availableAt).max()
            e.availableAt = avail?.timeIntervalSince1970
            W.log("streams-ready \(label) id=\(id) count=\(st.count) availableAfterHLS=\(avail.map { W.f($0.timeIntervalSince(hlsAt)) } ?? "-") itag140=\(audio.map { W.describe($0.url) } ?? "none")")
        }
        W.log("extract-done \(label) id=\(id) wall=\(W.since(w0)) cpu=\(W.f(W.cpu() - c0))")
        return e
    }

    static func seq(ids: [String], gap: Double, split: Bool, retained: Bool) async {
        var first: [String: YouTube] = [:]
        for (i, id) in ids.enumerated() {
            if i > 0 { try? await Task.sleep(for: .seconds(gap)) }
            let yt = YouTube(videoID: id, methods: [.local])
            if first[id] == nil { first[id] = yt }
            do { Store.save(try await extract(yt, label: "seq#\(i)-fresh", split: split, streams: true)) }
            catch { W.log("ERROR seq#\(i) id=\(id) \(error)") }
        }
        if retained, let id = ids.first, let yt = first[id] {
            _ = try? await extract(yt, label: "seq-retained", split: split, streams: true)
        }
    }

    static func hlsOnly(id: String, label: String) async -> URL? {
        let yt = YouTube(videoID: id, methods: [.local])
        do { return try await extract(yt, label: label, split: false, streams: false).hls.flatMap(URL.init(string:)) }
        catch { W.log("ERROR \(label) id=\(id) \(error)"); return nil }
    }

    /// The shippable order: HLS first (no signature solving), `streams` afterwards on the same instance.
    static func hlsThenStreams(id: String, thenStreams: Bool) async {
        let yt = YouTube(videoID: id, methods: [.local])
        let w0 = Date(), c0 = W.cpu()
        do {
            let ls = try await Extractor.timed("intent id=\(id) livestreams") { try await yt.livestreams }
            W.log("intent hls cpu=\(W.f(W.cpu() - c0)) wall=\(W.since(w0)) \(ls.first.map { W.describe($0.url) } ?? "NO HLS")")
            let url = ls.first?.url
            await MainActor.run { WarmHarness.shared.urlReady(url) }
            if thenStreams {
                let hlsAt = Date()
                let st = try await Extractor.timed("intent id=\(id) streams-after") { try await yt.streams }
                let avail = st.map(\.availableAt).max()
                W.log("intent streams count=\(st.count) availableAfterHLS=\(avail.map { W.f($0.timeIntervalSince(hlsAt)) } ?? "-")")
                await MainActor.run { WarmHarness.shared.streamsDone = true }
            }
        } catch {
            W.log("ERROR intent id=\(id) \(error)")
            await MainActor.run { WarmHarness.shared.urlReady(nil) }
        }
    }
}

@MainActor
final class WarmHarness {
    static let shared = WarmHarness()

    private var player: AVPlayer?
    private var item: AVPlayerItem?
    private var output: AVPlayerItemVideoOutput?
    private var url: URL?
    private var t0: Date?
    private var created: Date?
    private var commitAt: Date?
    private var pendingCommit = false
    private var prerollRequested = false
    private var startSeconds = 0.0
    private var seen: Set<String> = []
    private var ticker: Timer?
    private var round = 1
    private var finishing = false
    var streamsDone = false

    private var prefetch: String { W.s("prefetch") ?? "none" }

    func start() {
        let timeout = W.d("warmTimeout") ?? 60
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { W.log("FAIL timeout \(timeout)s"); exit(3) }
        if W.s("warmURLCache") == "big" {
            URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 512 << 20, directory: nil)
        }
        W.log("start pid=\(getpid()) mode=\(W.s("warm") ?? "-") home=\(NSHomeDirectory()) urlCache(mem=\(URLCache.shared.memoryCapacity >> 20)MB disk=\(URLCache.shared.diskCapacity >> 20)MB used=\(URLCache.shared.currentDiskUsage >> 10)KB)")
        Task { await run() }
    }

    private func run() async {
        switch W.s("warm") {
        case "seq":
            let ids = (W.s("ids") ?? "M7lc1UVf-VE").split(separator: ",").map(String.init)
            await Extractor.seq(ids: ids, gap: W.d("gap") ?? 3, split: W.s("split").map { NSString(string: $0).boolValue } ?? true, retained: W.b("retained"))
            finish()
        case "intent": await intent()
        case "cached": await cached()
        case "solver": SolverBench.run()
        default: W.log("FAIL unknown mode"); exit(2)
        }
    }

    // MARK: scenarios

    private func intent() async {
        if let w = W.s("warmup"), w != "none" {
            let w0 = Date(), c0 = W.cpu()
            let hls = await Extractor.hlsOnly(id: w, label: "warmup")
            W.log("warm-ready id=\(w) wall=\(W.since(w0)) cpu=\(W.f(W.cpu() - c0))")
            if let mode = W.s("warmAV"), let hls { await avWarm(hls, mode: mode) }
        }
        guard let id = W.s("intent") else { return finish() }
        try? await Task.sleep(for: .seconds(W.d("intentAt") ?? 1))
        t0 = Date()
        W.log("T0 intent id=\(id) prefetch=\(prefetch) commitAfter=\(W.d("commitAfter") ?? 2)")
        let thenStreams = W.b("thenStreams")
        Task.detached { await Extractor.hlsThenStreams(id: id, thenStreams: thenStreams) }
        scheduleCommit()
    }

    private func cachedURL(_ id: String, audio: Bool) -> URL {
        if let path = W.s("testFile") { return URL(fileURLWithPath: path) }
        guard let e = Store.load()[id] else { W.log("FAIL no cached entry \(id)"); exit(2) }
        guard let s = audio ? e.audio140 : e.hls, let u = URL(string: s) else { W.log("FAIL entry has no \(audio ? "audio140" : "hls")"); exit(2) }
        if audio, let a = e.availableAt, a > Date().timeIntervalSince1970 { W.log("FAIL audio not available yet"); exit(2) }
        W.log("cached id=\(id) media=\(audio ? "audio140" : "hls") ageSinceExtraction=\(Int(Date().timeIntervalSince1970 - e.extractedAt))s \(W.describe(u))")
        return u
    }

    private func cached() async {
        if let w = W.s("avWarm") { await avWarm(cachedURL(w, audio: false), mode: W.s("avWarmMode") ?? "load") }
        startCachedRound()
    }

    private func startCachedRound() {
        let ids = (W.s("id") ?? "").split(separator: ",").map(String.init)
        guard !ids.isEmpty else { W.log("FAIL -id missing"); exit(2) }
        let u = cachedURL(ids[(round - 1) % ids.count], audio: W.s("media") == "audio")
        t0 = Date()
        urlReady(u)
        scheduleCommit()
    }

    /// Warms AVFoundation and the manifest host with another video: `load` (asset isPlayable), `ready` (item readyToPlay), `play` (0.3 s muted).
    private func avWarm(_ u: URL, mode: String) async {
        let a0 = Date(), c0 = W.cpu()
        let item = AVPlayerItem(asset: AVURLAsset(url: u))
        let p = AVPlayer(playerItem: item)
        p.volume = 0; p.isMuted = true
        switch mode {
        case "load":
            _ = try? await item.asset.load(.isPlayable)
        case "ready":
            while item.status == .unknown { try? await Task.sleep(for: .milliseconds(5)) }
        default:
            let out = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
            item.add(out)
            p.play()
            while p.currentTime().seconds < 0.3, item.status != .failed { try? await Task.sleep(for: .milliseconds(5)) }
        }
        p.pause()
        let bytes = item.accessLog()?.events.reduce(0) { $0 + $1.numberOfBytesTransferred } ?? 0
        W.log("av-warm-done mode=\(mode) status=\(item.status.rawValue) wall=\(W.since(a0)) cpu=\(W.f(W.cpu() - c0)) bytes=\(bytes)")
    }

    private func scheduleCommit() {
        let d = W.d("commitAfter") ?? (W.s("warm") == "cached" ? 0 : 2)
        DispatchQueue.main.asyncAfter(deadline: .now() + d) { MainActor.assumeIsolated { self.commit() } }
    }

    // MARK: player

    func urlReady(_ u: URL?) {
        guard let u else { W.log("FAIL no HLS url"); exit(2) }
        url = u
        mark("url-ready")
        if prefetch != "none" { makePlayer() }
        if pendingCommit { play() }
    }

    private func commit() {
        commitAt = Date()
        let bytes = item?.accessLog()?.events.reduce(0) { $0 + $1.numberOfBytesTransferred } ?? 0
        let buffered = item?.loadedTimeRanges.last.map { W.f($0.timeRangeValue.end.seconds) } ?? "-"
        mark("COMMIT prefetchedBytes=\(bytes) bufferedTo=\(buffered)")
        if url == nil { pendingCommit = true; return }
        play()
    }

    private func makePlayer() {
        guard player == nil, let url else { return }
        let it = AVPlayerItem(url: url)
        if let fwd = W.d("fwd") { it.preferredForwardBufferDuration = fwd }
        let out = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        it.add(out)
        let p = AVPlayer(playerItem: it)
        p.volume = 0
        p.isMuted = true
        item = it; output = out; player = p
        created = Date()
        mark("item-created")
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.005, repeats: true) { _ in MainActor.assumeIsolated { self.tick() } }
    }

    private func play() {
        makePlayer()
        guard let player else { return }
        startSeconds = player.currentTime().seconds.isFinite ? player.currentTime().seconds : 0
        player.play()
        mark("play-called")
    }

    private func tick() {
        guard let player, let item, let output else { return }
        if let err = item.error { W.log("FAIL item error=\(err) \((err as NSError).userInfo)"); logs(); exit(2) }
        if item.status == .readyToPlay { mark("item-ready") }
        if item.isPlaybackLikelyToKeepUp { mark("likely-to-keep-up") }
        if prefetch == "preroll", commitAt == nil, !prerollRequested, player.status == .readyToPlay, item.status == .readyToPlay {
            prerollRequested = true
            mark("preroll-called")
            player.preroll(atRate: 1) { finished in
                Task { @MainActor in WarmHarness.shared.mark("preroll-done-\(finished)") }
            }
        }
        let it = output.itemTime(forHostTime: CACurrentMediaTime())
        if output.hasNewPixelBuffer(forItemTime: it), output.copyPixelBuffer(forItemTime: it, itemTimeForDisplay: nil) != nil {
            mark(commitAt == nil ? "frame-before-commit" : "frame-after-commit")
        }
        guard commitAt != nil else { return }
        if player.timeControlStatus == .playing { mark("playing") }
        let t = player.currentTime().seconds
        if t - startSeconds >= 0.1 { mark("advancing") }
        if t - startSeconds >= (W.d("hold") ?? 2), !finishing { roundDone() }
    }

    func mark(_ name: String) {
        guard seen.insert(name).inserted else { return }
        let size = item.map { "\(Int($0.presentationSize.width))x\(Int($0.presentationSize.height))" } ?? "-"
        let br = item?.accessLog()?.events.last.map { Int($0.indicatedBitrate) } ?? 0
        W.log("M round=\(round) \(name) sinceT0=\(W.since(t0)) sinceCommit=\(W.since(commitAt)) sinceItem=\(W.since(created)) size=\(size) indicated=\(br) t=\(player.map { W.f($0.currentTime().seconds) } ?? "-")")
    }

    private func logs() {
        for e in item?.accessLog()?.events ?? [] {
            W.log("access indicated=\(Int(e.indicatedBitrate)) observed=\(Int(e.observedBitrate)) bytes=\(e.numberOfBytesTransferred) startup=\(W.f(e.startupTime)) stalls=\(e.numberOfStalls) segments=\(e.numberOfMediaRequests) uriHost=\(e.uri.flatMap { URL(string: $0)?.host } ?? "-")")
        }
        for e in item?.errorLog()?.events ?? [] { W.log("errorlog status=\(e.errorStatusCode) \(e.errorComment ?? "-")") }
    }

    private func roundDone() {
        finishing = true
        logs()
        if round < Int(W.d("repeat") ?? 1) {
            ticker?.invalidate()
            player?.pause()
            player = nil; item = nil; output = nil
            round += 1
            seen = []; commitAt = nil; prerollRequested = false; finishing = false; pendingCommit = false; url = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { self.startCachedRound() } }
            return
        }
        player?.pause()
        if W.b("thenStreams"), !streamsDone {
            Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in MainActor.assumeIsolated { if self.streamsDone { self.finish() } } }
            return
        }
        finish()
    }

    private func finish() {
        ticker?.invalidate()
        W.log("done cpuTotal=\(W.f(W.cpu())) urlCacheDiskUsed=\(URLCache.shared.currentDiskUsage >> 10)KB")
        // Lingers so an external nettop poll sees the final byte counts.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { exit(0) }
    }
}
