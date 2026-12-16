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

    func testCleanCapsCombiningMarks() {
        let zalgo = "a" + String(repeating: "\u{0301}", count: 5000)
        XCTAssertEqual(TitleLookup.clean(zalgo, limit: 200), "a" + String(repeating: "\u{0301}", count: TitleLookup.maxMarks))
    }

    func testCleanCapSurvivesJoiners() throws {
        let text = "a" + String(repeating: "\u{301}\u{301}\u{301}\u{200D}", count: 1000)
        let result = try XCTUnwrap(TitleLookup.clean(text, limit: 200))
        XCTAssertLessThanOrEqual(result.unicodeScalars.filter { $0.properties.generalCategory == .nonspacingMark }.count, TitleLookup.maxMarks)
    }

    func testCleanDropsPrivateUseAndInvisibleFormat() {
        XCTAssertEqual(TitleLookup.clean("A\u{100000}B\u{200B}C\u{2060}D\u{FEFF}E\u{E0067}F", limit: 200), "ABCDEF")
    }

    func testCleanKeepsLegitimateMarksAndEmoji() {
        for text in ["e\u{0301}", "\u{2764}\u{FE0F}", "👨‍👩‍👧", "a\u{200C}b"] {
            XCTAssertEqual(TitleLookup.clean(text, limit: 200), text)
        }
    }

    func testCleanNeedsSomethingVisible() {
        for text in ["\u{3164}\u{2800}", "\u{115F}\u{1160}", "\u{FFA0}", "\u{0301}\u{0301}", "\u{200D}\u{200C}", "\u{FFFC}", "\u{2065}\u{E0080}", "\u{FE0F}"] {
            XCTAssertNil(TitleLookup.clean(text, limit: 200), text)
        }
        XCTAssertEqual(TitleLookup.clean("\u{3164} x", limit: 200), "\u{3164} x")
    }
}
