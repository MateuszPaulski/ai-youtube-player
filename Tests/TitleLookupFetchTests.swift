import XCTest

/// Serves scripted replies to a session built by `TitleLookup.makeSession`, so `fetch` runs without a network.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    struct Script {
        var status = 200
        var type: String? = "application/json"
        var location: String?
        var chunks: [Data] = []
        var chunkDelay = 0.0
        var failsToConnect = false
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _script = Script()
    nonisolated(unsafe) private static var _requests = 0
    nonisolated(unsafe) private static var _delivered = 0
    nonisolated(unsafe) private static var _stopped = false

    static var script: Script {
        get { lock.withLock { _script } }
        set { lock.withLock { _script = newValue } }
    }
    static var requests: Int { lock.withLock { _requests } }
    static var delivered: Int { lock.withLock { _delivered } }
    static var stopped: Bool { lock.withLock { _stopped } }

    /// The session stops the protocol a moment after the task is cancelled.
    static func waitUntilStopped() async -> Bool {
        for _ in 0..<100 where !stopped { try? await Task.sleep(for: .milliseconds(10)) }
        return stopped
    }

    static func reset(_ script: Script) {
        lock.withLock {
            _script = script
            _requests = 0
            _delivered = 0
            _stopped = false
        }
    }

    private let queue = DispatchQueue(label: "stub")
    private var cancelled = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.withLock { Self._requests += 1 }
        let script = Self.script
        guard let url = request.url else { return }
        if script.failsToConnect { return client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) ?? () }
        var headers: [String: String] = [:]
        if let type = script.type { headers["Content-Type"] = type }
        if let location = script.location { headers["Location"] = location }
        let response = HTTPURLResponse(url: url, statusCode: script.status, httpVersion: "HTTP/2", headerFields: headers)!
        if let location = script.location, let target = URL(string: location) {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            // A refused redirect delivers nothing to a custom protocol, so hand the 3xx over; a followed one has stopped this instance by then.
            send([], delay: 0.05, response: response)
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        send(script.chunks[...], delay: script.chunkDelay)
    }

    private func send(_ chunks: ArraySlice<Data>, delay: Double, response: HTTPURLResponse? = nil) {
        queue.asyncAfter(deadline: .now() + delay) { [self] in
            guard !cancelled else { return }
            if let response { client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed) }
            guard let chunk = chunks.first else { return client?.urlProtocolDidFinishLoading(self) ?? () }
            Self.lock.withLock { Self._delivered += chunk.count }
            client?.urlProtocol(self, didLoad: chunk)
            send(chunks.dropFirst(), delay: delay)
        }
    }

    override func stopLoading() {
        queue.sync { cancelled = true }
        Self.lock.withLock { Self._stopped = true }
    }
}

final class TitleLookupFetchTests: XCTestCase {
    private let id = "aqz-KE-bpKQ"

    private func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return TitleLookup.makeSession(configuration)
    }

    func testFetchReturnsTitleForRealShape() async {
        let json = #"{"title":"Big Buck Bunny 60fps 4K - Official Blender Foundation Short Film","author_name":"Blender","type":"video","html":"<iframe></iframe>"}"#
        StubProtocol.reset(.init(chunks: [Data(json.utf8)]))
        let title = await TitleLookup.fetch(id: id, session: session())
        XCTAssertEqual(title, .found(VideoTitle(title: "Big Buck Bunny 60fps 4K - Official Blender Foundation Short Film", author: "Blender")))
        XCTAssertEqual(StubProtocol.requests, 1)
    }

    func testFetchStopsReadingAnOversizedBody() async {
        let chunk = Data(repeating: UInt8(ascii: "x"), count: 4096)
        let total = 20 * chunk.count
        StubProtocol.reset(.init(chunks: Array(repeating: chunk, count: 20), chunkDelay: 0.02))
        let title = await TitleLookup.fetch(id: id, session: session())
        XCTAssertEqual(title, .unavailable)
        let stopped = await StubProtocol.waitUntilStopped()
        XCTAssertTrue(stopped)
        XCTAssertLessThan(StubProtocol.delivered, total)
    }

    func testFetchRefusesRedirect() async {
        StubProtocol.reset(.init(status: 302, location: "https://example.com/elsewhere"))
        let title = await TitleLookup.fetch(id: id, session: session())
        XCTAssertEqual(title, .failed)
        XCTAssertEqual(StubProtocol.requests, 1)
    }

    func testFetchClassifiesEveryKindOfAnswer() async {
        let good = Data(#"{"title":"T"}"#.utf8)
        let cases: [(String, StubProtocol.Script, TitleResult)] = [
            ("found", .init(chunks: [good]), .found(VideoTitle(title: "T", author: nil))),
            ("wrong type", .init(type: "text/html", chunks: [good]), .failed),
            ("no type", .init(type: nil, chunks: [good]), .failed),
            ("bad json", .init(chunks: [Data("not json".utf8)]), .unavailable),
            ("empty title", .init(chunks: [Data(#"{"title":" "}"#.utf8)]), .unavailable),
            ("400", .init(status: 400, chunks: [good]), .unavailable),
            ("401", .init(status: 401, chunks: [good]), .unavailable),
            ("403", .init(status: 403, chunks: [good]), .failed),
            ("404", .init(status: 404, chunks: [good]), .unavailable),
            ("407", .init(status: 407, chunks: [good]), .failed),
            ("408", .init(status: 408, chunks: [good]), .failed),
            ("410", .init(status: 410, chunks: [good]), .unavailable),
            ("451", .init(status: 451, chunks: [good]), .failed),
            ("302", .init(status: 302, chunks: [good]), .failed),
            ("429", .init(status: 429, chunks: [good]), .refused),
            ("500", .init(status: 500, chunks: [good]), .failed),
            ("503", .init(status: 503, chunks: [good]), .failed),
            ("no connection", .init(failsToConnect: true), .failed),
        ]
        for (name, script, expected) in cases {
            StubProtocol.reset(script)
            let result = await TitleLookup.fetch(id: id, session: session())
            XCTAssertEqual(result, expected, name)
            XCTAssertEqual(StubProtocol.requests, 1, name)
        }
    }

    func testFetchReturnsPromptlyWhenCancelledMidBody() async throws {
        let chunk = Data(repeating: UInt8(ascii: "x"), count: 512)
        StubProtocol.reset(.init(chunks: Array(repeating: chunk, count: 50), chunkDelay: 0.1))
        let session = session(), id = id
        let task = Task { await TitleLookup.fetch(id: id, session: session) }
        while StubProtocol.delivered == 0 { try await Task.sleep(for: .milliseconds(10)) }
        let started = ContinuousClock.now
        task.cancel()
        let title = await task.value
        XCTAssertEqual(title, .failed)
        XCTAssertLessThan(started.duration(to: .now), .seconds(1))
        let stopped = await StubProtocol.waitUntilStopped()
        XCTAssertTrue(stopped)
    }
}
