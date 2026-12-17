@preconcurrency import AVFoundation

/// Serves AVPlayer's reads of one audio file from memory. The whole file is downloaded once, in 1 MiB ranges: three at a time in the background, plus any chunk a read is waiting for. A track over the budget keeps its box headers for good and only the audio chunks nearest the last read; a dropped chunk is fetched again when read (ADR-0011). Nothing is written to disk.
@MainActor
final class RangeLoader: NSObject, AVAssetResourceLoaderDelegate {
    static let tooLongMessage = "This track is too long for the music player (over about 18 hours)."
    /// A track over 128 MiB whose boxes could not be read would have to be kept whole.
    static let unreadableMessage = "This track is too long for the music player (over about 2 hours)."
    private static let parallelFetches = 3
    /// How far past the box scan's frontier the background download may start a chunk.
    private static let scanLead = 8 * ByteRange.chunkSize

    let asset: AVURLAsset
    /// Why the last range was refused: an HTTP status, or 0 when there was no HTTP reply.
    private(set) var refusedStatus: Int?
    private var refusal: String?
    /// What the user should read when a start fails because of this loader, if it knows.
    var refusalMessage: String? {
        refusal ?? (refusedStatus == 403 ? PlaybackRules.playbackMessage(domain: "", code: 0, httpStatus: 403) : nil)
    }
    private var source: URL
    private let session: URLSession
    /// Set first thing in `cancelAll`: stops new fetches and refusals once the player is torn down.
    private var closed = false
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    /// The chunk start each live loading request is waiting for; a re-fetch that gives up reports only if one waits for it.
    private var waiting: [ObjectIdentifier: Int64] = [:]
    /// How many download workers wait for each chunk start; they count as waiting too.
    private var downloadWaits: [Int64: Int] = [:]
    /// In-flight fetches by chunk start. They outlive the loading request that started them, which may be cancelled while another one waits on the same chunk.
    private var fetches: [Int64: Task<Data?, Never>] = [:]
    private var cache: [Int64: Data] = [:]
    private let budget: Int64
    /// Bytes of audio chunks in `cache`.
    private var kept: Int64 = 0
    /// Only for a track over the budget.
    private var scan: BoxScan?
    /// Where the last read that needed audio, not kept headers, started; chunks are dropped farthest from it first.
    private var lastRead: Int64 = 0
    private var dropped: Set<Int64> = []
    private var drops = 0
    private var refetches = 0
    var onProgress: (@MainActor () -> Void)?
    /// Called once, with the text to show, for a track refused as too long (AVPlayer's own failure may not follow) or a re-fetch given up (AVPlayer reports nothing when a read fails after it is ready; measured: it plays on in silence).
    var onFailure: (@MainActor (String) -> Void)?
    /// Set by the first failure reported, so no second one follows.
    private var reported = false
    private var ahead = 0
    /// The chunk the audio reads are in: a look-ahead is tried once each time they enter one, not once per read.
    private var readChunk: Int64?
    /// Chunks whose fetch was started ahead of a read: if one gives up it says nothing, and a read waiting for it fetches it again.
    private var lookAhead: Set<Int64> = []
    /// Reads a fresh address for the stream after a 403; for `-musicSource` it is the same URL.
    private let refresh: @MainActor () async -> URL?
    private var refreshing: Task<URL?, Never>?
    private var lastRefresh: ContinuousClock.Instant?
    /// Bumped when a refresh starts, so a fetch can tell its failure came from an address already being replaced.
    private var addressGeneration = 0
    private var retries = 0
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

    /// `chunks` counts the HTTP requests made; `open` the loading requests that asked for the rest of the file; `scan` is `off` for a track within the budget.
    var stats: String {
        String(format: "fetched=%.1f/%.1fMB chunks=%d slowest=%.2fs first=%d redirected=%@ open=%d budget=%dMiB scan=%@ pinned=%.2fMB kept=%.1fMB dropped=%d refetched=%d ahead=%d retries=%d refreshed=%d", Double(fetched) / 1e6, Double(total ?? 0) / 1e6, requests, slowest, firstStatus ?? 0, redirected ? "true" : "false", openReads, Int(budget >> 20), scan.map { "\($0.state)" } ?? "off", Double(scan?.pinnedBytes ?? 0) / 1e6, Double(kept) / 1e6, drops, refetches, ahead, retries, addressGeneration)
    }

