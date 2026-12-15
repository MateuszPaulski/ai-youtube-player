import XCTest

final class PlayerKindTests: XCTestCase {
    func testParseIsCaseInsensitive() {
        XCTAssertEqual(PlayerKind.parse("embed"), .embed)
        XCTAssertEqual(PlayerKind.parse("EMBED"), .embed)
        XCTAssertNil(PlayerKind.parse("bogus"))
        XCTAssertNil(PlayerKind.parse(nil))
    }

    func testResolveFallsBackToEmbed() {
        XCTAssertEqual(PlayerKind.resolve("bogus"), .embed)
        XCTAssertEqual(PlayerKind.resolve(nil), .embed)
        XCTAssertEqual(PlayerKind.resolve("Embed"), .embed)
    }

    func testEmbedLoadsAsVideoWithinFifteenSeconds() {
        XCTAssertEqual(PlayerKind.embed.layout, .video)
        XCTAssertEqual(PlayerKind.embed.loadTimeout, .seconds(15))
    }
}
