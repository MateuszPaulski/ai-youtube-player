// Headless measurement tool for the start-time investigation. No window, no audio (volume 0).
//
//   ytprobe ytk <id> <op[+op]> [<id> <op[+op]> ...] [--trace] [--dump-dir DIR]     op = livestreams | streams
//   ytprobe direct <id> [--client visionos] [--visitor DATA | --visitor-file F] [--dump-dir DIR]
//   ytprobe play (--url URL | --url-file F) [--hold 5] [--seek SEC] [--ua UA] [--bounded] [--nowait]
//   ytprobe e2e <id> [--kind hls|audio] [--client visionos] [--visitor-file F] [--hold 5] [--bounded] [--preconnect]
//   ytprobe jsbench <path/to/meriyah.umd.js> [iterations]     offline: is JavaScriptCore's JIT available to this binary?
//
// Raw responses and signed URLs go to --dump-dir only (keep it gitignored: they embed the caller's IP).

import AVFoundation
import CoreVideo
import Foundation
import JavaScriptCore
import YouTubeKit

setvbuf(stdout, nil, _IOLBF, 0)
let processStart = Date()

func log(_ s: String) {
    print(String(format: "[%7.3f] ", Date().timeIntervalSince(processStart)) + s)
}

func ms(_ since: Date) -> String { String(format: "%.0fms", Date().timeIntervalSince(since) * 1000) }

struct Options {
    var positional: [String] = []
    var named: [String: String] = [:]

    init(_ raw: [String]) {
        var i = 0
        while i < raw.count {
            let a = raw[i]
            if a.hasPrefix("--") {
                let key = String(a.dropFirst(2))
                if i + 1 < raw.count, !raw[i + 1].hasPrefix("--") { named[key] = raw[i + 1]; i += 2 } else { named[key] = "1"; i += 1 }
            } else { positional.append(a); i += 1 }
        }
    }

    subscript(_ k: String) -> String? { named[k] }
}

func dump(_ dir: String?, _ name: String, _ data: Data) {
    guard let dir else { return }
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    try? data.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
}

