import XCTest

final class StreamURLTests: XCTestCase {
    private func url(_ s: String) -> URL { URL(string: s)! }

    func testOnlyHTTPSIsPlayable() {
        XCTAssertTrue(StreamURL.isPlayable(url("https://example.com/v")))
        XCTAssertTrue(StreamURL.isPlayable(url("HTTPS://example.com/v")))
        XCTAssertFalse(StreamURL.isPlayable(url("http://example.com/v")))
        XCTAssertFalse(StreamURL.isPlayable(url("file:///tmp/v.mp4")))
        XCTAssertFalse(StreamURL.isPlayable(url("data:text/plain,hi")))
        XCTAssertFalse(StreamURL.isPlayable(url("//example.com/v")))
    }

    func testItag() {
        XCTAssertEqual(StreamURL.itag(url("https://example.com/v?expire=1&itag=18&x=y")), 18)
        XCTAssertEqual(StreamURL.itag(url("https://example.com/v?itag=140")), 140)
    }

    func testMissingOrGarbageItag() {
        XCTAssertNil(StreamURL.itag(url("https://example.com/v?x=y")))
        XCTAssertNil(StreamURL.itag(url("https://example.com/v")))
        XCTAssertNil(StreamURL.itag(url("https://example.com/v?itag=abc")))
        XCTAssertNil(StreamURL.itag(url("https://example.com/v?itag=")))
    }

    func testQueryDecodesPercentEncoding() {
        XCTAssertEqual(StreamURL.query(url("https://example.com/v?name=a%20b%2Fc"), "name"), "a b/c")
        XCTAssertNil(StreamURL.query(url("https://example.com/v?name=1"), "other"))
    }

    func testDuration() {
        XCTAssertEqual(StreamURL.duration(url("https://example.com/v?itag=140&dur=634.624&x=y")), 634.624)
        XCTAssertNil(StreamURL.duration(url("https://example.com/v?itag=140")))
        for bad in ["abc", "0", "-1", "inf", "nan"] { XCTAssertNil(StreamURL.duration(url("https://example.com/v?dur=\(bad)")), bad) }
    }
}