    /// With `loopbackOnly`, a redirect may not leave the loopback host.
    init(source: URL, loopbackOnly: Bool, budget: Int64, refresh: @escaping @MainActor () async -> URL?) {
        self.source = source
        self.budget = budget
        self.refresh = refresh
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
        refreshing?.cancel()
        pending = []
        tasks = [:]
        waiting = [:]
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
        MainActor.assumeIsolated {
            tasks.removeValue(forKey: ObjectIdentifier(loadingRequest))?.cancel()
            waiting[ObjectIdentifier(loadingRequest)] = nil
        }
    }

    private func serve(_ request: AVAssetResourceLoadingRequest) async {
        defer {
            tasks[ObjectIdentifier(request)] = nil
            waiting[ObjectIdentifier(request)] = nil
        }
        let data = request.dataRequest
        var offset = data?.currentOffset ?? 0
        // Without a data request only the file's size and type are wanted, which the first bytes give.
        if data?.requestsAllDataToEndOfResource == true { openReads += 1 }
        let end = data.map { $0.requestsAllDataToEndOfResource ? nil : $0.requestedOffset > .max - Int64($0.requestedLength) ? .max : $0.requestedOffset + Int64($0.requestedLength) - 1 } ?? 1
        while end.map({ offset <= $0 }) ?? true, let range = ByteRange.chunk(containing: offset, total: total) {
            let piece: Data
            if let pinned = scan?.pinned(from: offset, through: end) {
                piece = pinned
            } else {
                // Once the walk is done every read that is not pinned wants audio; set before the fetch so that storing the chunk drops the ones far from this read, not from the old one.
                if scan?.state == .done { lastRead = offset }
                waiting[ObjectIdentifier(request)] = range.lowerBound
                let body = await chunk(range)
                waiting[ObjectIdentifier(request)] = nil
                guard !request.isCancelled, !request.isFinished else { return }
                guard !Task.isCancelled else { return request.finishLoading(with: URLError(.cancelled)) }
                guard let body, let part = ByteRange.slice(offset: offset, end: end, chunkStart: range.lowerBound, length: body.count) else {
                    return request.finishLoading(with: URLError(.badServerResponse))
                }
                // Checked after the chunk arrived, which also scanned it: a header read during AVPlayer's walk must not move the anchor.
                if scan?.pinned(from: offset, through: offset) == nil {
                    lastRead = offset
                    if readChunk != range.lowerBound {
                        readChunk = range.lowerBound
                        fetchAhead(after: range)
                    }
                }
                piece = body.subdata(in: part)
            }
            if let info = request.contentInformationRequest, let total {
                info.contentType = AVFileType.m4a.rawValue
                info.contentLength = total
                info.isByteRangeAccessSupported = true
                info.isEntireLengthAvailableOnDemand = true
            }
            data?.respond(with: piece)
            offset += Int64(piece.count)
        }
        request.finishLoading()
    }

    private func chunk(_ range: ClosedRange<Int64>) async -> Data? {
        guard refusal == nil else { return nil }
        if let body = cache[range.lowerBound] { return body }
        guard !closed else { return nil }
        let sharing = lookAhead.contains(range.lowerBound)
        if fetches[range.lowerBound] == nil { fetches[range.lowerBound] = Task { await fetch(range) } }
        let body = await fetches[range.lowerBound]?.value
        // A look-ahead fetch that gave up said nothing; this read fetches the chunk itself, because AVPlayer never reads again after an error.
        if body == nil, sharing, !Task.isCancelled { return await chunk(range) }
        return body
    }