/// Describes a stream or manifest URL without printing anything signed.
func shape(_ url: URL) -> String {
    let host = (url.host ?? "?").replacingOccurrences(of: #"^rr\d+---"#, with: "rrN---", options: .regularExpression)
    let path = url.path
    func expiry(_ e: String?) -> String {
        guard let e, let secs = TimeInterval(e) else { return "-" }
        return "\(Int(Date(timeIntervalSince1970: secs).timeIntervalSinceNow))s"
    }
    if path.contains("/api/manifest/") {
        let comps = path.split(separator: "/").map(String.init)
        var kv: [String: String] = [:]
        var i = 3
        while i + 1 < comps.count { kv[comps[i]] = comps[i + 1]; i += 2 }
        return "host=\(host) kind=\(comps.count > 2 ? comps[2] : "?") c=\(kv["c"] ?? "-") n_in_path=\(kv["n"] != nil) pot_in_path=\(kv["pot"] != nil) expire_in=\(expiry(kv["expire"])) keys=\(kv.keys.sorted().joined(separator: ","))"
    }
    let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    func v(_ n: String) -> String? { q.first { $0.name == n }?.value }
    return "host=\(host) itag=\(v("itag") ?? "-") c=\(v("c") ?? "-") n=\(v("n").map { "present(\($0.count))" } ?? "absent") pot=\(v("pot") != nil) ratebypass=\(v("ratebypass") ?? "-") clen=\(v("clen") ?? "-") expire_in=\(expiry(v("expire")))"
}

// MARK: - request tracing for YouTubeKit (URLSession.shared)

final class TraceProtocol: URLProtocol {
    nonisolated(unsafe) static var dumpDir: String?
    nonisolated(unsafe) static var counter = 0
    static let lock = NSLock()
    static let inner: URLSession = {
        let c = URLSessionConfiguration.default
        c.protocolClasses = (c.protocolClasses ?? []).filter { $0 != TraceProtocol.self }
        return URLSession(configuration: c)
    }()

    private var dataTask: URLSessionDataTask?

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.scheme == "https" || request.url?.scheme == "http"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var req = request
        if req.httpBody == nil, let stream = req.httpBodyStream {
            stream.open()
            var body = Data()
            var buf = [UInt8](repeating: 0, count: 65536)
            while stream.hasBytesAvailable {
                let n = stream.read(&buf, maxLength: buf.count)
                if n <= 0 { break }
                body.append(buf, count: n)
            }
            stream.close()
            req.httpBody = body
        }
        let n: Int = Self.lock.withLock { Self.counter += 1; return Self.counter }
        let started = Date()
        let url = req.url!
        var detail = ""
        var dumpName: String?
        if url.path.hasSuffix("/player"), let body = req.httpBody,
           let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            let client = (json["context"] as? [String: Any])?["client"] as? [String: Any]
            let playback = ((json["playbackContext"] as? [String: Any])?["contentPlaybackContext"] as? [String: Any]) ?? [:]
            let name = client?["clientName"] as? String ?? "?"
            let visitor = req.value(forHTTPHeaderField: "X-Goog-Visitor-Id") ?? ""
            let cookies = (req.httpShouldHandleCookies ? HTTPCookieStorage.shared.cookies(for: url) : nil)?.map(\.name) ?? []
            detail = " client=\(name)/\(client?["clientVersion"] as? String ?? "?") sts=\(playback["signatureTimestamp"].map { "\($0)" } ?? "none") visitorHeader=\(visitor.isEmpty ? "EMPTY" : "present(\(visitor.count))") cookies=\(cookies) bodyKeys=\(json.keys.sorted()) ua=\"\(req.value(forHTTPHeaderField: "User-Agent") ?? "-")\""
            dumpName = "ytk-\(name)-\(json["videoId"] as? String ?? "x")-\(n)"
            var headers = req.allHTTPHeaderFields ?? [:]
            headers["__body"] = String(data: body, encoding: .utf8)
            if let d = try? JSONSerialization.data(withJSONObject: headers, options: [.prettyPrinted, .sortedKeys]) { dump(Self.dumpDir, dumpName! + "-request.json", d) }
        }
        log("TRACE #\(n) start \(req.httpMethod ?? "GET") \(url.host ?? "")\(url.path)\(detail)")
        dataTask = Self.inner.dataTask(with: req) { [weak self] data, response, error in
            guard let self else { return }
            let http = response as? HTTPURLResponse
            log("TRACE #\(n) done  status=\(http?.statusCode ?? -1) bytes=\(data?.count ?? 0) took=\(ms(started)) finalHost=\(response?.url?.host ?? "-")\(error.map { " error=\($0.localizedDescription)" } ?? "")")
            if let dumpName, let data { dump(Self.dumpDir, dumpName + ".json", data) }
            if let response { self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed) }
            if let data { self.client?.urlProtocol(self, didLoad: data) }
            if let error { self.client?.urlProtocol(self, didFailWithError: error) } else { self.client?.urlProtocolDidFinishLoading(self) }
        }
        dataTask?.resume()
    }

    override func stopLoading() { dataTask?.cancel() }
}

// MARK: - YouTubeKit timing

func runYTK(_ o: Options) async {
    if o["trace"] != nil {
        TraceProtocol.dumpDir = o["dump-dir"]
        URLProtocol.registerClass(TraceProtocol.self)
    }
    var i = 0
    while i + 1 < o.positional.count {
        let id = o.positional[i]
        let ops = o.positional[i + 1].split(separator: "+").map(String.init)
        i += 2
        let yt = YouTube(videoID: id, methods: [.local])
        for op in ops {
            let t = Date()
            do {
                switch op {
                case "livestreams":
                    let ls = try await yt.livestreams
                    log("YTK \(id) livestreams took=\(ms(t)) count=\(ls.count)")
                    for (k, l) in ls.enumerated() {
                        log("YTK   hls[\(k)] \(shape(l.url))")
                        dump(o["dump-dir"], "ytk-\(id)-hls\(k).url", Data(l.url.absoluteString.utf8))
                    }
                case "streams":
                    let ss = try await yt.streams
                    log("YTK \(id) streams took=\(ms(t)) count=\(ss.count)")
                    for s in ss {
                        let itag = URLComponents(url: s.url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "itag" }?.value ?? "?"
                        guard ["140", "251", "18", "137", "136"].contains(itag) else { continue }
                        log("YTK   availableIn=\(String(format: "%.1f", s.availableAt.timeIntervalSinceNow))s \(shape(s.url))")
                        dump(o["dump-dir"], "ytk-\(id)-\(itag).url", Data(s.url.absoluteString.utf8))
                    }
                default:
                    log("YTK unknown op \(op)")
                }
            } catch {
                log("YTK \(id) \(op) FAILED after \(ms(t)): \(type(of: error)) \(error)")
            }
        }
    }
}

