import XCTest

final class PlayerKindTests: XCTestCase {
    func testParseIsCaseInsensitive() {
        XCTAssertEqual(PlayerKind.parse("embed"), .embed)
        XCTAssertEqual(PlayerKind.parse("NATIVE"), .native)
        XCTAssertEqual(PlayerKind.parse("MUSIC"), .music)
        XCTAssertNil(PlayerKind.parse("bogus"))
        XCTAssertNil(PlayerKind.parse(""))
        XCTAssertNil(PlayerKind.parse(nil))
    }

    func testResolveFallsBackToEmbed() {
        XCTAssertEqual(PlayerKind.resolve("bogus"), .embed)
        XCTAssertEqual(PlayerKind.resolve(nil), .embed)
        XCTAssertEqual(PlayerKind.resolve("Native"), .native)
    }

    func testEveryKindHasATitleAndAVideoLayout() {
        XCTAssertEqual(PlayerKind.allCases, [.embed, .native, .music])
        XCTAssertEqual(Set(PlayerKind.allCases.map(\.title)).count, PlayerKind.allCases.count)
        XCTAssertTrue(PlayerKind.allCases.allSatisfy { $0.layout == .video })
    }

    func testOnlyNativeAndMusicShowTitle() {
        XCTAssertEqual(PlayerKind.allCases.filter(\.showsTitle), [.native, .music])
    }

    func testLoadTimeouts() {
        XCTAssertEqual(PlayerKind.embed.loadTimeout, .seconds(15))
        XCTAssertEqual(PlayerKind.native.loadTimeout, .seconds(20))
        XCTAssertEqual(PlayerKind.music.loadTimeout, .seconds(60))
    }
}
