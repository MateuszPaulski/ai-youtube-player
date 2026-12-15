@preconcurrency import AVFoundation

/// Serves AVPlayer's reads of one audio file from memory. The whole file is downloaded once, in 1 MiB ranges: three at a time in the background, plus any chunk a read is waiting for. Nothing is written to disk.
@MainActor
final class RangeLoader: NSObject, AVAssetResourceLoaderDelegate {
    static let tooLongMessage = "This track is too long for the music player (over about 2 hours)."
    private static let parallelFetches = 3

    let asset: AVURLAsset
    /// Why the last range was refused: an HTTP status, or 0 when there was no HTTP reply.
    private(set) var refusedStatus: Int?
    private var tooLong = false
    /// What the user should read when a start fails because of this loader, if it knows.
    var refusalMessage: String? {
        if tooLong { return Self.tooLongMessage }
        return refusedStatus == 403 ? PlaybackRules.playbackMessage(domain: "", code: 0, httpStatus: 403) : nil
    }
    private var source: URL
    private let session: URLSession
    /// Set first thing in `cancelAll`: stops new fetches and refusals once the player is torn down.
    private var closed = false
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    /// In-flight fetches by chunk start. They outlive the loading request that started them, which may be cancelled while another one waits on the same chunk.
    private var fetches: [Int64: Task<Data?, Never>] = [:]
    private var cache: [Int64: Data] = [:]
    private var total: Int64?
    private var fetched: Int64 = 0
    private var requests = 0
    private var slowest = 0.0
    private var firstStatus: Int?
    private var redirected = false
    /// Chunks the background download still has to fetch, lowest first.
    private var pending: [ClosedRange<Int64>] = []
    private var downloads: [Task<Void, Never>] = []
    private var openReads = 0

    /// `chunks` counts the HTTP requests made; `open` the loading requests that asked for the rest of the file.
    var stats: String {
        String(format: "fetched=%.1f/%.1fMB chunks=%d slowest=%.2fs first=%d redirected=%@ open=%d", Double(fetched) / 1e6, Double(total ?? 0) / 1e6, requests, slowest, firstStatus ?? 0, redirected ? "true" : "false", openReads)
    }

