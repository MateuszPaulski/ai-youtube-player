import Foundation
import JavaScriptCore

/// Offline: `-warm solver [-player 1ba5f3ca] [-n 3]` times the pipeline of YouTubeKit's `SignatureSolver` (same shims and
/// resources, copied) on a player JS taken from the URL cache. No network: `URLCache.cachedResponse` only.
enum SolverBench {
    static func run() {
        let id = W.s("player") ?? "1ba5f3ca"
        let key = URL(string: "https://www.youtube.com/s/player/\(id)/tv-player-ias.vflset/tv-player-ias.js")!
        guard let cached = URLCache.shared.cachedResponse(for: URLRequest(url: key)), let js = String(data: cached.data, encoding: .utf8) else {
            W.log("FAIL player \(id) not in URL cache"); exit(2)
        }
        guard let res = Bundle.main.url(forResource: "YouTubeKit_YouTubeKit", withExtension: "bundle").flatMap(Bundle.init(url:)) else {
            W.log("FAIL resource bundle"); exit(2)
        }
        W.log("solver player=\(id) jsBytes=\(cached.data.count) jit=\(ProcessInfo.processInfo.environment["JSC_useJIT"] ?? "default")")

        func context() -> JSContext {
            let ctx = JSContext(virtualMachine: JSVirtualMachine())!
            ctx.exceptionHandler = { _, exc in W.log("JSC error \(exc?.toString() ?? "?")") }
            ctx.evaluateScript(#"""
                globalThis.XMLHttpRequest = { prototype: {} };
                globalThis.URL = class URL {
                    constructor(url) {
                        this.href = url;
                        const match = url.match(/^(https?:)\/\/([^/:]+)(:(\d+))?(\/[^?#]*)?(\?[^#]*)?(#.*)?$/);
                        this.protocol = match ? match[1] : '';
                        this.hostname = match ? match[2] : '';
                        this.port = match && match[4] ? match[4] : '';
                        this.pathname = match && match[5] ? match[5] : '/';
                        this.search = match && match[6] ? match[6] : '';
                        this.hash = match && match[7] ? match[7] : '';
                    }
                };
                globalThis.navigator = { userAgent: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36' };
                const window = Object.assign(Object.create(null), globalThis);
                window.location = new URL("https://www.youtube.com/watch?v=youtubekit-wins");
                const document = {};
                let self = globalThis;
            """#)
            for (name, ext) in [("meriyah", "umd.js"), ("astring", "umd.js")] {
                ctx.evaluateScript(try! String(contentsOf: res.url(forResource: name, withExtension: ext)!, encoding: .utf8))
            }
            ctx.evaluateScript(#"""
                function require(name) {
                    const module = { meriyah: globalThis.meriyah, astring: globalThis.astring }[name];
                    if (!module) { throw new Error(`Missing library: ${name}`); }
                    return module;
                }
                if (typeof globalThis.structuredClone !== "function") {
                    globalThis.structuredClone = (value) => JSON.parse(JSON.stringify(value));
                }
            """#)
            ctx.evaluateScript(try! String(contentsOf: res.url(forResource: "yt_ejs_helper", withExtension: "js")!, encoding: .utf8))
            return ctx
        }

        let requests: [[String: Any]] = [
            ["type": "n", "challenges": ["kYtB8U3aZ1xzAqP"]],
            ["type": "sig", "challenges": [String(repeating: "AOq0QJ8wRgIhAKz3", count: 7)]],
        ]
        func solve(_ ctx: JSContext, _ input: [String: Any]) -> [String: Any] {
            let json = String(data: try! JSONSerialization.data(withJSONObject: input), encoding: .utf8)!
            ctx.setObject(json, forKeyedSubscript: "swiftInput" as NSString)
            let out = ctx.evaluateScript("JSON.stringify(jsc.default(JSON.parse(swiftInput)))")?.toString() ?? "{}"
            return (try? JSONSerialization.jsonObject(with: Data(out.utf8))) as? [String: Any] ?? [:]
        }
        func timed<T>(_ label: String, _ body: () -> T) -> T {
            let w0 = Date(), c0 = W.cpu()
            let r = body()
            W.log("solver \(label) wall=\(W.since(w0)) cpu=\(W.f(W.cpu() - c0))")
            return r
        }

        var preprocessed: String?
        for i in 1...Int(W.d("n") ?? 3) {
            let ctx = timed("#\(i) context+libs") { context() }
            let out = timed("#\(i) solve raw player (YouTubeKit's path)") {
                solve(ctx, ["type": "player", "player": js, "requests": requests, "output_preprocessed": true])
            }
            let kinds = (out["responses"] as? [[String: Any]])?.map { $0["type"] as? String ?? "?" } ?? []
            W.log("solver #\(i) responses=\(kinds)")
            preprocessed = out["preprocessed_player"] as? String
            _ = timed("#\(i) same context, raw player again") {
                solve(ctx, ["type": "player", "player": js, "requests": requests, "output_preprocessed": false])
            }
        }
        if let preprocessed {
            W.log("solver preprocessedBytes=\(preprocessed.utf8.count)")
            for i in 1...3 {
                let ctx = timed("pre#\(i) context+libs") { context() }
                let out = timed("pre#\(i) solve preprocessed player (needs library change)") {
                    solve(ctx, ["type": "preprocessed_player", "preprocessed_player": preprocessed, "requests": requests])
                }
                W.log("solver pre#\(i) responses=\((out["responses"] as? [[String: Any]])?.map { $0["type"] as? String ?? "?" } ?? [])")
            }
        }
        W.log("done cpuTotal=\(W.f(W.cpu()))")
        exit(0)
    }
}
