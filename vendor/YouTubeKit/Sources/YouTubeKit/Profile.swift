//
//  Profile.swift
//  YouTubeKit (start-time profiling patch, not upstream)
//

import Foundation

/// Timestamped `YTK` lines on stdout; times are seconds since `reset()` on a monotonic clock.
public enum YTKProfile {

    private static let lock = NSLock()
    nonisolated(unsafe) private static var origin = DispatchTime.now().uptimeNanoseconds
    nonisolated(unsafe) private static var dumped = false

    /// When set, the first `applySignature` writes the player JS and its n/sig challenges here.
    nonisolated(unsafe) public static var dumpDir: URL?

    /// Experiment switch: send no signatureTimestamp to InnerTube and skip the player JS download unless signatures need it.
    nonisolated(unsafe) public static var skipSTS = false

    /// Experiment switch: InnerTube clients to query instead of `[.tvSamsung, .visionOS, .web]`.
    nonisolated(unsafe) public static var clients: [String]?

    /// Experiment switch: don't fetch the watch page for ytcfg (no visitorData); implies nothing about signatures.
    nonisolated(unsafe) public static var noWatch = false

    public static func reset() {
        lock.withLock { origin = DispatchTime.now().uptimeNanoseconds }
    }

    public static func now() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds &- lock.withLock { origin }) / 1e9
    }

    public static func log(_ s: String) {
        let line = String(format: "YTK %8.3f ", now()) + s + "\n"
        FileHandle.standardOutput.write(Data(line.utf8))
    }

    /// Path-style parameter names of a manifest URL (values dropped), e.g. `expire,ei,ip,...`.
    static func hlsKeys(_ url: String) -> String {
        guard let u = URL(string: url) else { return "?" }
        let parts = u.pathComponents.filter { $0 != "/" }
        guard let i = parts.firstIndex(where: { $0.hasPrefix("hls_") }) else { return u.host ?? "?" }
        let rest = Array(parts[(i + 1)...])
        let keys = stride(from: 0, to: rest.count, by: 2).map { rest[$0] }
        return "\(u.host ?? "?")/\(parts[..<(i + 1)].joined(separator: "/")) keys=\(keys.joined(separator: ",")) query=\(u.query != nil)"
    }

    static func ms(_ seconds: Double) -> String { String(format: "%.1fms", seconds * 1000) }

    @discardableResult
    static func span<T>(_ label: String, _ body: () throws -> T) rethrows -> T {
        let start = now()
        defer { log("span \(label) start=\(String(format: "%.3f", start)) took=\(ms(now() - start)) thread=\(Thread.isMainThread ? "main" : "bg")") }
        return try body()
    }

    static func dumpOnce(js: String, nInputs: [String], sigInputs: [String], client: String) {
        guard let dir = dumpDir else { return }
        let first: Bool = lock.withLock { defer { dumped = true }; return !dumped }
        guard first else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? js.write(to: dir.appendingPathComponent("player.js"), atomically: true, encoding: .utf8)
        let obj: [String: Any] = ["n": nInputs, "sig": sigInputs, "client": client]
        if let d = try? JSONSerialization.data(withJSONObject: obj) {
            try? d.write(to: dir.appendingPathComponent("challenges.json"))
        }
        log("dumped player.js (\(js.utf8.count) bytes) + challenges (n=\(nInputs.count) sig=\(sigInputs.count)) to \(dir.path)")
    }

    // MARK: network

    private final class MetricsDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let label: String
        init(label: String) { self.label = label }

        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
            let iv = metrics.taskInterval
            YTKProfile.log("net-metrics \(label) taskInterval=\(ms(iv.duration)) redirects=\(metrics.redirectCount) transactions=\(metrics.transactionMetrics.count)")
            for (i, t) in metrics.transactionMetrics.enumerated() {
                func d(_ a: Date?, _ b: Date?) -> String {
                    guard let a, let b else { return "-" }
                    return ms(b.timeIntervalSince(a))
                }
                let fetch: String
                switch t.resourceFetchType {
                case .networkLoad: fetch = "network"
                case .localCache: fetch = "localCache"
                case .serverPush: fetch = "serverPush"
                default: fetch = "unknown"
                }
                let status = (t.response as? HTTPURLResponse)?.statusCode ?? -1
                YTKProfile.log("net-tx \(label)#\(i) fetch=\(fetch) status=\(status) host=\(t.request.url?.host ?? "?") proto=\(t.networkProtocolName ?? "-") reused=\(t.isReusedConnection) dns=\(d(t.domainLookupStartDate, t.domainLookupEndDate)) connect=\(d(t.connectStartDate, t.connectEndDate)) tls=\(d(t.secureConnectionStartDate, t.secureConnectionEndDate)) fetchStart→reqStart=\(d(t.fetchStartDate, t.requestStartDate)) reqStart→firstByte=\(d(t.requestStartDate, t.responseStartDate)) firstByte→end=\(d(t.responseStartDate, t.responseEndDate)) total=\(d(t.fetchStartDate, t.responseEndDate)) reqBody=\(t.countOfRequestBodyBytesSent) respHeaderBytes=\(t.countOfResponseHeaderBytesReceived) respBodyWire=\(t.countOfResponseBodyBytesReceived) respBodyDecoded=\(t.countOfResponseBodyBytesAfterDecoding) remote=\(t.remoteAddress ?? "-")")
            }
        }
    }

    static func data(for request: URLRequest, label: String) async throws -> (Data, URLResponse) {
        let start = now()
        log("net-begin \(label) \(request.httpMethod ?? "GET") \(request.url?.host ?? "?")\(request.url?.path ?? "")")
        let delegate = MetricsDelegate(label: label)
        do {
            let (data, response) = try await URLSession.shared.data(for: request, delegate: delegate)
            let h = response as? HTTPURLResponse
            let hdr = { (k: String) in h?.value(forHTTPHeaderField: k) ?? "-" }
            log("net-end \(label) start=\(String(format: "%.3f", start)) took=\(ms(now() - start)) status=\(h?.statusCode ?? -1) finalHost=\(response.url?.host ?? "?") bytes=\(data.count) content-encoding=\(hdr("Content-Encoding")) cache-control=\(hdr("Cache-Control")) age=\(hdr("Age"))")
            if !label.hasPrefix("probe:"), let host = response.url?.host, !host.hasSuffix("youtube.com") {
                log("WARNING \(label) redirected off youtube.com to \(host) (rate limit / captcha?)")
            }
            if h?.statusCode == 429 { log("WARNING \(label) HTTP 429") }
            return (data, response)
        } catch {
            log("net-error \(label) took=\(ms(now() - start)) \(error)")
            throw error
        }
    }
}
