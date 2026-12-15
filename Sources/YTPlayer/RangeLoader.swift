@preconcurrency import AVFoundation

/// Serves AVPlayer's reads of one audio file from memory. The file is downloaded once, in aligned 1 MiB ranges, three at a time, starting when the first reply gives its size; a chunk a read waits for is fetched at once if it is not already on its way. Nothing is written to disk.
@MainActor
final class RangeLoader: NSObject, AVAssetResourceLoaderDelegate {
    /// AVPlayer reads the whole file before it starts, and again while playing, so every chunk stays: 128 MiB is about 2 hours of audio. Only a longer file drops the least recently used.
    private static let cachedChunks = 128
    private static let parallelFetches = 3

    let asset: AVURLAsset
    /// The status of the last reply that was not a partial-content one.
    private(set) var refusedStatus: Int?
    private var source: URL
    private let session = URLSession(configuration: .ephemeral)
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    /// In-flight fetches by chunk start. They outlive the loading request that started them, which may be cancelled while another one waits on the same chunk.
    private var fetches: [Int64: Task<Data?, Never>] = [:]
    private var cache: [Int64: Data] = [:]
    /// Cached chunk starts, least recently used first.
    private var recent: [Int64] = []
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

    init(source: URL) {
        self.source = source
        // A custom scheme is what makes AVFoundation ask this delegate instead of fetching the address itself.
        asset = AVURLAsset(url: URL(string: "ytp-audio://track.m4a")!)
        super.init()
        asset.resourceLoader.setDelegate(self, queue: .main)
    }

    func cancelAll() {
        tasks.values.forEach { $0.cancel() }
        fetches.values.forEach { $0.cancel() }
        downloads.forEach { $0.cancel() }
        pending = []
        tasks = [:]
        fetches = [:]
        session.invalidateAndCancel()
    }

    nonisolated func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        MainActor.assumeIsolated {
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
        let end = data.map { $0.requestsAllDataToEndOfResource ? nil : $0.requestedOffset + Int64($0.requestedLength) - 1 } ?? 1
        while end.map({ offset <= $0 }) ?? true, let range = ByteRange.chunk(containing: offset, total: total) {
            let body = await chunk(range)
            guard !Task.isCancelled, !request.isCancelled else { return }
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
        if let body = cache[range.lowerBound] {
            recent.removeAll { $0 == range.lowerBound }
            recent.append(range.lowerBound)
            return body
        }
        if fetches[range.lowerBound] == nil { fetches[range.lowerBound] = Task { await fetch(range) } }
        return await fetches[range.lowerBound]?.value
    }

    private func startDownload(_ size: Int64) {
        pending = Array(ByteRange.chunks(total: size).prefix(Self.cachedChunks))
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
        var urlRequest = URLRequest(url: source)
        urlRequest.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")
        let started = ContinuousClock.now
        requests += 1
        guard let (body, response) = try? await session.data(for: urlRequest), !Task.isCancelled else { return nil }
        let http = response as? HTTPURLResponse
        firstStatus = firstStatus ?? http?.statusCode
        guard http?.statusCode == 206, !body.isEmpty, let size = ByteRange.total(contentRange: http?.value(forHTTPHeaderField: "Content-Range")) else {
            if refusedStatus == nil { Log.event("music range status=\(http?.statusCode ?? 0) offset=\(range.lowerBound)") }
            refusedStatus = http?.statusCode ?? 0
            return nil
        }
        if total == nil { startDownload(size) }
        total = size
        if response.url != urlRequest.url { redirected = true }
        source = response.url ?? source
        fetched += Int64(body.count)
        slowest = max(slowest, started.duration(to: .now) / .seconds(1))
        cache[range.lowerBound] = body
        recent.append(range.lowerBound)
        if recent.count > Self.cachedChunks { cache[recent.removeFirst()] = nil }
        return body
    }
}