// MARK: - direct InnerTube player request (no JS, no watch page)

struct Client {
    let name: String
    let version: String
    let nameID: String
    let userAgent: String
    var extra: [String: String] = [:]
}

// Copied from yt-dlp yt_dlp/extractor/youtube/_base.py @ 484e9d2 (INNERTUBE_CLIENTS).
let clients: [String: Client] = [
    "visionos": Client(name: "VISIONOS", version: "1.02", nameID: "101",
                       userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
                       extra: ["deviceMake": "Apple", "deviceModel": "RealityDevice17,1", "osName": "visionOS", "osVersion": "26.5.23O471"]),
    "tv_samsung": Client(name: "TVHTML5", version: "5.20260707", nameID: "7",
                         userAgent: "Mozilla/5.0 (SMART-TV; Linux; Tizen 2.4.0) AppleWebKit/538.1 (KHTML, like Gecko) Version/2.4.0 TV Safari/538.1",
                         extra: ["deviceMake": "Samsung", "deviceModel": "UKS9800", "osName": "Tizen", "osVersion": "2.4.0"]),
    "ios": Client(name: "IOS", version: "21.26.4", nameID: "5",
                  userAgent: "com.google.ios.youtube/21.26.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
                  extra: ["deviceMake": "Apple", "deviceModel": "iPhone16,2", "osName": "iPhone", "osVersion": "18.3.2.22D82"]),
    "ios_producer": Client(name: "IOS_PRODUCER", version: "0.147.945", nameID: "92",
                           userAgent: "com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
                           extra: ["deviceMake": "Apple", "deviceModel": "iPhone16,2", "osName": "iPhone", "osVersion": "18.3.2.22D82"]),
]

struct DirectResult {
    let status: String
    let reason: String?
    let hls: URL?
    let audio140: URL?
    let audio140Cipher: Bool
    let prerollWait: Double
    let visitorData: String?
    let took: TimeInterval
}

let directSession: URLSession = {
    let c = URLSessionConfiguration.ephemeral
    c.httpCookieStorage = nil
    c.httpShouldSetCookies = false
    return URLSession(configuration: c)
}()

final class MetricsDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    var metrics: URLSessionTaskMetrics?
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) { self.metrics = metrics }

    var summary: String {
        guard let m = metrics, let t = m.transactionMetrics.last else { return "metrics=none" }
        func d(_ a: Date?, _ b: Date?) -> String {
            guard let a, let b else { return "-" }
            return String(format: "%.0f", b.timeIntervalSince(a) * 1000)
        }
        return "proto=\(t.networkProtocolName ?? "-") reusedConnection=\(t.isReusedConnection) dns=\(d(t.domainLookupStartDate, t.domainLookupEndDate)) connect=\(d(t.connectStartDate, t.connectEndDate)) tls=\(d(t.secureConnectionStartDate, t.secureConnectionEndDate)) fetchStart→requestStart=\(d(t.fetchStartDate, t.requestStartDate)) request→firstByte=\(d(t.requestStartDate, t.responseStartDate)) body=\(d(t.responseStartDate, t.responseEndDate)) taskTotal=\(String(format: "%.0f", m.taskInterval.duration * 1000)) (ms) transactions=\(m.transactionMetrics.count)"
    }
}

/// Opens the connection to www.youtube.com ahead of the player request (what an app can do at launch).
func preconnect() async {
    var req = URLRequest(url: URL(string: "https://www.youtube.com/generate_204")!)
    req.httpMethod = "HEAD"
    let delegate = MetricsDelegate()
    let t = Date()
    let status = ((try? await directSession.data(for: req, delegate: delegate))?.1 as? HTTPURLResponse)?.statusCode ?? -1
    log("PRECONNECT generate_204 status=\(status) took=\(ms(t)) \(delegate.summary)")
}

