import Foundation

struct VideoTitle: Equatable, Sendable {
    let title: String
    let author: String?
}

enum TitleResult: Equatable, Sendable {
    case found(VideoTitle), failed
    /// A definite answer that there is no title: status 400, 401, 404 or 410, or the right JSON from youtube.com that is too big, unreadable or has nothing to show. The video is not asked about again at later launches. Anything that may pass (a 403, 407 or 408, other 4xx, a 3xx or 5xx, a 200 of the wrong type, no answer at all) is `.failed`.
    case unavailable
    /// YouTube answered 429 (too many requests), so asking again would only make it worse.
    case refused
}

/// A video's title and channel from YouTube's oEmbed endpoint. The reply is untrusted: size, type, host and text are checked before any of it is shown.
enum TitleLookup {
    static let maxBytes = 16_384
    static let maxTitle = 200
    static let maxAuthor = 100

    /// `id` is a parsed video id (11 of [A-Za-z0-9_-]), so it needs no further encoding.
    static func url(for id: String) -> URL {
        URL(string: "https://www.youtube.com/oembed?format=json&url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3D\(id)")!
    }

    static func makeSession(_ configuration: URLSessionConfiguration = .ephemeral) -> URLSession {
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration, delegate: RefuseRedirects(), delegateQueue: nil)
    }

    static let session = makeSession()

    /// A 403 can be an IP block and a 404 a missing video; only the statuses that name the video itself count.
    static func definitelyNoTitle(status: Int) -> Bool {
        [400, 401, 404, 410].contains(status)
    }

    /// One GET, no retries; anything but `.found` comes with one log line saying why. The title text is never logged.
    @concurrent static func fetch(id: String, session: URLSession = TitleLookup.session) async -> TitleResult {
        var request = URLRequest(url: url(for: id))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard accepts(response) else {
                bytes.task.cancel()
                let status = (response as? HTTPURLResponse)?.statusCode
                Log.event("title id=\(id) failed=\(status.map { $0 == 200 ? "type" : "status \($0)" } ?? "type")")
                if status == 429 { return .refused }
                return status.map(definitelyNoTitle) == true ? .unavailable : .failed
            }
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if body.count > maxBytes {
                    bytes.task.cancel()
                    Log.event("title id=\(id) failed=size")
                    return .unavailable
                }
            }
            guard let title = parse(body) else {
                Log.event("title id=\(id) failed=json")
                return .unavailable
            }
            Log.event("title id=\(id) ok")
            return .found(title)
        } catch {
            if !Task.isCancelled { Log.event("title id=\(id) failed=network") }
            return .failed
        }
    }

    /// The reply is used only if it is a 200 with a JSON type from https://www.youtube.com.
    static func accepts(_ response: URLResponse) -> Bool {
        guard let response = response as? HTTPURLResponse else { return false }
        return response.statusCode == 200
            && response.url?.scheme == "https"
            && response.url?.host == "www.youtube.com"
            && response.mimeType == "application/json"
    }

    private struct Reply: Decodable {
        let title: String
        let author_name: String?
    }

    static func parse(_ body: Data) -> VideoTitle? {
        guard body.count <= maxBytes,
              let reply = try? JSONDecoder().decode(Reply.self, from: body),
              let title = clean(reply.title, limit: maxTitle) else { return nil }
        return VideoTitle(title: title, author: reply.author_name.flatMap { clean($0, limit: maxAuthor) })
    }

    static let maxMarks = 6

    /// Makes a hostile title harmless to show: control characters become spaces; private-use and format characters (bidi controls, zero-width spaces, tags) go, except ZWNJ and ZWJ, so emoji sequences survive; runs of combining marks are capped. A title with nothing visible left is nil.
    static func clean(_ text: String, limit: Int) -> String? {
        var scalars = String.UnicodeScalarView()
        var marks = 0
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .privateUse: continue
            case .format where scalar.value != 0x200C && scalar.value != 0x200D: continue
            case .format: break
            case .control:
                marks = 0
                scalars.append(" ")
                continue
            case .nonspacingMark, .enclosingMark:
                marks += 1
                if marks > maxMarks { continue }
            default: marks = 0
            }
            scalars.append(scalar)
        }
        let collapsed = String(scalars).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let result = String(collapsed.prefix(limit))
        return result.unicodeScalars.contains(where: isVisible) ? result : nil
    }

    /// Shows nothing. Unicode does not count the Braille blank or the object replacement as ignorable.
    static func isBlank(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "\u{2800}" || scalar == "\u{FFFC}" || scalar.properties.isDefaultIgnorableCodePoint
    }

    private static func isVisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark, .format: return false
        default: break
        }
        return !scalar.properties.isWhitespace && !isBlank(scalar)
    }
}

/// Refuses every redirect: the endpoint answers directly, and the 3xx itself then fails `accepts`.
private final class RefuseRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