    /// AVPlayer reads only about 11 s ahead, and a retry or a re-read address can take longer; a chunk is about a minute.
    private func fetchAhead(after range: ClosedRange<Int64>) {
        guard scan?.state == .done, !closed, refusal == nil, let next = ByteRange.chunk(containing: range.upperBound + 1, total: total), dropped.contains(next.lowerBound), fetches[next.lowerBound] == nil else { return }
        ahead += 1
        lookAhead.insert(next.lowerBound)
        fetches[next.lowerBound] = Task { await fetch(next) }
    }

    private func startDownload(_ size: Int64) {
        guard !closed else { return }
        if size > budget { scan = BoxScan(total: size) }
        pending = ByteRange.chunks(total: size)
        downloads = (0..<Self.parallelFetches).map { _ in Task { await download() } }
    }

    private func downloadChunk(_ range: ClosedRange<Int64>) async -> Data? {
        downloadWaits[range.lowerBound, default: 0] += 1
        defer {
            downloadWaits[range.lowerBound, default: 1] -= 1
            if downloadWaits[range.lowerBound] == 0 { downloadWaits[range.lowerBound] = nil }
        }
        return await chunk(range)
    }

    private func scanFrontier() -> Int64? { scan?.state == .scanning ? scan?.frontier : nil }

    /// A refused chunk is logged by `fetch`; it ends this worker and, as the list empties, the others.
    private func download() async {
        while !Task.isCancelled, !pending.isEmpty {
            let range = pending.removeFirst()
            if cache[range.lowerBound] != nil || fetches[range.lowerBound] != nil || dropped.contains(range.lowerBound) { continue }
            // The scan holds the pieces past its frontier, which `kept` does not count: a late chunk must not let the download run on without bound.
            while let frontier = scanFrontier(), range.lowerBound - frontier > Self.scanLead {
                guard let behind = ByteRange.chunk(containing: frontier, total: total), await downloadChunk(behind) != nil else {
                    pending = []
                    return
                }
                if scanFrontier() == frontier { break }
            }
            if await downloadChunk(range) == nil {
                pending = []
                return
            }
        }
    }

    /// A chunk's first fetch fails at once, as before ADR-0011; a re-fetch of a dropped one, made during playback, is tried again as `PlaybackRules.fetchRecovery` says.
    private func fetch(_ range: ClosedRange<Int64>) async -> Data? {
        defer {
            fetches[range.lowerBound] = nil
            lookAhead.remove(range.lowerBound)
        }
        let again = dropped.contains(range.lowerBound)
        if again { refetches += 1 }
        var failures = 0
        while true {
            if let refreshing { _ = await refreshing.value }
            guard !closed, refusal == nil else { return nil }
            let generation = addressGeneration
            let (body, status) = await get(range, hurry: again)
            if let body {
                dropped.remove(range.lowerBound)
                store(body, at: range.lowerBound)
                return body
            }
            guard !Task.isCancelled, !closed, refusal == nil else { return nil }
            let recovery = again ? PlaybackRules.fetchRecovery(status: status, failures: failures, staleAddress: generation != addressGeneration, sinceRefresh: lastRefresh.map { $0.duration(to: .now) }) : .fail
            guard recovery != .fail else {
                // A give-up says nothing when it is a look-ahead's or no live read waits for the chunk: the chunk stays dropped and a later read fetches it again.
                if !(again && (lookAhead.contains(range.lowerBound) || !(waiting.values.contains(range.lowerBound) || downloadWaits[range.lowerBound] != nil))) {
                    refuse(status, at: range.lowerBound)
                    // The text a failure of that kind shows before ready; `MusicBackend.relay` swaps in the 403 message.
                    if again { report(refusedStatus ?? 0 == 0 ? PlaybackRules.playbackMessage(domain: NSURLErrorDomain, code: URLError.networkConnectionLost.rawValue, httpStatus: nil) : PlaybackRules.playbackMessage(domain: "AVFoundationErrorDomain", code: -11800, httpStatus: refusedStatus)) }
                }
                return nil
            }
            failures += 1
            retries += 1
            Log.event("music range retry status=\(status) offset=\(range.lowerBound)")
            if case .retry(let pause) = recovery { try? await Task.sleep(for: pause) } else { startRefresh() }
        }
    }

