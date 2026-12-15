@preconcurrency import AVFoundation
import AppKit
import CoreMedia
import ImageIO
import SwiftUI
import WebKit
import YouTubeKit

/// Throwaway start-time harness, never part of the product:
/// `-handover <videoID> -hoMode dry|embed|poster [-hoNative standin|youtube|none] [-hoExtractAt 5] [-hoLead 2] [-hoHold 2.5] [-hoOrder timed|naive] [-hoDeadline 45]`.
/// Every launch is invisible, silent and focus-free: prohibited activation policy, alpha-0 click-through window, muted page, AVPlayer volume 0.
/// `-hoNative youtube` is the only path that sends extraction requests; the default stand-in is Apple's public example stream.
/// `-hoVisible YES [-hoAudible YES] [-hoSwap cut|fade] [-hoMatchLoudness YES]` is for a person to watch and hear the swap; that path has never been run.
enum HostClock {
    static func now() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    /// Wall-clock epoch seconds minus host seconds, from the tightest of a few paired reads.
    static func epochMinusHost() -> Double {
        var best = (width: Double.infinity, offset: 0.0)
        for _ in 0..<4 {
            let a = now(), e = Date().timeIntervalSince1970, b = now()
            if b - a < best.width { best = (b - a, e - (a + b) / 2) }
        }
        return best.offset
    }
}

struct LineFit {
    let x0: Double, y0: Double, slope: Double, rms: Double, n: Int

    init?(_ pts: [(x: Double, y: Double)]) {
        guard pts.count >= 4 else { return nil }
        let count = Double(pts.count)
        let mx = pts.reduce(0) { $0 + $1.x } / count, my = pts.reduce(0) { $0 + $1.y } / count
        var sxx = 0.0, sxy = 0.0
        for p in pts { sxx += (p.x - mx) * (p.x - mx); sxy += (p.x - mx) * (p.y - my) }
        guard sxx > 0, sxy != 0 else { return nil }
        let s = sxy / sxx
        var ss = 0.0
        for p in pts { let r = p.y - (my + s * (p.x - mx)); ss += r * r }
        x0 = mx; y0 = my; slope = s; rms = (ss / count).squareRoot(); n = pts.count
    }

    func y(at x: Double) -> Double { y0 + slope * (x - x0) }
    func x(for y: Double) -> Double { x0 + (y - y0) / slope }
}

/// Values in seconds, printed in milliseconds.
func msStats(_ xs: [Double]) -> String {
    guard let lo = xs.min(), let hi = xs.max() else { return "n=0" }
    let count = Double(xs.count), mean = xs.reduce(0, +) / count
    let sd = (xs.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / count).squareRoot()
    return String(format: "n=%d mean=%.1fms sd=%.1f min=%.1f max=%.1f", xs.count, mean * 1000, sd * 1000, lo * 1000, hi * 1000)
}

final class MetricsDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var metrics: URLSessionTaskMetrics?

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        lock.withLock { self.metrics = metrics }
    }

    var summary: String {
        guard let t = lock.withLock({ metrics })?.transactionMetrics.last, let start = t.fetchStartDate else { return "metrics=n/a" }
        func ms(_ a: Date?, _ b: Date?) -> String { a.flatMap { a in b.map { String(format: "%.0f", $0.timeIntervalSince(a) * 1000) } } ?? "-" }
        return "dns=\(ms(t.domainLookupStartDate, t.domainLookupEndDate)) connect=\(ms(t.connectStartDate, t.connectEndDate)) tls=\(ms(t.secureConnectionStartDate, t.secureConnectionEndDate)) ttfb=\(ms(start, t.responseStartDate)) total=\(ms(start, t.responseEndDate)) proto=\(t.networkProtocolName ?? "-") reused=\(t.isReusedConnection)"
    }
}

final class HandoverContainer: NSView {
    private var started = false

    override func viewDidMoveToWindow() {
        guard let window else { return }
        if !Handover.visible {
            // Transparent but still on screen, so WebKit keeps treating the page as visible.
            window.alphaValue = 0
            window.ignoresMouseEvents = true
        }
        if !started {
            started = true
            Handover.shared.start(in: window)
        }
    }
}

struct HandoverHost: NSViewRepresentable {
    func makeNSView(context: Context) -> HandoverContainer { Handover.shared.container }
    func updateNSView(_ view: HandoverContainer, context: Context) {}
}

struct EmbedSample {
    let host: Double
    let media: Double
    let paused: Bool
    let roundTrip: Double
    let fields: [String: Any]
}

@MainActor
final class Handover: NSObject, WKScriptMessageHandler {
    static let shared = Handover()
    static let standin = "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_ts/master.m3u8"

