import XCTest

final class TitleLookupTests: XCTestCase {
    private func response(status: Int = 200, url: String = "https://www.youtube.com/oembed?format=json", type: String? = "application/json") -> URLResponse {
        let headers = type.map { ["Content-Type": $0] }
        return HTTPURLResponse(url: URL(string: url)!, statusCode: status, httpVersion: "HTTP/2", headerFields: headers)!
    }

    func testURLForID() {
        XCTAssertEqual(
            TitleLookup.url(for: "aqz-KE-bpKQ").absoluteString,
            "https://www.youtube.com/oembed?format=json&url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3Daqz-KE-bpKQ"
        )
    }

    func testParsesRealShape() {
        let json = #"{"title":"Big Buck Bunny 60fps 4K - Official Blender Foundation Short Film","author_name":"Blender","type":"video","html":"<iframe width=\"200\" height=\"113\"></iframe>"}"#
        XCTAssertEqual(
            TitleLookup.parse(Data(json.utf8)),
            VideoTitle(title: "Big Buck Bunny 60fps 4K - Official Blender Foundation Short Film", author: "Blender")
        )
    }

    func testAuthorIsOptional() {
        XCTAssertEqual(TitleLookup.parse(Data(#"{"title":"T"}"#.utf8)), VideoTitle(title: "T", author: nil))
        XCTAssertEqual(TitleLookup.parse(Data(#"{"title":"T","author_name":" \n "}"#.utf8)), VideoTitle(title: "T", author: nil))
    }

    func testRejectsBadJSON() {
        for body in [#"{"author_name":"A"}"#, #"{"title":5}"#, "[]", #""x""#, #"{"title":" \n\t "}"#, ""] {
            XCTAssertNil(TitleLookup.parse(Data(body.utf8)), body)
        }
        XCTAssertNil(TitleLookup.parse(Data([0xFF, 0xFE, 0x7B])))
    }

    func testRejectsOversizedBody() {
        let padding = String(repeating: "x", count: TitleLookup.maxBytes)
        XCTAssertNil(TitleLookup.parse(Data(#"{"title":"T","pad":"\#(padding)"}"#.utf8)))
    }

    func testAccepts() {
        XCTAssertTrue(TitleLookup.accepts(response()))
        XCTAssertFalse(TitleLookup.accepts(response(status: 302)))
        XCTAssertFalse(TitleLookup.accepts(response(status: 401)))
        XCTAssertFalse(TitleLookup.accepts(response(status: 404)))
        XCTAssertFalse(TitleLookup.accepts(response(type: "text/html")))
        XCTAssertFalse(TitleLookup.accepts(response(type: nil)))
        XCTAssertFalse(TitleLookup.accepts(response(url: "https://youtube.com/oembed")))
        XCTAssertFalse(TitleLookup.accepts(response(url: "http://www.youtube.com/oembed")))
        XCTAssertFalse(TitleLookup.accepts(URLResponse(url: URL(string: "https://www.youtube.com/oembed")!, mimeType: "application/json", expectedContentLength: 1, textEncodingName: nil)))
    }

    func testCleanStripsControlAndBidi() {
        XCTAssertEqual(TitleLookup.clean("A\u{0}B\nC\u{202E}D\u{2066}", limit: 200), "A B CD")
    }

    func testCleanKeepsEmojiSequences() {
        XCTAssertEqual(TitleLookup.clean("👨‍👩‍👧 Mix", limit: 200), "👨‍👩‍👧 Mix")
    }

    func testCleanCapsLength() {
        XCTAssertEqual(TitleLookup.clean(String(repeating: "x", count: 500), limit: 200)?.count, 200)
        XCTAssertEqual(TitleLookup.clean(String(repeating: "👨‍👩‍👧", count: 300), limit: 200)?.count, 200)
    }

    func testCleanEmptyIsNil() {
        XCTAssertNil(TitleLookup.clean(" \n\t ", limit: 200))
    }
}