    /// One request for `range` (`hurry`: a re-fetch, which gives up sooner): the body if the reply is exactly that range, else nil and the HTTP status (0: no HTTP reply).
    private func get(_ range: ClosedRange<Int64>, hurry: Bool) async -> (body: Data?, status: Int) {
        guard !closed else { return (nil, 0) }
        var urlRequest = URLRequest(url: source)
        urlRequest.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")
        // A re-fetch is made during playback, where AVPlayer has about 11 s in hand: seconds without data before it counts as failed.
        if hurry { urlRequest.timeoutInterval = 10 }
        let started = ContinuousClock.now
        requests += 1
        let body: Data
        let response: URLResponse
        do {
            (body, response) = try await session.data(for: urlRequest)
        } catch {
            return (nil, 0)
        }
        guard !Task.isCancelled else { return (nil, 0) }
        let http = response as? HTTPURLResponse
        firstStatus = firstStatus ?? http?.statusCode
        // A reply is taken only if it is the range asked for, of the one size the first reply gave: a longer body would also break the memory bound.
        guard http?.statusCode == 206, let reply = ByteRange.parse(contentRange: http?.value(forHTTPHeaderField: "Content-Range")), total == nil || total == reply.total,
              reply.first == range.lowerBound, reply.last == min(range.upperBound, reply.total - 1), Int64(body.count) == reply.last - reply.first + 1 else {
            return (nil, http?.statusCode ?? 0)
        }
        guard !ByteRange.isTooLong(total: reply.total) else {
            Log.event("music track too long size=\(reply.total)")
            refusal = Self.tooLongMessage
            report(Self.tooLongMessage)
            return (nil, 0)
        }
        if total == nil {
            total = reply.total
            startDownload(reply.total)
        }
        if response.url != urlRequest.url { redirected = true }
        // A reply to an address replaced meanwhile must not bring it back.
        if urlRequest.url == source, let url = response.url { source = url }
        fetched += Int64(body.count)
        slowest = max(slowest, started.duration(to: .now) / .seconds(1))
        // URLSession's Data keeps its delivered pieces next to the flattened bytes (measured at twice the size); a copy holds them once.
        var own = Data(capacity: body.count)
        own.append(body)
        return (own, 206)
    }

    private func startRefresh() {
        guard refreshing == nil else { return }
        addressGeneration += 1
        lastRefresh = .now
        refreshing = Task {
            let url = await refresh()
            refreshing = nil
            if let url, !closed { source = url }
            Log.event(url == nil ? "music address refresh failed" : "music address refreshed")
            return url
        }
    }

    private func store(_ body: Data, at start: Int64) {
        kept += Int64(body.count) - Int64(cache.updateValue(body, forKey: start)?.count ?? 0)
        let scanning = scan?.state == .scanning
        scan?.feed(body, at: start)
        // A chunk the scan ignored while it was too far ahead stays cached; walk it once the frontier reaches it.
        while let frontier = scanFrontier(), let held = cache[frontier] {
            scan?.feed(held, at: frontier)
            if scan?.frontier == frontier { break }
        }
        if scanning, scan?.state == .failed, let total {
            Log.event("music boxes unreadable size=\(total)")
            // Such a track is kept whole, as before ADR-0011, which the 128 MiB cap allows only up to there.
            if total > ByteRange.memoryBudget {
                refusal = Self.unreadableMessage
                pending = []
                report(Self.unreadableMessage)
            }
        }
        evict()
        onProgress?()
    }

    private func evict() {
        guard kept > budget, scan?.state != .failed else { return }
        for start in ByteRange.evictions(sizes: cache.mapValues { Int64($0.count) }, budget: budget, anchor: lastRead) {
            kept -= Int64(cache.removeValue(forKey: start)?.count ?? 0)
            dropped.insert(start)
            drops += 1
        }
    }

    private func refuse(_ status: Int, at offset: Int64) {
        if refusedStatus == nil { Log.event("music range status=\(status) offset=\(offset)") }
        if refusedStatus ?? 0 == 0 { refusedStatus = status }
    }

    private func report(_ message: String) {
        guard !reported else { return }
        reported = true
        onFailure?(message)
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
