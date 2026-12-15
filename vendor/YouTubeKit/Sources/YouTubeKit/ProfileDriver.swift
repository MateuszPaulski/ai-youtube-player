//
//  ProfileDriver.swift
//  YouTubeKit (start-time profiling patch, not upstream)
//
//  Headless driver shared by the sandboxed app and the CLI:
//  -ytkProfile <id[,id|same,...]> [-ytkWhat both|streams|livestreams] [-ytkGap <s>] [-ytkDump 1] [-ytkSkipSTS 1]
//  -ytkBench <rounds> [-ytkDumpDir <dir>]   (offline: replays a dumped player.js + challenges, no network)
//

import Foundation
import Security
#if canImport(JavaScriptCore)
import JavaScriptCore
#endif

extension YTKProfile {

    public static var requested: Bool {
        CommandLine.arguments.contains("-ytkProfile") || CommandLine.arguments.contains("-ytkBench")
    }

    private static func arguments() -> [String: String] {
        var out: [String: String] = [:]
        let a = CommandLine.arguments
        var i = 1
        while i < a.count {
            if a[i].hasPrefix("-ytk"), i + 1 < a.count {
                out[String(a[i].dropFirst())] = a[i + 1]
                i += 2
            } else {
                i += 1
            }
        }
        return out
    }