    /// With `loopbackOnly`, a redirect may not leave the loopback host.
    init(source: URL, loopbackOnly: Bool) {
        self.source = source
        let configuration = URLSessionConfiguration.ephemeral
        // One request must not keep growing forever; the per-chunk timeout does not bound a slow trickle.
        configuration.timeoutIntervalForResource = 60
        session = URLSession(configuration: configuration, delegate: RedirectGuard(original: source, loopbackOnly: loopbackOnly), delegateQueue: nil)
        // A custom scheme is what makes AVFoundation ask this delegate instead of fetching the address itself; nothing the asset then names may load on its own.
        asset = AVURLAsset(url: URL(string: "ytp-audio://track.m4a")!, options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])
        super.init()
        asset.resourceLoader.setDelegate(self, queue: .main)
    }

    func cancelAll() {
        closed = true
        asset.cancelLoading()
        tasks.values.forEach { $0.cancel() }
        fetches.values.forEach { $0.cancel() }
        downloads.forEach { $0.cancel() }
        pending = []
        tasks = [:]
        fetches = [:]
    }

    /// Only here: every fetch Task holds the loader, so none can still be asking the session for a task.
    deinit { session.invalidateAndCancel() }

    nonisolated func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        MainActor.assumeIsolated {
            guard !closed else { return false }
            tasks[ObjectIdentifier(loadingRequest)] = Task { await serve(loadingRequest) }
            return true
        }
    }

    nonisolated func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        MainActor.assumeIsolated { tasks.removeValue(forKey: ObjectIdentifier(loadingRequest))?.cancel() }
    }

    private func serve(_ request: AVAssetResourceLoadingRequest) async {
        defer { tasks[ObjectIdentifier(request)] = nil }
        let data = request.dataRequest
        var offset = data?.currentOffset ?? 0
        // Without a data request only the file's size and type are wanted, which the first bytes give.
        if data?.requestsAllDataToEndOfResource == true { openReads += 1 }
        let end = data.map { $0.requestsAllDataToEndOfResource ? nil : $0.requestedOffset > .max - Int64($0.requestedLength) ? .max : $0.requestedOffset + Int64($0.requestedLength) - 1 } ?? 1
        while end.map({ offset <= $0 }) ?? true, let range = ByteRange.chunk(containing: offset, total: total) {
            let body = await chunk(range)
            guard !request.isCancelled, !request.isFinished else { return }
            guard !Task.isCancelled else { return request.finishLoading(with: URLError(.cancelled)) }
            guard let body, let part = ByteRange.slice(offset: offset, end: end, chunkStart: range.lowerBound, length: body.count) else {
                return request.finishLoading(with: URLError(.badServerResponse))
            }
            if let info = request.contentInformationRequest, let total {
                info.contentType = AVFileType.m4a.rawValue
                info.contentLength = total
                info.isByteRangeAccessSupported = true
                info.isEntireLengthAvailableOnDemand = true
            }
            data?.respond(with: body.subdata(in: part))
            offset += Int64(part.count)
        }
        request.finishLoading()
    }

    private func chunk(_ range: ClosedRange<Int64>) async -> Data? {
        if let body = cache[range.lowerBound] { return body }
        guard !closed else { return nil }
        if fetches[range.lowerBound] == nil { fetches[range.lowerBound] = Task { await fetch(range) } }
        return await fetches[range.lowerBound]?.value
    }

    private func startDownload(_ size: Int64) {
        guard !closed else { return }
        pending = ByteRange.chunks(total: size)
        downloads = (0..<Self.parallelFetches).map { _ in Task { await download() } }
    }

    /// A refused chunk is logged by `fetch`; it ends this worker and, as the list empties, the others.
    private func download() async {
        while !Task.isCancelled, !pending.isEmpty {
            let range = pending.removeFirst()
            if cache[range.lowerBound] != nil || fetches[range.lowerBound] != nil { continue }
            if await chunk(range) == nil {
                pending = []
                return
            }
        }
    }

    private func fetch(_ range: ClosedRange<Int64>) async -> Data? {
        defer { fetches[range.lowerBound] = nil }
        guard !closed else { return nil }
        var urlRequest = URLRequest(url: source)
        urlRequest.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")
        let started = ContinuousClock.now
        requests += 1
        let body: Data
        let response: URLResponse
        do {
            (body, response) = try await session.data(for: urlRequest)
        } catch {
            if !Task.isCancelled, !closed { refuse(0, at: range.lowerBound) }
            return nil
        }
        guard !Task.isCancelled else { return nil }
        let http = response as? HTTPURLResponse
        firstStatus = firstStatus ?? http?.statusCode
        // A reply is taken only if it is the range asked for, of the one size the first reply gave: a longer body would also break the memory bound.
        guard http?.statusCode == 206, let reply = ByteRange.parse(contentRange: http?.value(forHTTPHeaderField: "Content-Range")), total == nil || total == reply.total,
              reply.first == range.lowerBound, reply.last == min(range.upperBound, reply.total - 1), Int64(body.count) == reply.last - reply.first + 1 else {
            refuse(http?.statusCode ?? 0, at: range.lowerBound)
            return nil
        }
        guard !ByteRange.isTooLong(total: reply.total) else {
            Log.event("music track too long size=\(reply.total)")
            tooLong = true
            return nil
        }
        if total == nil {
            total = reply.total
            startDownload(reply.total)
        }
        if response.url != urlRequest.url { redirected = true }
        source = response.url ?? source
        fetched += Int64(body.count)
        slowest = max(slowest, started.duration(to: .now) / .seconds(1))
        cache[range.lowerBound] = body
        return body
    }

    private func refuse(_ status: Int, at offset: Int64) {
        if refusedStatus == nil { Log.event("music range status=\(status) offset=\(offset)") }
        if refusedStatus ?? 0 == 0 { refusedStatus = status }
    }
}

/// Refuses a redirect to another scheme, or off loopback for a loopback source; the redirect's own reply then counts as a refusal.
private final class RedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    private let original: URL
    private let loopbackOnly: Bool

    init(original: URL, loopbackOnly: Bool) {
        self.original = original
        self.loopbackOnly = loopbackOnly
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let trusted = request.url.map { StreamURL.isTrustedRedirect(from: original, to: $0, loopbackOnly: loopbackOnly) } ?? false
        completionHandler(trusted ? request : nil)
    }
}