    nonisolated static var arguments: [String: Any] { UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain) }
    nonisolated static var requested: Bool { arguments["handover"] != nil }
    nonisolated static var visible: Bool { arguments["hoVisible"] != nil }

    let container = HandoverContainer()
    private let nativeView = NSView()
    private let posterView = NSView()
    private let playerLayer = AVPlayerLayer()
    private var webView: WKWebView?
    private var embedFrame: WKFrameInfo?
    private var player: AVPlayer?
    private var videoOutput: AVPlayerItemVideoOutput?
    private weak var window: NSWindow?
    private var activity: NSObjectProtocol?

    private var t0 = HostClock.now()
    private var readyAt: Double?
    private var playingAt: Double?
    private var embedError: Int?
    private var frameSamples: [EmbedSample] = []
    private var apiSamples: [EmbedSample] = []
    private var clockViolations = 0
    private var evalErrors = 0
    private var frameEventsLogged = 0
    private var sampler: Task<Void, Never>?
    private var samplerPaused = false
    private var cpuPrev: (label: String, host: Double, values: [String: Double])?

    private func arg(_ key: String) -> String? { Self.arguments[key] as? String }
    private func num(_ key: String, _ fallback: Double) -> Double { arg(key).flatMap(Double.init) ?? fallback }
    private var id: String { arg("handover") ?? "" }
    private var mode: String { arg("hoMode") ?? "dry" }
    private var dry: Bool { mode == "dry" }
    private var audible: Bool { Self.visible && arg("hoAudible") != nil }
    private var native: String { arg("hoNative") ?? (mode == "poster" ? "none" : "standin") }
    private var standinURL: String { arg("hoStandinURL") ?? Self.standin }
    private var origin: String { "https://" + (Bundle.main.bundleIdentifier ?? "local.yt-player.StartTimeHandover").lowercased() }

    private func log(_ s: String) { Log.event(String(format: "HO +%.3f ", HostClock.now() - t0) + s) }
    private func rel(_ host: Double?) -> String { host.map { String(format: "+%.3f", $0 - t0) } ?? "never" }

    private func finish(_ code: Int32) -> Never {
        log("done code=\(code) appActive=\(NSApp.isActive) frontIsMe=\(NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid()) clockViolations=\(clockViolations) evalErrors=\(evalErrors)")
        exit(code)
    }

    private func waitUntil(timeout: Double, _ condition: () -> Bool) async -> Bool {
        let end = HostClock.now() + timeout
        while !condition() {
            if HostClock.now() > end { return false }
            try? await Task.sleep(for: .milliseconds(4))
        }
        return true
    }

    private func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(max(0, seconds))) }

    // MARK: start

    func start(in window: NSWindow) {
        t0 = HostClock.now()
        self.window = window
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "start-time measurement")
        let deadline = num("hoDeadline", 45)
        DispatchQueue.main.asyncAfter(deadline: .now() + deadline) { MainActor.assumeIsolated { self.log("DEADLINE \(deadline)s"); self.finish(3) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + deadline + 5) { exit(4) }
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated { self.log("occlusion changed visible=\(self.window?.occlusionState.contains(.visible) ?? false)") }
        }

        nativeView.layer = playerLayer
        nativeView.wantsLayer = true
        playerLayer.backgroundColor = NSColor.black.cgColor
        posterView.wantsLayer = true
        posterView.layer?.contentsGravity = .resizeAspect
        for view in [nativeView, posterView] {
            view.frame = container.bounds
            view.autoresizingMask = [.width, .height]
            container.addSubview(view)
        }

        log(String(format: "start id=%@ mode=%@ native=%@ pid=%d epoch=%.3f policy=%d alpha=%.2f ignoresMouse=%@ frame=%@", id, mode, native, getpid(), Date().timeIntervalSince1970, NSApp.activationPolicy().rawValue, window.alphaValue, String(window.ignoresMouseEvents), NSStringFromRect(window.frame)))
        cpuMark("load")
        Task { @MainActor in
            if self.mode == "poster" { await self.runPoster() } else { await self.runEmbed() }
            self.finish(0)
        }
    }

    // MARK: embed

    private func loadEmbed() {
        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let controller = config.userContentController
        controller.add(self, contentWorld: .page, name: "player")
        controller.add(self, contentWorld: .defaultClient, name: "frame")
        controller.addUserScript(WKUserScript(source: Self.frameScript(dry: dry), injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: .defaultClient))
        let web = WKWebView(frame: container.bounds, configuration: config)
        web.autoresizingMask = [.width, .height]
        web.underPageBackgroundColor = .black
        if !audible { mutePage(web) }
        container.addSubview(web)
        webView = web
        if dry {
            web.loadHTMLString(Self.dryHTML(stream: standinURL, muted: !audible), baseURL: nil)
        } else {
            web.loadHTMLString(Self.embedHTML(id: id, origin: origin, muted: !audible), baseURL: URL(string: origin + "/"))
        }
        log("embed load issued dry=\(dry)")
    }

    /// Second silence layer under the player's own mute: WebKit's page-level audio mute.
    private func mutePage(_ web: WKWebView) {
        let selector = NSSelectorFromString("_setPageMuted:")
        guard web.responds(to: selector), let imp = web.method(for: selector) else { log("page mute SPI missing"); return }
        typealias Function = @convention(c) (AnyObject, Selector, UInt) -> Void
        unsafeBitCast(imp, to: Function.self)(web, selector, 1)
        log("page mute SPI applied")
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        if message.name == "frame" { frameMessage(body, frame: message.frameInfo); return }
        guard message.frameInfo.isMainFrame, let event = body["event"] as? String else { return }
        switch event {
        case "ready":
            readyAt = HostClock.now()
            log("embed ready")
        case "state":
            let state = body["data"] as? Int ?? -2
            log("embed state=\(state) muted=\(body["muted"] as? Bool ?? false)")
            if state == 1, playingAt == nil { playingAt = HostClock.now() }
        case "error":
            embedError = body["data"] as? Int ?? -1
            log("embed error=\(embedError ?? -1)")
        default:
            log("embed event=\(event) data=\(String(describing: body["data"]).prefix(160))")
        }
    }

    private func frameMessage(_ body: [String: Any], frame: WKFrameInfo) {
        let event = body["e"] as? String ?? "?"
        if event == "hello" {
            let isEmbed = body["embed"] as? Bool ?? false
            if isEmbed { embedFrame = frame }
            log("frame hello embed=\(isEmbed) main=\(frame.isMainFrame) vis=\(body["vis"] as? String ?? "?") href=\((body["href"] as? String ?? "").prefix(90))")
            return
        }
        frameEventsLogged += 1
        guard frameEventsLogged <= 40 else { return }
        log(String(format: "frame %@ ct=%.3f size=%dx%d", event, body["ct"] as? Double ?? body["mt"] as? Double ?? -1, body["w"] as? Int ?? 0, body["h"] as? Int ?? 0))
    }

    private func eval(_ js: String, frame: WKFrameInfo? = nil, world: WKContentWorld) async -> String? {
        guard let webView else { return nil }
        return await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            webView.evaluateJavaScript(js, in: frame, in: world) { result in
                switch result {
                case .success(let value):
                    continuation.resume(returning: value as? String)
                case .failure(let error):
                    self.evalErrors += 1
                    if self.evalErrors <= 3 { self.log("eval error \(error.localizedDescription) js=\(js.prefix(40))") }
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func parse(_ s: String?) -> [String: Any]? {
        guard let data = s?.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// The JS clock brackets the read (`pn`, `pn2`, epoch ms); it must also fall inside the Swift-side round trip, or the two clocks disagree.
    private func sample(from d: [String: Any], media key: String, paused: Bool, before: Double, after: Double) -> EmbedSample? {
        guard let media = d[key] as? Double, let pn = d["pn"] as? Double, let pn2 = d["pn2"] as? Double else { return nil }
        let host = (pn + pn2) / 2000 - HostClock.epochMinusHost()
        if host < before - 0.002 || host > after + 0.002 { clockViolations += 1 }
        return EmbedSample(host: host, media: media, paused: paused, roundTrip: after - before, fields: d)
    }

    /// Ground truth: `video.currentTime` read inside the player's own frame (measurement only, the product would not inject there).
    @discardableResult
    private func frameProbe(frames: Int = 0) async -> EmbedSample? {
        guard let embedFrame else { return nil }
        let before = HostClock.now()
        guard let d = parse(await eval("window.__hoProbe ? window.__hoProbe(\(frames)) : null", frame: embedFrame, world: .defaultClient)) else { return nil }
        let paused = (d["paused"] as? Bool ?? true) || (d["rs"] as? Int ?? 0) < 3 || (d["ad"] as? Bool ?? false)
        guard let s = sample(from: d, media: "ct", paused: paused, before: before, after: HostClock.now()) else { return nil }
        frameSamples.append(s)
        return s
    }

    /// What the product may use: the IFrame API's `getCurrentTime()` from the host page.
    @discardableResult
    private func apiProbe() async -> EmbedSample? {
        let before = HostClock.now()
        guard let d = parse(await eval("hoApi()", world: .page)),
              let s = sample(from: d, media: "t", paused: (d["st"] as? Int ?? -1) != 1, before: before, after: HostClock.now()) else { return nil }
        apiSamples.append(s)
        return s
    }

    private func startSampler() {
        sampler = Task { @MainActor in
            var i = 0
            while !Task.isCancelled {
                if !self.samplerPaused {
                    await self.frameProbe()
                    if i % 2 == 0 { await self.apiProbe() }
                }
                i += 1
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
    }

    private func embedFit(window: Double = 1.5) -> LineFit? {
        let now = HostClock.now()
        let source = frameSamples.isEmpty ? apiSamples : frameSamples
        return LineFit(source.filter { $0.host > now - window && !$0.paused }.map { (x: $0.host, y: $0.media) })
    }

    private func runEmbed() async {
        let source = Task { @MainActor in await self.nativeSource() }
        loadEmbed()
        _ = await waitUntil(timeout: 25) { self.playingAt != nil || self.embedError != nil }
        guard let playingAt else {
            log("RESULT embed did not reach PLAYING ready=\(rel(readyAt)) error=\(embedError.map(String.init) ?? "none")")
            if let probe = await frameProbe() { log("frame at failure: \(describe(probe.fields))") }
            return
        }
        log("RESULT embed ready=\(rel(readyAt)) playing=\(rel(playingAt)) windowVisible=\(window?.occlusionState.contains(.visible) ?? false)")
        await waitOutAd()

        // -hoFast skips the measurement-only phases, so the native player is created the moment its url exists.
        let fast = arg("hoFast") != nil, short = arg("hoShort") != nil
        cpuMark("embedQuiet")
        if !fast { await pause(num("hoQuiet", 2)) }
        cpuMark("embedProbed")
        startSampler()
        if !fast {
            await pause(0.4)
            await characterise()
        }

        guard let url = await source.value else {
            await volumeLatency()
            return
        }
        cpuMark("nativePrep")
        let hold = num("hoHold", 2.5)
        if arg("hoOrder") == "naive" {
            guard await makeNative(url: url, startAt: nil) else { return }
            await naiveTrial("naive-default-cold", zeroTolerance: false)
            await timedTrial("timed-1", lead: num("hoLead", 1), hold: hold, cpu: true)
        } else {
            guard await coldHandover(url: url, hold: hold) else { return }
            if Self.visible {
                await pause(num("hoWatch", 4))
                return
            }
            samplerPaused = true
            await pause(num("hoQuiet", 2))
            samplerPaused = false
            cpuMark("trials")
            await pause(0.5)
            await driftCheck("after-quiet")
        }
        await reanchorTrial(offset: num("hoReanchorOffset", 0.2))
        await timedTrial("timed-2", lead: short ? 0.5 : 1.0, hold: short ? 0.8 : 1.2, cpu: false)
        await timedTrial("timed-3", lead: short ? 0.3 : 0.5, hold: short ? 0.8 : 1.2, cpu: false)
        await naiveTrial("naive-default-warm", zeroTolerance: false)
        if !short { await naiveTrial("naive-zero-warm", zeroTolerance: true) }
        await volumeLatency()

        sampler?.cancel()
        if !short {
            _ = await eval("player.pauseVideo();null", world: .page)
            await pause(0.3)
            webView?.removeFromSuperview()
            player?.automaticallyWaitsToMinimizeStalling = false
            player?.rate = 1
            cpuMark("nativeOnlyQuiet(embed paused, web view detached)")
            await pause(num("hoQuiet", 2))
        }
        cpuMark("end")
        if let item = player?.currentItem {
            log("native end size=\(Int(item.presentationSize.width))x\(Int(item.presentationSize.height)) status=\(player?.timeControlStatus.rawValue ?? -1) indicatedBitrate=\(Int(item.accessLog()?.events.last?.indicatedBitrate ?? 0)) stalls=\(item.accessLog()?.events.last?.numberOfStalls ?? -1)")
        }
    }

    private func describe(_ d: [String: Any]) -> String {
        d.filter { $0.key != "frames" }.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " ")
    }

    /// A pre-roll ad plays in the same player: record how it looks from both sides, then wait for the content.
    private func waitOutAd() async {
        guard let first = await frameProbe(), first.fields["ad"] as? Bool == true else { return }
        log("AD observed in embed at playing: frame \(describe(first.fields))")
        let end = HostClock.now() + 40
        while HostClock.now() < end {
            let api = parse(await eval("hoApi()", world: .page)) ?? [:]
            let frame = await frameProbe()
            log("AD api: \(describe(api)) | frame ad=\(frame?.fields["ad"] ?? "?") ct=\(frame?.fields["ct"] ?? "?") dur=\(frame?.fields["dur"] ?? "?")")
            if frame?.fields["ad"] as? Bool != true { log("AD ended"); return }
            await pause(2)
        }
    }

    // MARK: embed clock characterisation

    private func characterise() async {
        let a0 = await apiProbe(), f0 = await frameProbe()
        await pause(1.0)
        let a1 = await apiProbe(), f1 = await frameProbe(frames: 60)
        func rate(_ key: String, _ x: EmbedSample?, _ y: EmbedSample?) -> String {
            guard let x, let y, let a = x.fields[key] as? Double, let b = y.fields[key] as? Double else { return "n/a" }
            return String(format: "%.1f/s", (b - a) / (y.host - x.host))
        }
        log("VIS page=\(a1?.fields["vis"] ?? "?") frame=\(f1?.fields["vis"] ?? "?") window.visible=\(window?.occlusionState.contains(.visible) ?? false) rAF=\(rate("raf", a0, a1)) timer10ms=\(rate("tick", a0, a1)) videoFrameCallbacks=\(rate("nFrames", f0, f1)) presentedFrames=\(rate("total", f0, f1)) dropped=\(f1?.fields["dropped"] ?? "?")")
        if let f1 { log("EMBED video \(describe(f1.fields))") }
        if let a1 { log("EMBED api \(describe(a1.fields))") }
        if let f1, let vol = f1.fields["vol"] as? Double, let apiVol = a1?.fields["vol"] as? Double, apiVol > 0 {
            log(String(format: "VOLUME element=%.3f api=%.0f => player attenuation %.1f dB (native plays unattenuated)", vol, apiVol, 20 * log10(max(vol / (apiVol / 100), 0.0001))))
        }

        let now = HostClock.now()
        let recentFrame = frameSamples.filter { $0.host > now - 1.6 && !$0.paused }
        let recentAPI = apiSamples.filter { $0.host > now - 1.6 && !$0.paused }
        log("PROBE roundTrip frame \(msStats(recentFrame.map(\.roundTrip))) | api \(msStats(recentAPI.map(\.roundTrip)))")
        if let fit = LineFit(recentFrame.map { (x: $0.host, y: $0.media) }) {
            log(String(format: "CLOCK in-frame currentTime: n=%d slope=%.5f rms=%.2fms", fit.n, fit.slope, fit.rms * 1000))
            let errors = recentAPI.map { $0.media - fit.y(at: $0.host) }
            let distinct = Set(recentAPI.map { ($0.media * 10000).rounded() }).count
            log("CLOCK api getCurrentTime minus in-frame: \(msStats(errors)) distinctValues=\(distinct)/\(recentAPI.count)")
            if let frames = f1?.fields["frames"] as? [[Double]], frames.count >= 6 {
                let offset = HostClock.epochMinusHost()
                let pts = frames.map { (x: $0[1] / 1000 - offset, y: $0[0]) }
                if let frameFit = LineFit(pts) {
                    let lag = pts.map { fit.y(at: $0.x) - $0.y }
                    let span = (pts.last?.x ?? 0) - (pts.first?.x ?? 0)
                    log(String(format: "CLOCK video frames (rVFC): n=%d fps=%.1f slope=%.5f rms=%.2fms | currentTime minus frame-on-screen: %@", frameFit.n, Double(pts.count - 1) / max(span, 0.001), frameFit.slope, frameFit.rms * 1000, msStats(lag)))
                }
            } else {
                log("CLOCK video frames (rVFC): none delivered")
            }
        } else {
            log("CLOCK in-frame fit unavailable frameSamples=\(recentFrame.count) apiSamples=\(recentAPI.count) frameHandle=\(embedFrame != nil)")
            if let fit = LineFit(recentAPI.map { (x: $0.host, y: $0.media) }) {
                log(String(format: "CLOCK api-only fit: n=%d slope=%.5f rms=%.2fms", fit.n, fit.slope, fit.rms * 1000))
            }
        }
        if let methods = await eval("JSON.stringify(player.getApiInterface ? player.getApiInterface() : [])", world: .page) {
            let names = ((try? JSONSerialization.jsonObject(with: Data(methods.utf8))) as? [String]) ?? []
            log("API interface: \(names.count) methods; mentioning ads: \(names.filter { $0.range(of: "ad", options: .caseInsensitive) != nil && $0.range(of: "load", options: .caseInsensitive) == nil })")
            log("API interface all: \(names.joined(separator: ","))")
        }
        if let busy = await eval("hoBusy(60)", world: .page) { log("API getCurrentTime before/after a 60 ms synchronous loop [before, after, loopMs]=\(busy)") }
        if let info = parse(await eval("hoInfo()", world: .page)) {
            let keys = (info["keys"] as? [String: Any] ?? [:]).map { "\($0.key):\($0.value)" }.sorted().joined(separator: " ")
            log("API messages from player frame (key:count) \(keys.prefix(900))")
            if let rows = info["info"] as? [[Double]], rows.count > 2 {
                let gaps = zip(rows.dropFirst(), rows).map { ($0[0] - $1[0]) / 1000 }
                log("API currentTime deliveries: interval \(msStats(gaps))")
            }
        }
    }

    /// How long a volume command takes to reach the media element (the page stays muted, so nothing is audible).
    private func volumeLatency() async {
        _ = await eval("window.__hoEvents && window.__hoEvents()", frame: embedFrame, world: .defaultClient)
        var calls: [(host: Double, volume: Int)] = []
        for volume in [40, 100, 60, 100] {
            calls.append((HostClock.now(), volume))
            _ = await eval("player.setVolume(\(volume));null", world: .page)
            await pause(0.15)
        }
        guard let raw = await eval("window.__hoEvents && window.__hoEvents()", frame: embedFrame, world: .defaultClient),
              let events = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [[String: Any]] else { log("VOLCMD no frame events"); return }
        let offset = HostClock.epochMinusHost()
        let changes = events.filter { $0["e"] as? String == "v:volumechange" }.compactMap { e -> (host: Double, volume: Double)? in
            guard let pn = e["pn"] as? Double, let volume = e["vol"] as? Double else { return nil }
            return (pn / 1000 - offset, volume)
        }
        let latencies = calls.compactMap { call in changes.first { $0.host >= call.host - 0.002 }.map { $0.host - call.host } }
        log("VOLCMD setVolume -> element volumechange: \(msStats(latencies)) changes=\(changes.map { String(format: "%.2f", $0.volume) })")
    }

    // MARK: native

    private func nativeSource() async -> URL? {
        switch native {
        case "none":
            return nil
        case "youtube":
            let started = HostClock.now()
            do {
                let url = try await Self.extractHLS(id: id)
                log(String(format: "EXTRACT livestreams took %.2fs hls=%@", HostClock.now() - started, String(url != nil)))
                return url
            } catch {
                log("EXTRACT error \(error)")
                return nil
            }
        default:
            await pause(num("hoExtractAt", 5))
            log("STANDIN stream url available (simulated end of extraction)")
            return URL(string: standinURL)
        }
    }

    /// Real local extraction: sends watch-page and InnerTube requests, so it runs only with an explicit `-hoNative youtube`.
    nonisolated private static func extractHLS(id: String) async throws -> URL? {
        try await YouTube(videoID: id, methods: [.local]).livestreams.first?.url
    }

    /// `startAt` is applied to the item before it is ready, so the first media loaded is already at the handover position.
    private func makeNative(url: URL, startAt: Double?) async -> Bool {
        let created = HostClock.now()
        let item = AVPlayerItem(url: url)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)])
        item.add(output)
        if let startAt {
            item.seek(to: CMTime(seconds: startAt, preferredTimescale: 90000), toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: nil)
        }
        let player = AVPlayer()
        player.isMuted = true
        player.volume = 0
        player.automaticallyWaitsToMinimizeStalling = startAt != nil
        player.replaceCurrentItem(with: item)
        playerLayer.player = player
        self.player = player
        videoOutput = output
        if startAt != nil { player.play() }
        let ready = await waitUntil(timeout: 12) { item.status != .unknown && player.status == .readyToPlay }
        log(String(format: "NATIVE item status=%d %.3fs after creation error=%@", item.status.rawValue, HostClock.now() - created, item.error?.localizedDescription ?? "none"))
        return ready && item.status == .readyToPlay
    }

    /// The real handover: prime the native player by playing it hidden and muted near the embed's position, then restart it pinned to the embed clock and swap.
    private func coldHandover(url: URL, hold: Double) async -> Bool {
        _ = await waitUntil(timeout: 3) { self.embedFit() != nil }
        let created = HostClock.now()
        guard let fit = embedFit() else { log("HANDOVER skipped: no embed clock"); return false }
        let guess = fit.y(at: created) + num("hoLead", 1)
        guard await makeNative(url: url, startAt: guess), let player else { return false }
        let moving = await waitUntil(timeout: 12) { player.timeControlStatus == .playing && player.currentTime().seconds > guess + 0.02 && self.playerLayer.isReadyForDisplay }
        let playing = HostClock.now()
        let before = await deltaSample()
        log(String(format: "HANDOVER native playing hidden=%@ %.0fms after creation at t=%.3f (asked %.3f); uncorrected native-minus-embed=%.0fms", String(moving), (playing - created) * 1000, player.currentTime().seconds, guess, (before?.delta ?? .nan) * 1000))
        guard moving else { return false }
        // A start time is missed when the target lies outside what the primed player has buffered; the next attempt finds it loaded.
        for (attempt, lead) in [num("hoRetarget", 0.35), 0.6, 1.2].enumerated() {
            if await timedTrial("handover#\(attempt + 1)", lead: lead, hold: hold, cpu: true, created: created) { return true }
        }
        return false
    }

    private func nativeNow() -> (host: Double, time: Double) {
        guard let player else { return (HostClock.now(), 0) }
        let a = HostClock.now(), t = player.currentTime().seconds, b = HostClock.now()
        return ((a + b) / 2, t)
    }

    /// Native position minus embed position at one instant; positive means the native player is ahead.
    private func deltaSample() async -> (host: Double, delta: Double)? {
        var probe = await frameProbe()
        if probe == nil { probe = await apiProbe() }
        guard let embed = probe, !embed.paused else { return nil }
        let n = nativeNow()
        return (n.host, (n.time - embed.media) - (n.host - embed.host))
    }

    private func collectDeltas(for duration: Double, from start: Double) async -> [(at: Double, delta: Double)] {
        var out: [(at: Double, delta: Double)] = []
        while HostClock.now() - start < duration {
            if let s = await deltaSample() { out.append((s.host - start, s.delta)) }
            await pause(0.04)
        }
        return out
    }

    private func report(_ label: String, _ deltas: [(at: Double, delta: Double)]) {
        let head = deltas.prefix(4).map { String(format: "%.0f@%.2fs", $0.delta * 1000, $0.at) }.joined(separator: " ")
        let drift = LineFit(deltas.map { (x: $0.at, y: $0.delta) }).map { String(format: "%.2fms/s", $0.slope * 1000) } ?? "n/a"
        log("SEAM \(label) native-minus-embed: \(msStats(deltas.map(\.delta))) first=[\(head)] drift=\(drift)")
    }

    private func watchFrames(until end: Double) async -> [(host: Double, pts: Double, item: Double)] {
        guard let videoOutput else { return [] }
        var out: [(host: Double, pts: Double, item: Double)] = []
        while HostClock.now() < end {
            let host = HostClock.now()
            let itemTime = videoOutput.itemTime(forHostTime: host)
            if videoOutput.hasNewPixelBuffer(forItemTime: itemTime) {
                var display = CMTime.invalid
                if videoOutput.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: &display) != nil {
                    out.append((host, display.seconds, itemTime.seconds))
                }
            }
            try? await Task.sleep(for: .milliseconds(3))
        }
        return out
    }

    /// Best-seam candidate: exact seek ahead of the embed, preroll, then a start pinned to the host time at which the embed reaches that position.
    @discardableResult
    private func timedTrial(_ label: String, lead: Double, hold: Double, cpu: Bool, created: Double? = nil) async -> Bool {
        guard let player, let fit = embedFit() else { log("TRIAL \(label) skipped: no embed clock"); return false }
        player.pause()
        player.automaticallyWaitsToMinimizeStalling = false
        let began = HostClock.now()
        let target = fit.y(at: began) + lead
        let targetTime = CMTime(seconds: target, preferredTimescale: 90000)
        let sought = await player.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero)
        let afterSeek = HostClock.now()
        let landed = player.currentTime().seconds
        let prerolled = player.status == .readyToPlay ? await player.preroll(atRate: 1) : false
        let afterPreroll = HostClock.now()
        let displayable = await waitUntil(timeout: 1) { self.playerLayer.isReadyForDisplay }
        guard let fresh = embedFit() else { log("TRIAL \(label) lost the embed clock"); return false }
        let startHost = fresh.x(for: target)
        let slack = startHost - HostClock.now()
        log(String(format: "TRIAL %@ lead=%.2fs target=%.3f seek(zero tol)=%@ in %.0fms landed%+.1fms preroll=%@ in %.0fms readyForDisplay=%@ slack=%.0fms => minimum lead %.0fms; embed clock n=%d rms=%.2fms slope=%.5f", label, lead, target, String(sought), (afterSeek - began) * 1000, (landed - target) * 1000, String(prerolled), (afterPreroll - afterSeek) * 1000, String(displayable), slack * 1000, (lead - slack) * 1000, fresh.n, fresh.rms * 1000, fresh.slope))
        guard slack > 0.03 else { log("TRIAL \(label) MISSED its start time"); return false }
        player.setRate(1, time: targetTime, atHostTime: CMTime(seconds: startHost, preferredTimescale: 1_000_000_000))
        let watcher = Task { @MainActor in await self.watchFrames(until: startHost + 1.0) }
        await pause(startHost - HostClock.now())
        let swap = HostClock.now()
        if created != nil { showNative() }
        if cpu { cpuMark("bothProbed") }
        log(String(format: "TRIAL %@ SWAP at %@ (%.1fms after the pinned start) = handover time%@; native status=%d", label, rel(swap), (swap - startHost) * 1000, created.map { String(format: ", %.0fms after the native player was created", (swap - $0) * 1000) } ?? "", player.timeControlStatus.rawValue))
        let deltas = await collectDeltas(for: hold, from: startHost)
        if cpu { cpuMark("bothQuiet") }
        report(label, deltas)

        let frames = await watcher.value
        let before = frames.filter { $0.host < startHost }, after = frames.filter { $0.host >= startHost }
        let gaps = zip(after.dropFirst(), after).map { $0.host - $1.host }
        let size = player.currentItem?.presentationSize ?? .zero
        log(String(format: "FRAMES %@ stillBeforeStart=%d (pts%+.0fms vs target) firstNewFrame=%@ framesInFirstSecond=%d gap %@ frame pts minus timebase %@ size=%dx%d", label, before.count, ((before.last?.pts ?? target) - target) * 1000, after.first.map { String(format: "%.0fms after start, pts%+.0fms", ($0.host - startHost) * 1000, ($0.pts - target) * 1000) } ?? "none", after.count, msStats(gaps), msStats(after.map { $0.pts - $0.item }), Int(size.width), Int(size.height)))
        return true
    }

    /// The swap a person can see and hear (`-hoVisible`): the web view stays in the window at alpha 0 so the embed clock can still be read.
    private func showNative() {
        guard Self.visible, let webView, let player else { return }
        let fade = arg("hoSwap") == "fade"
        var gain: Float = 1
        if arg("hoMatchLoudness") != nil, let element = frameSamples.last?.fields["vol"] as? Double, let api = apiSamples.last?.fields["vol"] as? Double, api > 0 {
            gain = Float(min(1, element / (api / 100)))
        }
        if fade {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.25; webView.animator().alphaValue = 0 }
        } else {
            webView.alphaValue = 0
        }
        guard audible else { return }
        player.isMuted = false
        Task { @MainActor in
            let steps = fade ? 10 : 1
            let from = (self.apiSamples.last?.fields["vol"] as? Double) ?? 100
            for step in 1...steps {
                let k = Double(step) / Double(steps)
                player.volume = gain * Float(k)
                _ = await self.eval(step == steps ? "player.mute();null" : "player.setVolume(\(Int(from * (1 - k))));null", world: .page)
                if step < steps { await self.pause(0.025) }
            }
        }
        log("SWAP shown fade=\(fade) audible=true nativeGain=\(gain)")
    }

    private func driftCheck(_ label: String) async {
        report(label, await collectDeltas(for: 0.6, from: HostClock.now()))
    }

    /// Can a running player be re-pinned without pausing? Asks for a deliberate offset so that "ignored" and "applied" look different.
    private func reanchorTrial(offset: Double) async {
        guard let player, player.rate != 0, let fit = embedFit() else { log("TRIAL reanchor skipped"); return }
        let host = HostClock.now() + 0.1
        player.setRate(1, time: CMTime(seconds: fit.y(at: host) + offset, preferredTimescale: 90000), atHostTime: CMTime(seconds: host, preferredTimescale: 1_000_000_000))
        await pause(0.25)
        report(String(format: "reanchor-while-playing (asked for %+.0fms)", offset * 1000), await collectDeltas(for: 1.0, from: HostClock.now()))
    }

    /// Baseline: read the position through the IFrame API, seek, `play()`, swap when the player reports playing.
    private func naiveTrial(_ label: String, zeroTolerance: Bool) async {
        guard let player else { return }
        player.pause()
        player.automaticallyWaitsToMinimizeStalling = true
        let began = HostClock.now()
        guard let api = await apiProbe() else { log("TRIAL \(label) skipped: no api position"); return }
        let stale = embedFit().map { $0.y(at: api.host) - api.media }
        let time = CMTime(seconds: api.media, preferredTimescale: 90000)
        let sought = zeroTolerance ? await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) : await player.seek(to: time)
        let landed = player.currentTime().seconds
        let afterSeek = HostClock.now()
        player.play()
        let moving = await waitUntil(timeout: 6) { player.timeControlStatus == .playing && player.currentTime().seconds > landed + 0.02 }
        let swap = HostClock.now()
        let deltas = await collectDeltas(for: 1.0, from: swap)
        log(String(format: "TRIAL %@ api position was %.0fms behind the element; seek=%@ in %.0fms landed%+.0fms from request, playing=%@ %.0fms after the position read", label, (stale ?? .nan) * 1000, String(sought), (afterSeek - began) * 1000, (landed - api.media) * 1000, String(moving), (swap - began) * 1000))
        report(label, deltas)
        player.pause()
        player.automaticallyWaitsToMinimizeStalling = false
    }

    // MARK: poster

    private func runPoster() async {
        let session = URLSession(configuration: .ephemeral)
        let thumbnail = arg("hoThumb") ?? "maxresdefault"
        var oembed = URLComponents(string: "https://www.youtube.com/oembed")!
        oembed.queryItems = [URLQueryItem(name: "url", value: "https://www.youtube.com/watch?v=\(id)"), URLQueryItem(name: "format", value: "json")]
        let oembedURL = oembed.url!
        let source = Task { @MainActor in await self.nativeSource() }

        let poster = Task { @MainActor in
            let r = await Self.fetch(URL(string: "https://i.ytimg.com/vi/\(self.id)/\(thumbnail).jpg")!, session)
            self.log("POSTER \(thumbnail) status=\(r.status) bytes=\(r.data?.count ?? 0) \(r.metrics)")
            guard r.status == 200, let data = r.data, let src = CGImageSourceCreateWithData(data as CFData, nil) else { return }
            let decodeStart = HostClock.now()
            guard let image = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return }
            self.posterView.layer?.contents = image
            CATransaction.flush()
            self.log(String(format: "POSTER decoded %dx%d in %.1fms and committed to the layer", image.width, image.height, (HostClock.now() - decodeStart) * 1000))
        }
        let title = Task { @MainActor in
            let r = await Self.fetch(oembedURL, session)
            let json = r.data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            self.log("TITLE oembed status=\(r.status) bytes=\(r.data?.count ?? 0) title=\"\((json?["title"] as? String ?? "").prefix(60))\" \(r.metrics)")
        }
        await poster.value
        await title.value

        guard let url = await source.value else { await pause(0.3); return }
        let item = AVPlayerItem(url: url)
        let player = AVPlayer()
        player.isMuted = true
        player.volume = 0
        player.replaceCurrentItem(with: item)
        playerLayer.player = player
        self.player = player
        player.play()
        log("NATIVE play() called at position 0")
        _ = await waitUntil(timeout: 15) { self.playerLayer.isReadyForDisplay }
        log("NATIVE first frame ready for display")
        _ = await waitUntil(timeout: 15) { player.timeControlStatus == .playing && player.currentTime().seconds > 0.02 }
        log(String(format: "NATIVE playing t=%.2f size=%dx%d => poster fades out here", player.currentTime().seconds, Int(item.presentationSize.width), Int(item.presentationSize.height)))
        await NSAnimationContext.runAnimationGroup { $0.duration = 0.25; self.posterView.animator().alphaValue = 0 }
        await pause(1.5)
    }

    nonisolated private static func fetch(_ url: URL, _ session: URLSession) async -> (status: Int, data: Data?, metrics: String) {
        let delegate = MetricsDelegate()
        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false
        let started = HostClock.now()
        do {
            let (data, response) = try await session.data(for: request, delegate: delegate)
            return ((response as? HTTPURLResponse)?.statusCode ?? -1, data, String(format: "took=%.0fms ", (HostClock.now() - started) * 1000) + delegate.summary)
        } catch {
            return (-1, nil, "error=\(error.localizedDescription)")
        }
    }

    // MARK: cpu

    private static let machSeconds: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom) / 1_000_000_000
    }()

    private func helperPIDs() -> [String: pid_t] {
        func pid(_ object: NSObject?, _ key: String) -> pid_t? {
            guard let object, object.responds(to: NSSelectorFromString(key)), let n = object.value(forKey: key) as? NSNumber, n.int32Value > 0 else { return nil }
            return n.int32Value
        }
        var out: [String: pid_t] = [:]
        out["web"] = pid(webView, "_webProcessIdentifier")
        out["gpu"] = pid(webView, "_gpuProcessIdentifier")
        out["net"] = pid(webView?.configuration.websiteDataStore, "_networkProcessIdentifier") ?? pid(webView, "_networkProcessIdentifier")
        return out
    }

    private func cpuSeconds(of pid: pid_t) -> Double? {
        var info = rusage_info_v2()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        return status == 0 ? Double(info.ri_user_time + info.ri_system_time) * Self.machSeconds : nil
    }

    /// Closes the previous phase and opens `next`; helper pids are printed so an outside `ps` sampler can follow them too.
    private func cpuMark(_ next: String) {
        let pids = helperPIDs()
        var values: [String: Double] = [:]
        values["app"] = cpuSeconds(of: getpid())
        for (name, pid) in pids { values[name] = cpuSeconds(of: pid) }
        let host = HostClock.now()
        if let prev = cpuPrev {
            let duration = host - prev.host
            var total = 0.0
            let parts = ["app", "web", "gpu", "net"].map { name -> String in
                guard let a = prev.values[name], let b = values[name] else { return "\(name)=n/a" }
                let percent = (b - a) / duration * 100
                total += percent
                return String(format: "%@=%.1f%%", name, percent)
            }
            log(String(format: "CPU phase=%@ dur=%.2fs %@ sum=%.1f%%", prev.label, duration, parts.joined(separator: " "), total))
        }
        log(String(format: "PIDS app=%d %@ epoch=%.3f next=%@", getpid(), pids.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " "), Date().timeIntervalSince1970, next))
        cpuPrev = (next, host, values)
    }

    // MARK: pages

    private static let hostHelpers = #"""
    var __raf=0,__tick=0,__info=[],__keys={};
    (function f(){__raf++;requestAnimationFrame(f)})();
    setInterval(function(){__tick++},10);
    function ep(){return performance.timeOrigin+performance.now()}
    function hoApi(){var o={dn:Date.now(),vis:document.visibilityState,raf:__raf,tick:__tick};
      try{o.pn=ep();o.t=player.getCurrentTime();o.pn2=ep();o.st=player.getPlayerState();o.vol=player.getVolume();o.muted=player.isMuted();o.q=player.getPlaybackQuality();o.dur=player.getDuration();o.rate=player.getPlaybackRate();
        var vd=player.getVideoData&&player.getVideoData();if(vd){o.vid=vd.video_id;o.title=(vd.title||'').slice(0,50)}}catch(e){o.err=String(e)}
      return JSON.stringify(o)}
    function hoBusy(ms){var a=player.getCurrentTime(),t=performance.now();while(performance.now()-t<ms){}return JSON.stringify([a,player.getCurrentTime(),performance.now()-t])}
    function hoInfo(){return JSON.stringify({keys:__keys,info:__info.slice(-80)})}
    function note(info){Object.keys(info).forEach(function(k){__keys[k]=(__keys[k]||0)+1});
      if('currentTime' in info){__info.push([Date.now(),info.currentTime]);if(__info.length>300)__info.shift()}}
    """#

    private static func embedHTML(id: String, origin: String, muted: Bool) -> String {
        #"""
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}#p{position:absolute;inset:0;background:#000}</style>
        </head><body><div id="p"></div>
        <script>
        function post(o){window.webkit.messageHandlers.player.postMessage(o)}
        window.onerror=function(m){post({event:"jsError",data:String(m)})};
        var player=null;
        \#(hostHelpers)
        window.addEventListener('message',function(ev){try{var d=typeof ev.data==='string'?JSON.parse(ev.data):ev.data;
          if(d&&d.event){__keys['event:'+d.event]=(__keys['event:'+d.event]||0)+1}
          if(d&&d.info&&typeof d.info==='object')note(d.info)}catch(e){}});
        function onYouTubeIframeAPIReady(){
          player=new YT.Player('p',{width:'100%',height:'100%',videoId:'\#(id)',
            playerVars:{autoplay:1,mute:\#(muted ? 1 : 0),playsinline:1,controls:1,rel:0,iv_load_policy:3,fs:1,disablekb:0,start:0,origin:'\#(origin)',widget_referrer:'\#(origin)'},
            events:{
              onReady:function(e){\#(muted ? "e.target.mute();" : "")post({event:"ready"});e.target.playVideo()},
              onStateChange:function(e){post({event:"state",data:e.data,muted:e.target.isMuted()})},
              onError:function(e){post({event:"error",data:e.data})},
              onAutoplayBlocked:function(){post({event:"autoplayBlocked"})}}})}
        </script>
        <script src="https://www.youtube.com/iframe_api" onerror="post({event:'apiLoadError'})"></script>
        </body></html>
        """#
    }

    /// Stand-in for the embed with the same shape: a cross-origin frame holding the video, and a host-page `player` whose position is a value the frame posts every 250 ms.
    private static func dryHTML(stream: String, muted: Bool) -> String {
        let inner = #"""
        <!doctype html><html><head><meta name="referrer" content="no-referrer"><style>html,body{margin:0;height:100%;background:#000}video{width:100%;height:100%}</style></head><body>
        <div id="movie_player" class="html5-video-player dry"><video \#(muted ? "muted" : "") playsinline src="\#(stream)"></video></div>
        <script>
        var v=document.querySelector('video');
        function info(){parent.postMessage({dry:1,info:{currentTime:v.currentTime,playerState:v.paused?2:(v.readyState>=3?1:3),volume:Math.round(v.volume*100),muted:v.muted}},'*')}
        setInterval(info,250);['playing','pause','waiting'].forEach(function(n){v.addEventListener(n,info)});
        window.addEventListener('message',function(ev){var d=ev.data||{};if(d.cmd==='play')v.play();if(d.cmd==='pause')v.pause();if(d.cmd==='mute')v.muted=true;if(d.cmd==='vol')v.volume=d.arg/100});
        parent.postMessage({dry:1,ready:1},'*');
        </script></body></html>
        """#
        return #"""
        <!doctype html><html><head><meta charset="utf-8"><meta name="referrer" content="no-referrer">
        <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}iframe{position:absolute;inset:0;width:100%;height:100%;border:0}</style>
        </head><body><iframe id="f" allow="autoplay" src="data:text/html;base64,\#(Data(inner.utf8).base64EncodedString())"></iframe>
        <script>
        function post(o){window.webkit.messageHandlers.player.postMessage(o)}
        window.onerror=function(m){post({event:"jsError",data:String(m)})};
        \#(hostHelpers)
        var __s={t:0,st:-1,vol:100,muted:true},fr=document.getElementById('f');
        function send(c,a){fr.contentWindow.postMessage({cmd:c,arg:a},'*')}
        var player={getCurrentTime:function(){return __s.t},getPlayerState:function(){return __s.st},getVolume:function(){return __s.vol},isMuted:function(){return __s.muted},
          getPlaybackQuality:function(){return 'dry'},getDuration:function(){return 0},getPlaybackRate:function(){return 1},
          setVolume:function(x){send('vol',x)},mute:function(){send('mute')},playVideo:function(){send('play')},pauseVideo:function(){send('pause')}};
        window.addEventListener('message',function(ev){var d=ev.data;if(!d||!d.dry)return;
          if(d.ready){\#(muted ? "player.mute();" : "")post({event:"ready"});player.playVideo()}
          if(d.info){note(d.info);__s.t=d.info.currentTime;__s.vol=d.info.volume;__s.muted=d.info.muted;
            if(d.info.playerState!==__s.st){__s.st=d.info.playerState;post({event:"state",data:__s.st,muted:__s.muted})}}});
        </script></body></html>
        """#
    }

    /// Runs in every frame in an isolated world; only the player's frame answers probes.
    private static func frameScript(dry: Bool) -> String {
        #"""
        (function(){
          if(window.__hoInstalled)return;window.__hoInstalled=true;
          var isEmbed=\#(dry)?(location.protocol==='data:'):(/(^|\.)youtube(-nocookie)?\.com$/.test(location.hostname)&&location.pathname.indexOf('/embed/')===0);
          function post(o){try{window.webkit.messageHandlers.frame.postMessage(o)}catch(e){}}
          function ep(){return performance.timeOrigin+performance.now()}
          post({e:'hello',href:location.href.slice(0,100),embed:isEmbed,vis:document.visibilityState});
          if(!isEmbed)return;
          var v=null,frames=[],nFrames=0,events=[];
          function hook(){
            ['loadeddata','playing','waiting','pause','seeking','seeked','volumechange','ratechange','emptied','resize','stalled'].forEach(function(n){
              v.addEventListener(n,function(){var o={e:'v:'+n,ct:v.currentTime,pn:ep(),vol:v.volume,muted:v.muted,w:v.videoWidth,h:v.videoHeight};
                events.push(o);if(events.length>200)events.shift();if(n!=='volumechange')post(o)})});
            if(v.requestVideoFrameCallback){var cb=function(now,md){nFrames++;
              frames.push([md.mediaTime,performance.timeOrigin+md.expectedDisplayTime,performance.timeOrigin+md.presentationTime,performance.timeOrigin+now,md.presentedFrames]);
              if(frames.length>120)frames.shift();
              if(nFrames===1)post({e:'firstVideoFrame',mt:md.mediaTime,w:md.width,h:md.height});
              v.requestVideoFrameCallback(cb)};v.requestVideoFrameCallback(cb)}
            post({e:'videoFound',ct:v.currentTime,w:v.videoWidth,h:v.videoHeight});
          }
          function find(){if(!v){v=document.querySelector('video');if(v)hook()}return v}
          window.__hoProbe=function(withFrames){
            find();
            var p=document.getElementById('movie_player'),o={vis:document.visibilityState,hasV:!!v};
            if(v){o.pn=ep();o.ct=v.currentTime;o.pn2=ep();o.paused=v.paused;o.vol=v.volume;o.muted=v.muted;o.w=v.videoWidth;o.h=v.videoHeight;o.rs=v.readyState;o.rate=v.playbackRate;o.nFrames=nFrames;o.dur=v.duration;
              var q=v.getVideoPlaybackQuality?v.getVideoPlaybackQuality():null;if(q){o.total=q.totalVideoFrames;o.dropped=q.droppedVideoFrames}
              var b=v.buffered;o.buf=b.length?b.end(b.length-1):0}
            if(p){o.cls=p.className;o.ad=p.classList.contains('ad-showing')||p.classList.contains('ad-interrupting');o.adNodes=document.querySelectorAll('.video-ads *').length}
            var er=document.querySelector('.ytp-error');if(er)o.err=(er.innerText||'').slice(0,160);
            if(withFrames)o.frames=frames.slice(-withFrames);
            return JSON.stringify(o)};
          window.__hoEvents=function(){var e=events;events=[];return JSON.stringify(e)};
          var mo=new MutationObserver(function(){if(find())mo.disconnect()});mo.observe(document.documentElement,{childList:true,subtree:true});find();
        })();
        """#
    }
}
