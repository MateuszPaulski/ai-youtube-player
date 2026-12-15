import XCTest

final class YouTubeURLTests: XCTestCase {
    private let id = "dQw4w9WgXcQ"

    private func request(_ s: String, start: Int = 0, line: UInt = #line) {
        XCTAssertEqual(YouTubeURL.parse(s), VideoRequest(id: id, start: start), s, line: line)
    }

    func testBareID() { request(id); request("  \(id)\n") }

    func testWatchForms() {
        request("https://www.youtube.com/watch?v=\(id)")
        request("http://youtube.com/watch?v=\(id)")
        request("m.youtube.com/watch?v=\(id)")
        request("www.youtube.com/watch?v=\(id)")
        request("https://music.youtube.com/watch?v=\(id)")
        request("https://WWW.YouTube.com/watch?v=\(id)")
    }

    func testPathForms() {
        request("https://youtu.be/\(id)")
        request("youtu.be/\(id)")
        request("https://www.youtube.com/shorts/\(id)")
        request("https://www.youtube.com/live/\(id)")
        request("https://www.youtube.com/embed/\(id)")
        request("https://www.youtube.com/v/\(id)")
        request("https://www.youtube-nocookie.com/embed/\(id)")
    }

    func testExtraParametersAndStart() {
        request("https://www.youtube.com/watch?v=\(id)&list=PL123&si=abc&t=42", start: 42)
        request("https://youtu.be/\(id)?si=x&t=1m5s", start: 65)
        request("https://www.youtube.com/watch?v=\(id)&start=7", start: 7)
        request("youtube.com/watch?v=\(id)&x=http://a")
    }

    func testTimeFormats() {
        request("youtu.be/\(id)?t=90", start: 90)
        request("youtu.be/\(id)?t=90s", start: 90)
        request("youtu.be/\(id)?t=1m30s", start: 90)
        request("youtu.be/\(id)?t=1h2m3s", start: 3723)
        request("youtu.be/\(id)?t=1m30", start: 90)
        request("youtu.be/\(id)?t=1m999999999", start: 0)
        request("youtu.be/\(id)?t=abc", start: 0)
        request("youtu.be/\(id)?t=1x", start: 0)
        request("youtu.be/\(id)?t=", start: 0)
        request("youtu.be/\(id)?t=9223372036854775807h", start: 0)
        request("youtu.be/\(id)?t=99999999999999999999", start: 0)
        request("youtu.be/\(id)?t=999999999h999999999h", start: 0)
    }

    func testRejected() {
        for s in ["https://vimeo.com/123", "https://notyoutube.com/watch?v=\(id)", "youtube.com/watch",
                  "https://www.youtube.com/watch?v=dQw4w9WgXc", "", "hello world", "javascript:alert(1)",
                  "ftp://youtube.com/watch?v=\(id)", "ftp://youtube.com/watch?v=\(id)&x=https://a", "https://youtube.com.evil.com/watch?v=\(id)"] {
            XCTAssertNil(YouTubeURL.parse(s), s)
        }
    }

    func testParseURL() {
        XCTAssertNil(YouTubeURL.parseURL(id))
        XCTAssertNil(YouTubeURL.parseURL("  \(id)\n"))
        XCTAssertEqual(YouTubeURL.parseURL("https://youtu.be/\(id)"), VideoRequest(id: id, start: 0))
        XCTAssertEqual(YouTubeURL.parseURL("youtu.be/\(id)"), VideoRequest(id: id, start: 0))
        XCTAssertNil(YouTubeURL.parseURL("watch this https://youtu.be/\(id)"))
    }
}
