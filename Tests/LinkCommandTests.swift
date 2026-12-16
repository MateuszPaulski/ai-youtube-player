import XCTest

final class LinkCommandTests: XCTestCase {
    private let a = VideoRequest(id: "aqz-KE-bpKQ", start: 0)
    private let b = VideoRequest(id: "jNQXAC9IVRw", start: 0)

    private func parse(_ link: String) throws -> LinkCommand? {
        LinkCommand.parse(try XCTUnwrap(URL(string: link), "Foundation rejected the test link"))
    }

    private func encoded(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "A-Za-z0-9-._~")) ?? value
    }

    func testAddInOrder() throws {
        let command = try parse("aiytplayer://add?url=aqz-KE-bpKQ&url=jNQXAC9IVRw")
        XCTAssertEqual(command, LinkCommand(action: .add, requests: [a, b], dropped: 0))
    }

    func testPlayAction() throws {
        XCTAssertEqual(try parse("aiytplayer://play?url=aqz-KE-bpKQ")?.action, .play)
    }

    func testActionIsCaseInsensitive() throws {
        XCTAssertEqual(try parse("aiytplayer://ADD?url=aqz-KE-bpKQ")?.action, .add)
        XCTAssertEqual(try parse("aiytplayer://Play?url=aqz-KE-bpKQ")?.action, .play)
    }

    func testSchemeMustBeOurs() throws {
        XCTAssertEqual(try parse("aiytplayer-dbg://add?url=aqz-KE-bpKQ")?.requests, [a])
        XCTAssertEqual(try parse("AIYTPLAYER://add?url=aqz-KE-bpKQ")?.requests, [a])
        XCTAssertNil(try parse("https://add?url=aqz-KE-bpKQ"))
        XCTAssertNil(try parse("ytplayer://add?url=aqz-KE-bpKQ"))
        XCTAssertNil(try parse("file:///add?url=aqz-KE-bpKQ"))
    }

    func testUnknownActionIsNil() throws {
        XCTAssertNil(try parse("aiytplayer://delete?url=aqz-KE-bpKQ"))
        XCTAssertNil(try parse("aiytplayer://remove?url=aqz-KE-bpKQ"))
        XCTAssertNil(try parse("aiytplayer:add?url=aqz-KE-bpKQ"))
        XCTAssertNil(try parse("aiytplayer:///add?url=aqz-KE-bpKQ"))
    }

    func testPathIsRejected() throws {
        XCTAssertNil(try parse("aiytplayer://add/x?url=aqz-KE-bpKQ"))
        XCTAssertEqual(try parse("aiytplayer://add/?url=aqz-KE-bpKQ")?.requests, [a])
    }

    func testOnlyABareAddressIsAccepted() throws {
        let url = "?url=aqz-KE-bpKQ"
        XCTAssertNil(try parse("aiytplayer://add/delete/%FF" + url), "path with an invalid percent byte")
        XCTAssertNil(try parse("aiytplayer://add/%2e%2e/play" + url))
        XCTAssertNil(try parse("aiytplayer://add@play" + url), "user info")
        XCTAssertNil(try parse("aiytplayer://add:secret@play" + url))
        XCTAssertNil(try parse("aiytplayer://@add" + url))
        XCTAssertNil(try parse("aiytplayer://add:80" + url), "port")
        XCTAssertNil(try parse("aiytplayer://%61dd" + url), "percent-encoded host")
        XCTAssertNil(try parse("aiytplayer://add" + url + "#x"), "fragment")
        XCTAssertNil(try parse("aiytplayer://add%FF@play" + url), "user info with an invalid byte")
        XCTAssertNil(try parse("aiytplayer://%FF@add" + url))
        XCTAssertNil(try parse("aiytplayer://add" + url + "#%FF"), "fragment with an invalid byte")
        XCTAssertNil(try parse("aiytplayer://add:" + url), "empty port")
        XCTAssertNil(try parse("aiytplayer://add:/" + url))
        XCTAssertNil(try parse("aiytplayer://add//" + url), "second slash")
        XCTAssertEqual(try parse("aiytplayer://add" + url)?.action, .add)
        XCTAssertEqual(try parse("aiytplayer://add/" + url)?.action, .add)
        XCTAssertEqual(try parse("aiytplayer://PLAY" + url)?.action, .play)
        XCTAssertEqual(try parse("AIYTPLAYER-DBG://Add" + url)?.action, .add)
        XCTAssertEqual(try parse("aiytplayer-dbg://add/" + url)?.action, .add)
    }

    func testNonYouTubeValuesDropped() throws {
        let hostile = [
            "https://vimeo.com/1",
            "javascript:alert(1)",
            "file:///etc/passwd",
            encoded("aiytplayer://play?url=aqz-KE-bpKQ"),
            "https://evil.example/watch?v=aqz-KE-bpKQ",
            "https://www.youtube.com/playlist?list=PL0123456789",
            "https://www.youtube.com/@channel",
        ]
        let query = (hostile + ["jNQXAC9IVRw"]).map { "url=" + $0 }.joined(separator: "&")
        let command = try XCTUnwrap(parse("aiytplayer://add?" + query))
        XCTAssertEqual(command.requests, [b])
        XCTAssertEqual(command.dropped, 7)
    }

    func testDoubleEncodedValueDropped() throws {
        XCTAssertNil(try parse("aiytplayer://add?url=https%253A%252F%252Fyoutu.be%252Faqz-KE-bpKQ"))
    }

    func testEncodedLinkKeepsStartTime() throws {
        let command = try parse("aiytplayer://add?url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3Daqz-KE-bpKQ%26t%3D90")
        XCTAssertEqual(command?.requests, [VideoRequest(id: "aqz-KE-bpKQ", start: 90)])
    }

    func testStartTimeTemplateFromTheSkill() throws {
        let command = try parse("aiytplayer://add?url=https%3A%2F%2Fyoutu.be%2Faqz-KE-bpKQ%3Ft%3D90")
        XCTAssertEqual(command?.requests, [VideoRequest(id: "aqz-KE-bpKQ", start: 90)])
    }

    func testUnencodedWatchLinkStillParses() throws {
        let command = try parse("aiytplayer://add?url=https://www.youtube.com/watch?v=aqz-KE-bpKQ&t=90")
        XCTAssertEqual(command?.requests, [a])
    }

    func testDuplicatesCountOnce() throws {
        let command = try parse("aiytplayer://add?url=aqz-KE-bpKQ&url=aqz-KE-bpKQ&url=https%3A%2F%2Fyoutu.be%2Faqz-KE-bpKQ%3Ft%3D5")
        XCTAssertEqual(command, LinkCommand(action: .add, requests: [a], dropped: 2))
    }

    func testCapAt20() throws {
        func link(count: Int) -> String {
            "aiytplayer://add?" + (0..<count).map { String(format: "url=vid%08d", $0) }.joined(separator: "&")
        }
        let exact = try XCTUnwrap(parse(link(count: 20)))
        XCTAssertEqual(exact.requests.count, 20)
        XCTAssertEqual(exact.dropped, 0)
        let over = try XCTUnwrap(parse(link(count: 25)))
        XCTAssertEqual(over.requests.map(\.id), (0..<20).map { String(format: "vid%08d", $0) })
        XCTAssertEqual(over.dropped, 5)
    }

    func testHugeCountWithinLength() throws {
        let link = "aiytplayer://add?" + Array(repeating: "url=x", count: 1000).joined(separator: "&")
        XCTAssertLessThanOrEqual(link.utf8.count, LinkCommand.maxLength)
        let started = ContinuousClock.now
        XCTAssertNil(try parse(link))
        XCTAssertLessThan(started.duration(to: .now), .seconds(1))
    }

    func testLengthLimitIsExact() throws {
        let head = "aiytplayer://add?url=aqz-KE-bpKQ&pad="
        func link(bytes: Int) -> String { head + String(repeating: "x", count: bytes - head.utf8.count) }
        XCTAssertEqual(try parse(link(bytes: LinkCommand.maxLength))?.requests, [a])
        XCTAssertNil(try parse(link(bytes: LinkCommand.maxLength + 1)))
    }

    func testEmptyOrMissingQuery() throws {
        XCTAssertNil(try parse("aiytplayer://add"))
        XCTAssertNil(try parse("aiytplayer://add?"))
        XCTAssertNil(try parse("aiytplayer://add?url="))
    }

    func testOtherParametersIgnored() throws {
        let command = try parse("aiytplayer://add?foo=bar&URL=jNQXAC9IVRw&v=jNQXAC9IVRw&url=aqz-KE-bpKQ")
        XCTAssertEqual(command?.requests, [a])
        XCTAssertEqual(command?.dropped, 0)
        XCTAssertNil(try parse("aiytplayer://add?URL=jNQXAC9IVRw&v=jNQXAC9IVRw"))
    }
}

final class PlayPacingTests: XCTestCase {
    private let start = ContinuousClock.now

    func testFirstPlayAndAddAreHonoured() {
        XCTAssertEqual(PlayPacing.action(for: .play, now: start, lastPlay: nil), .play)
        XCTAssertEqual(PlayPacing.action(for: .add, now: start, lastPlay: nil), .add)
    }

    func testPlayWithinTheWindowBecomesAdd() {
        XCTAssertEqual(PlayPacing.action(for: .play, now: start + .seconds(4), lastPlay: start), .add)
        XCTAssertEqual(PlayPacing.action(for: .play, now: start, lastPlay: start), .add)
    }

    func testPlayAtOrAfterTheWindowIsHonoured() {
        XCTAssertEqual(PlayPacing.action(for: .play, now: start + PlayPacing.window, lastPlay: start), .play)
        XCTAssertEqual(PlayPacing.action(for: .play, now: start + .seconds(60), lastPlay: start), .play)
    }

    func testAddIsNeverPaced() {
        XCTAssertEqual(PlayPacing.action(for: .add, now: start + .seconds(1), lastPlay: start), .add)
    }
}