    private static func processAge() -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&mib, 4, &info, &size, nil, 0)
        let tv = info.kp_proc.p_un.__p_starttime
        return Date().timeIntervalSince1970 - (TimeInterval(tv.tv_sec) + TimeInterval(tv.tv_usec) / 1_000_000)
    }

    private static func logEnvironment() {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        var entitlements = "?"
        var flags = "?"
        if SecCodeCopySelf([], &code) == errSecSuccess, let code,
           SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
           SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
           let dict = info as? [String: Any] {
            entitlements = ((dict[kSecCodeInfoEntitlementsDict as String] as? [String: Any])?.keys.sorted().joined(separator: ",")) ?? "none"
            if let f = dict[kSecCodeInfoFlags as String] as? UInt32 { flags = String(format: "0x%x%@", f, f & 0x10000 != 0 ? "(runtime)" : "") }
        }
        log("env pid=\(getpid()) processAge=\(String(format: "%.3f", processAge()))s exe=\(CommandLine.arguments[0].split(separator: "/").suffix(3).joined(separator: "/")) bundleID=\(Bundle.main.bundleIdentifier ?? "-") home=\(NSHomeDirectory()) sandboxContainer=\(ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] ?? "none") codeFlags=\(flags) entitlements=[\(entitlements)] JSC_useJIT=\(ProcessInfo.processInfo.environment["JSC_useJIT"] ?? "unset")")
    }

    private static func jitProbe() {
#if canImport(JavaScriptCore)
        let ctx = JSContext()!
        let r = ctx.evaluateScript("(() => { const t = Date.now(); let x = 0; for (let i = 0; i < 20000000; i++) { x = (x + i * 7) % 1000003; } return (Date.now() - t) + 'ms'; })()")?.toString() ?? "-"
        log("jit-probe 20M-iteration JS loop took \(r) (JIT ≈ tens of ms, interpreter-only ≈ 1 s+)")
#endif
    }

    /// Runs what the arguments ask for and returns the exit code.
    public static func runDriver() async -> Int32 {
        let a = arguments()
        logEnvironment()
        defer { jitProbe() }

        if let rounds = a["ytkBench"].flatMap(Int.init) {
            let dir = a["ytkDumpDir"].map { URL(fileURLWithPath: $0) } ?? URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ytk-dump")
            do { try benchSolver(dir: dir, rounds: rounds) } catch { log("bench ERROR \(error)"); return 4 }
            return 0
        }

        guard let list = a["ytkProfile"] else { return 1 }
        let what = a["ytkWhat"] ?? "both"
        let gap = Double(a["ytkGap"] ?? "") ?? 3
        if a["ytkDump"] != nil { dumpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ytk-dump") }
        skipSTS = a["ytkSkipSTS"] != nil
        noWatch = a["ytkNoWatch"] != nil
        clients = a["ytkClients"].map { $0.split(separator: "+").map(String.init) }
        let probe = a["ytkProbe"] != nil

        var last: YouTube?
        for (i, item) in list.split(separator: ",").map(String.init).enumerated() {
            if i > 0 { try? await Task.sleep(nanoseconds: UInt64(gap * 1e9)) }
            let reused = item == "same" && last != nil
            let yt = reused ? last! : YouTube(videoID: item, methods: [.local])
            last = yt
            reset()
            log("extraction#\(i) begin id=\(yt.videoID) instance=\(reused ? "reused" : "new") what=\(what) skipSTS=\(skipSTS) noWatch=\(noWatch) clients=\(clients ?? ["default"])")
            do {
                var streamsCount = -1, hlsCount = -1
                var streamsTook = 0.0, livestreamsTook = 0.0
                var a140 = "-"
                var hlsURL: URL?
                if what == "streams" || what == "both" {
                    let t = now()
                    let s = try await yt.streams
                    streamsTook = now() - t
                    streamsCount = s.count
                    if let x = s.first(where: { $0.itag.itag == 140 }) { a140 = String(format: "%.1fs", x.availableAt.timeIntervalSinceNow) }
                }
                if what == "livestreams" || what == "both" {
                    let t = now()
                    let l = try await yt.livestreams
                    livestreamsTook = now() - t
                    hlsCount = l.count
                    hlsURL = l.first?.url
                }
                log("RESULT extraction#\(i) id=\(yt.videoID) instance=\(reused ? "reused" : "new") what=\(what) total=\(ms(now())) streamsCall=\(ms(streamsTook)) livestreamsCall=\(ms(livestreamsTook)) streams=\(streamsCount) hls=\(hlsCount) itag140AvailableIn=\(a140)")
                if probe { await probeRaw(yt: yt, hls: hlsURL) }
            } catch {
                log("RESULT extraction#\(i) id=\(yt.videoID) ERROR \(error)")
                return 3
            }
        }
        return 0
    }

    /// Checks that URLs used without any JS work actually serve: the HLS manifest, and itag 140 straight from a client response.
    private static func probeRaw(yt: YouTube, hls: URL?) async {
        if let hls {
            var r = URLRequest(url: hls)
            r.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
            if let (d, resp) = try? await data(for: r, label: "probe:hlsManifest") {
                let text = String(data: d, encoding: .utf8) ?? ""
                log("probe hls status=\((resp as? HTTPURLResponse)?.statusCode ?? -1) bytes=\(d.count) variants=\(text.components(separatedBy: "#EXT-X-STREAM-INF").count - 1) audioGroups=\(text.components(separatedBy: "TYPE=AUDIO").count - 1)")
            }
        }
        guard let infos = try? await yt.videoInfos else { return }
        for info in infos {
            let all = (info.streamingData?.formats ?? []) + (info.streamingData?.adaptiveFormats ?? [])
            guard let f = all.first(where: { $0.itag == 140 }), let s = f.url, let u = URL(string: s) else {
                log("probe itag140 client=\(info.profileClient) no plain URL (signatureCipher=\(all.first(where: { $0.itag == 140 })?.signatureCipher != nil))")
                continue
            }
            let hasN = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.contains { $0.name == "n" } ?? false
            var r = URLRequest(url: u)
            r.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
            if let (d, resp) = try? await data(for: r, label: "probe:itag140:\(info.profileClient)") {
                let h = resp as? HTTPURLResponse
                log("probe itag140 client=\(info.profileClient) raw URL (no JS) hasN=\(hasN) status=\(h?.statusCode ?? -1) bytes=\(d.count) contentRange=\(h?.value(forHTTPHeaderField: "Content-Range") ?? "-") availableIn=\(String(format: "%.1f", info.streamsAvailableAt.timeIntervalSinceNow))s")
            }
        }
    }

    // MARK: offline solver bench

    static func benchSolver(dir: URL, rounds: Int) throws {
#if canImport(JavaScriptCore)
        let js = try String(contentsOf: dir.appendingPathComponent("player.js"), encoding: .utf8)
        let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("challenges.json"))) as? [String: Any] ?? [:]
        let request = SignatureSolver.SolveRequest(nInputs: obj["n"] as? [String] ?? [], sigInputs: obj["sig"] as? [String] ?? [])
        log("bench player.js=\(js.utf8.count) bytes n=\(request.nInputs.count) sig=\(request.sigInputs.count) from client=\(obj["client"] ?? "?")")
        for r in 0..<rounds {
            reset()
            var t = now()
            let full = try SignatureSolver(js: js)
            let initA = now() - t
            t = now()
            let reference = try full.batchSolve(request: request)
            log("bench#\(r) A fresh solver + full preprocess (YouTubeKit today, per client): init=\(ms(initA)) solve=\(ms(now() - t)) total=\(ms(initA + now() - t))")

            t = now()
            let (viaPre, pre) = try full.profilePreprocess(request: request)
            log("bench#\(r) A' same context, full preprocess again: \(ms(now() - t)) preprocessed=\(pre.utf8.count) bytes")

            t = now()
            let warm = try full.profileSolve(preprocessed: pre, request: request)
            log("bench#\(r) B same context, solve from cached preprocessed player: \(ms(now() - t))")

            t = now()
            let fresh = try SignatureSolver(js: "")
            let initC = now() - t
            t = now()
            let cold = try fresh.profileSolve(preprocessed: pre, request: request)
            log("bench#\(r) C new context, solve from cached preprocessed player: init=\(ms(initC)) solve=\(ms(now() - t))")

            let same = [viaPre, warm, cold].allSatisfy { $0.nMap == reference.nMap && $0.sigMap == reference.sigMap }
            log("bench#\(r) results identical across A/A'/B/C: \(same) (n solved=\(reference.nMap.count) sig solved=\(reference.sigMap.count))")
        }
        // Three full solves (one per client, as YouTubeKit does) on separate VMs at the same time instead of one after another.
        let t = now()
        DispatchQueue.concurrentPerform(iterations: 3) { _ in
            _ = try? SignatureSolver(js: js).batchSolve(request: request)
        }
        log("bench parallel: 3 fresh solvers with full preprocess, run concurrently: wall=\(ms(now() - t))")
#endif
    }
}