func direct(id: String, clientKey: String, visitor: String?, dumpDir: String?) async throws -> DirectResult {
    guard let client = clients[clientKey] else { throw NSError(domain: "ytprobe", code: 64, userInfo: [NSLocalizedDescriptionKey: "unknown client \(clientKey)"]) }
    var ctx: [String: Any] = ["clientName": client.name, "clientVersion": client.version, "userAgent": client.userAgent, "hl": "en"]
    for (k, v) in client.extra { ctx[k] = v }
    if let visitor { ctx["visitorData"] = visitor }
    let body: [String: Any] = [
        "context": ["client": ctx],
        "videoId": id,
        "playbackContext": ["contentPlaybackContext": ["html5Preference": "HTML5_PREF_WANTS"]],
        "contentCheckOk": true,
        "racyCheckOk": true,
    ]
    var req = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false")!)
    req.httpMethod = "POST"
    req.httpBody = try JSONSerialization.data(withJSONObject: body)
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
    req.setValue(client.nameID, forHTTPHeaderField: "X-YouTube-Client-Name")
    req.setValue(client.version, forHTTPHeaderField: "X-YouTube-Client-Version")
    req.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
    req.setValue("en-US,en", forHTTPHeaderField: "Accept-Language")
    if let visitor { req.setValue(visitor, forHTTPHeaderField: "X-Goog-Visitor-Id") }

    let delegate = MetricsDelegate()
    let t = Date()
    let (data, response) = try await directSession.data(for: req, delegate: delegate)
    let took = Date().timeIntervalSince(t)
    log("DIRECT   \(delegate.summary)")
    let http = (response as? HTTPURLResponse)?.statusCode ?? -1
    dump(dumpDir, "direct-\(clientKey)-\(id)-\(Int(Date().timeIntervalSince1970)).json", data)
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw NSError(domain: "ytprobe", code: http, userInfo: [NSLocalizedDescriptionKey: "non-JSON response, http \(http), \(data.count) bytes"])
    }
    let playability = json["playabilityStatus"] as? [String: Any]
    let streaming = json["streamingData"] as? [String: Any]
    let adaptive = streaming?["adaptiveFormats"] as? [[String: Any]] ?? []
    // The original-language track comes first among itag 140 entries when a video has dubs; prefer the default one.
    let a140 = adaptive.filter { $0["itag"] as? Int == 140 }
    let best140 = a140.first { (($0["audioTrack"] as? [String: Any])?["audioIsDefault"] as? Bool) ?? true } ?? a140.first
    var wait = 0.0
    for p in json["adPlacements"] as? [[String: Any]] ?? [] {
        let r = p["adPlacementRenderer"] as? [String: Any]
        guard ((r?["config"] as? [String: Any])?["adPlacementConfig"] as? [String: Any])?["kind"] as? String == "AD_PLACEMENT_KIND_START" else { continue }
        if let ad = (r?["renderer"] as? [String: Any])?["instreamVideoAdRenderer"] as? [String: Any] {
            if let skip = ad["skipOffsetMilliseconds"] as? Double { wait += skip / 1000 } else { wait += 1 }
        }
    }
    // YouTube can answer with another video's response; both libraries discard it (YouTube.swift:407-410, yt-dlp _video.py:3123-3127).
    let returnedID = (json["videoDetails"] as? [String: Any])?["videoId"] as? String
    let wrongVideo = streaming != nil && returnedID != id
    let result = DirectResult(
        status: wrongVideo ? "WRONG_VIDEO" : playability?["status"] as? String ?? "http \(http)",
        reason: playability?["reason"] as? String,
        hls: (streaming?["hlsManifestUrl"] as? String).flatMap(URL.init(string:)),
        audio140: (best140?["url"] as? String).flatMap(URL.init(string:)),
        audio140Cipher: best140?["signatureCipher"] != nil,
        prerollWait: wait,
        visitorData: (json["responseContext"] as? [String: Any])?["visitorData"] as? String,
        took: took)
    log("DIRECT \(clientKey) \(id) http=\(http) took=\(String(format: "%.0fms", took * 1000)) bytes=\(data.count) status=\(result.status) reason=\(result.reason ?? "-") visitorSent=\(visitor != nil) adaptive=\(adaptive.count) adPlacements=\((json["adPlacements"] as? [Any])?.count ?? 0) adSlots=\((json["adSlots"] as? [Any])?.count ?? 0) prerollWait=\(wait)")
    if let u = result.hls { log("DIRECT   hls \(shape(u))") } else { log("DIRECT   hls ABSENT") }
    if let u = result.audio140 { log("DIRECT   140 \(shape(u))") } else { log("DIRECT   140 \(result.audio140Cipher ? "SIGNATURE-CIPHER" : "ABSENT")") }
    return result
}

