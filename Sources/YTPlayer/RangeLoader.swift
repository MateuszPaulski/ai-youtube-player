@preconcurrency import AVFoundation

/// Serves AVPlayer's reads of one audio file as bounded 1 MiB ranges. Left alone, AVPlayer asks for open-ended or whole-file ranges, which YouTube's media servers throttle to about the bitrate.
@MainActor
final class RangeLoader: NSObject, AVAssetResourceLoaderDelegate {
    let asset: AVURLAsset
    private var source: URL
    private let session = URLSession(configuration: .ephemeral)
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var total: Int64?
    private var fetched: Int64 = 0
    private var chunks = 0
    private var slowest = 0.0
    private var firstStatus: Int?
    private var redirected = false
    private var refusalLogged = false

    var stats: String {
        String(format: "fetched=%.1f/%.1fMB chunks=%d slowest=%.2fs first=%d redirected=%@", Double(fetched) / 1e6, Double(total ?? 0) / 1e6, chunks, slowest, firstStatus ?? 0, redirected ? "true" : "false")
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
        tasks = [:]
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
        let end = data.map { $0.requestsAllDataToEndOfResource ? nil : $0.requestedOffset + Int64($0.requestedLength) - 1 } ?? 1
        while let range = ByteRange.next(offset: offset, end: end, total: total) {
            var urlRequest = URLRequest(url: source)
            urlRequest.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")
            let started = ContinuousClock.now
            let body: Data
            let response: URLResponse
            do {
                (body, response) = try await session.data(for: urlRequest)
            } catch {
                guard !Task.isCancelled else { return }
                return request.finishLoading(with: error)
            }
            guard !Task.isCancelled, !request.isCancelled else { return }
            let http = response as? HTTPURLResponse
            firstStatus = firstStatus ?? http?.statusCode
            guard http?.statusCode == 206, !body.isEmpty, let size = ByteRange.total(contentRange: http?.value(forHTTPHeaderField: "Content-Range")) else {
                if !refusalLogged {
                    refusalLogged = true
                    Log.event("music range status=\(http?.statusCode ?? 0) offset=\(range.lowerBound)")
                }
                return request.finishLoading(with: URLError(.badServerResponse))
            }
            total = size
            if response.url != urlRequest.url { redirected = true }
            source = response.url ?? source
            if let info = request.contentInformationRequest {
                info.contentType = AVFileType.m4a.rawValue
                info.contentLength = size
                info.isByteRangeAccessSupported = true
                info.isEntireLengthAvailableOnDemand = true
            }
            data?.respond(with: body)
            offset += Int64(body.count)
            fetched += Int64(body.count)
            chunks += 1
            slowest = max(slowest, started.duration(to: .now) / .seconds(1))
        }
        request.finishLoading()
    }
}