func visitorArg(_ o: Options) -> String? {
    if let v = o["visitor"] { return v }
    if let f = o["visitor-file"], let s = try? String(contentsOfFile: f, encoding: .utf8) { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
    return nil
}

// MARK: - headless playback

/// Serves AVFoundation's byte-range requests with bounded ranges (ported from Spike.swift RangeProxy).
final class RangeProxy: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    let real: URL
    let userAgent: String?
    var total: Int64 = 0
    var requests = 0, bytes: Int64 = 0
    let lock = NSLock()

    init(real: URL, userAgent: String?) { self.real = real; self.userAgent = userAgent }

    func fetch(_ lo: Int64, _ hi: Int64) async throws -> (Data, HTTPURLResponse) {
        var r = URLRequest(url: real)
        r.setValue("bytes=\(lo)-\(hi)", forHTTPHeaderField: "Range")
        if let userAgent { r.setValue(userAgent, forHTTPHeaderField: "User-Agent") }
        let t = Date()
        let (d, resp) = try await directSession.data(for: r)
        let h = resp as! HTTPURLResponse
        lock.withLock { requests += 1; bytes += Int64(d.count) }
        log("PROXY range \(lo)-\(hi) status=\(h.statusCode) bytes=\(d.count) took=\(ms(t))")
        return (d, h)
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource req: AVAssetResourceLoadingRequest) -> Bool {
        Task.detached { [self] in
            do {
                if let ci = req.contentInformationRequest {
                    let (_, h) = try await fetch(0, 1)
                    if let cr = h.value(forHTTPHeaderField: "Content-Range"), let t = cr.split(separator: "/").last, let n = Int64(t) { total = n }
                    let ct = h.value(forHTTPHeaderField: "Content-Type") ?? ""
                    ci.contentType = ct.hasPrefix("audio/mp4") ? "com.apple.m4a-audio" : "public.mpeg-4"
                    ci.contentLength = total
                    ci.isByteRangeAccessSupported = true
                }
                if let dr = req.dataRequest {
                    var pos = dr.requestedOffset
                    let end = dr.requestsAllDataToEndOfResource ? total : min(total, dr.requestedOffset + Int64(dr.requestedLength))
                    while pos < end, !req.isCancelled {
                        let hi = min(end, pos + 1_000_000) - 1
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
final class Playback {
    private var player: AVPlayer?
    private var proxy: RangeProxy?
    private var timer: DispatchSourceTimer?

    /// Plays `url` muted with no layer; resolves true once playback advanced `hold` seconds (after an optional seek).
    func run(url: URL, label: String, hold: Double, seek: Double?, userAgent: String?, bounded: Bool, noWait: Bool) async -> Bool {
        let tCreate = Date()
        let asset: AVURLAsset
        if bounded {
            let p = RangeProxy(real: url, userAgent: userAgent)
            proxy = p
            asset = AVURLAsset(url: URL(string: "ytproxy://probe/audio.m4a")!)
            asset.resourceLoader.setDelegate(p, queue: DispatchQueue(label: "probe.loader"))
        } else {
            asset = AVURLAsset(url: url, options: userAgent.map { [AVURLAssetHTTPUserAgentKey: $0] })
        }
        let item = AVPlayerItem(asset: asset)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        item.add(output)
        let p = AVPlayer(playerItem: item)
        p.volume = 0
        p.isMuted = true
        if noWait { p.automaticallyWaitsToMinimizeStalling = false }
        player = p
        p.play()
        log("PLAY \(label) play() called bounded=\(bounded) noWait=\(noWait) \(shape(url))")
        let proxyRef = proxy

        return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            var firstPlaying: Date?, firstFrame: Date?, readyAt: Date?
            var base: Double?
            var seeked = false, seekAt: Date?, finished = false
            var lastState = Date()
            let timer = DispatchSource.makeTimerSource(queue: .main)
            self.timer = timer
            timer.schedule(deadline: .now(), repeating: .milliseconds(20))

            func finish(_ ok: Bool, _ why: String) {
                guard !finished else { return }
                finished = true
                timer.cancel()
                log("PLAY \(label) \(ok ? "OK" : "FAIL") \(why) t=\(String(format: "%.2f", p.currentTime().seconds)) presentationSize=\(Int(item.presentationSize.width))x\(Int(item.presentationSize.height)) duration=\(String(format: "%.1f", item.duration.seconds))")
                for e in item.accessLog()?.events ?? [] {
                    log("PLAY   accessLog indicated=\(Int(e.indicatedBitrate)) observed=\(Int(e.observedBitrate)) avgVideo=\(Int(e.averageVideoBitrate)) avgAudio=\(Int(e.averageAudioBitrate)) stalls=\(e.numberOfStalls) bytes=\(e.numberOfBytesTransferred) mediaRequests=\(e.numberOfMediaRequests) startupTime=\(String(format: "%.2f", e.startupTime)) transferDuration=\(String(format: "%.2f", e.transferDuration)) segmentsDownloadedDuration=\(String(format: "%.1f", e.segmentsDownloadedDuration)) uriHost=\(e.uri.flatMap { URL(string: $0)?.host } ?? "-")")
                }
                for e in item.errorLog()?.events ?? [] {
                    log("PLAY   errorLog status=\(e.errorStatusCode) domain=\(e.errorDomain) comment=\(e.errorComment ?? "-") host=\(e.uri.flatMap { URL(string: $0)?.host } ?? "-")")
                }
                if let px = proxyRef { log("PLAY   proxy requests=\(px.requests) bytes=\(px.bytes) total=\(px.total)") }
                p.pause()
                cont.resume(returning: ok)
            }

            timer.setEventHandler {
                if let err = item.error { finish(false, "item error \(err.localizedDescription) \((err as NSError).domain)/\((err as NSError).code)"); return }
                let t = p.currentTime().seconds
                if readyAt == nil, item.status == .readyToPlay {
                    readyAt = Date()
                    log("PLAY \(label) readyToPlay after \(ms(tCreate))")
                }
                if firstFrame == nil, output.hasNewPixelBuffer(forItemTime: p.currentTime()) {
                    firstFrame = Date()
                    log("PLAY \(label) first video frame after \(ms(tCreate)) size=\(Int(item.presentationSize.width))x\(Int(item.presentationSize.height))")
                }
                if Date().timeIntervalSince(lastState) > 5 {
                    lastState = Date()
                    log("PLAY \(label) state=\(p.timeControlStatus.rawValue) reason=\(p.reasonForWaitingToPlay?.rawValue ?? "-") t=\(String(format: "%.2f", t)) indicated=\(Int(item.accessLog()?.events.last?.indicatedBitrate ?? 0)) size=\(Int(item.presentationSize.width))x\(Int(item.presentationSize.height))")
                }
                if Date().timeIntervalSince(tCreate) > hold + 60 { finish(false, "timeout"); return }
                guard p.timeControlStatus == .playing else { return }
                if firstPlaying == nil {
                    firstPlaying = Date()
                    base = t
                    log("PLAY \(label) FIRST PLAYING after \(ms(tCreate)) (sinceProcessStart=\(ms(processStart))) t=\(String(format: "%.2f", t))")
                }
                guard let base else { return }
                if let seek {
                    if !seeked, t - base >= 2 {
                        seeked = true
                        let s = Date()
                        seekAt = s
                        log("PLAY \(label) seeking to \(seek)")
                        p.seek(to: CMTime(seconds: seek, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { ok in
                            log("PLAY \(label) seek completion finished=\(ok) after \(ms(s))")
                        }
                    } else if seeked, t >= seek + hold, t < seek + hold + 30 {
                        finish(true, "seek+hold reached \(ms(seekAt ?? Date())) after seek")
                    }
                } else if t - base >= hold {
                    finish(true, "advanced \(hold)s")
                }
            }
            timer.resume()
        }
    }
}

// MARK: - entry

func runMain() async -> Int32 {
    let argv = Array(CommandLine.arguments.dropFirst())
    guard let command = argv.first else { print("usage: ytprobe ytk|direct|play|e2e ..."); return 64 }
    let o = Options(Array(argv.dropFirst()))
    switch command {
    case "ytk":
        await runYTK(o)
        return 0
    case "direct":
        guard let id = o.positional.first else { return 64 }
        do {
            if o["preconnect"] != nil { await preconnect() }
            let r = try await direct(id: id, clientKey: o["client"] ?? "visionos", visitor: visitorArg(o), dumpDir: o["dump-dir"])
            if let dir = o["dump-dir"] {
                if let u = r.hls { dump(dir, "direct-\(id)-hls.url", Data(u.absoluteString.utf8)) }
                if let u = r.audio140 { dump(dir, "direct-\(id)-140.url", Data(u.absoluteString.utf8)) }
                if let v = r.visitorData { dump(dir, "visitor-from-response.txt", Data(v.utf8)) }
            }
            return r.status == "OK" ? 0 : 3
        } catch { log("DIRECT FAILED \(error.localizedDescription)"); return 2 }
    case "play":
        var urlString = o["url"]
        if let f = o["url-file"] { urlString = (try? String(contentsOfFile: f, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let urlString, let url = URL(string: urlString) else { return 64 }
        let ok = await Playback().run(url: url, label: o["label"] ?? "play", hold: Double(o["hold"] ?? "") ?? 5, seek: Double(o["seek"] ?? ""), userAgent: o["ua"], bounded: o["bounded"] != nil, noWait: o["nowait"] != nil)
        return ok ? 0 : 2
    case "e2e":
        guard let id = o.positional.first else { return 64 }
        do {
            if o["preconnect"] != nil { await preconnect() }
            let entered = Date()
            log("E2E url entered (clock starts)")
            let r = try await direct(id: id, clientKey: o["client"] ?? "visionos", visitor: visitorArg(o), dumpDir: o["dump-dir"])
            if let dir = o["dump-dir"] {
                if let u = r.hls { dump(dir, "direct-\(id)-hls.url", Data(u.absoluteString.utf8)) }
                if let u = r.audio140 { dump(dir, "direct-\(id)-140.url", Data(u.absoluteString.utf8)) }
                if let v = r.visitorData { dump(dir, "visitor-from-response.txt", Data(v.utf8)) }
            }
            let kind = o["kind"] ?? "hls"
            guard r.status == "OK", let url = kind == "hls" ? r.hls : r.audio140 else { log("E2E no \(kind) url (status \(r.status))"); return 3 }
            defer { log("E2E total since url entered: \(ms(entered)) (includes hold)") }
            let ok = await Playback().run(url: url, label: "e2e-\(kind)", hold: Double(o["hold"] ?? "") ?? 5, seek: Double(o["seek"] ?? ""), userAgent: o["ua"], bounded: o["bounded"] != nil, noWait: o["nowait"] != nil)
            return ok ? 0 : 2
        } catch { log("E2E FAILED \(error.localizedDescription)"); return 2 }
    case "jsbench":
        // Offline stand-in for YouTubeKit's solver workload: meriyah (the parser yt-ejs uses) parsing its own source.
        guard let path = o.positional.first, let src = try? String(contentsOfFile: path, encoding: .utf8), let ctx = JSContext() else { return 64 }
        ctx.exceptionHandler = { _, e in log("JSBENCH js error \(e?.toString() ?? "?")") }
        // Same shim YouTubeKit installs (SignatureSolver.swift:78-80); meriyah clones AST nodes with it.
        ctx.evaluateScript("globalThis.structuredClone = (value) => JSON.parse(JSON.stringify(value));")
        var t = Date()
        ctx.evaluateScript(src)
        log("JSBENCH evaluate meriyah (\(src.utf8.count) bytes) took=\(ms(t))")
        ctx.setObject(src, forKeyedSubscript: "input" as NSString)
        for i in 1...(Int(o.positional.dropFirst().first ?? "") ?? 5) {
            t = Date()
            let n = ctx.evaluateScript("meriyah.parse(input + input + input + input).body.length")?.toInt32() ?? -1
            log("JSBENCH parse #\(i) took=\(ms(t)) topLevelNodes=\(n)")
        }
        t = Date()
        let sum = ctx.evaluateScript("var s = 0; for (var i = 0; i < 30000000; i++) { s += i % 7 } s")?.toDouble() ?? -1
        log("JSBENCH tight loop 3e7 iterations took=\(ms(t)) sum=\(sum)")
        return 0
    default:
        print("unknown command \(command)")
        return 64
    }
}

Task { @MainActor in
    let code = await runMain()
    exit(code)
}
RunLoop.main.run()
