import XCTest

final class PlaylistsTests: XCTestCase {
    private func request(_ n: Int, start: Int = 0) -> VideoRequest { VideoRequest(id: String(format: "q%010d", n), start: start) }
    private func name(_ s: String) -> PlaylistName { PlaylistName(s)! }
    private func found(_ title: String) -> TitleState { .found(VideoTitle(title: title, author: nil)) }
    private func rows(_ count: Int) -> [PlaylistRow] { (0..<count).map { PlaylistRow(request: request($0), title: .pending) } }
    private func ids(_ playlists: Playlists, _ id: Playlist.ID) -> [String] { playlists[id]?.rows.map(\.id) ?? [] }
    private func videos(_ numbers: Int...) -> [String] { numbers.map { request($0).id } }

    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private func assertStable(_ name: PlaylistName, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(PlaylistName(name.text).map { Array($0.text.unicodeScalars) }, Array(name.text.unicodeScalars), file: file, line: line)
    }

    func testNameIsCleanedAsATitle() {
        XCTAssertEqual(name(" Hip\u{7}hop\u{202E}  old ").text, "Hip hop old")
        XCTAssertEqual(name("🎧").text, "🎧")
        XCTAssertNil(PlaylistName(""))
        XCTAssertNil(PlaylistName("  "))
        XCTAssertNil(PlaylistName("\u{200B}\u{200D}"))
    }

    func testNameIsCutAt50Characters() {
        XCTAssertEqual(name(String(repeating: "a", count: 60)).text, String(repeating: "a", count: 50))
    }

    func testNameIsStableWhenCleanedAgain() {
        let spaced = name(String(repeating: "a", count: 49) + " bcd")
        XCTAssertEqual(spaced.text, String(repeating: "a", count: 49))
        assertStable(spaced)
        assertStable(name("\u{94D}\u{94D}\u{1F3FD}\u{1160}\u{2028}\u{200C}\u{1F3FD}x"))

        let pool: [Unicode.Scalar] = [" ", "\u{300}", "\u{200C}", "\u{200D}", "\u{7}", "\u{2028}", "\u{A0}", "\u{3000}", "\u{1160}", "\u{1100}", "\u{94D}", "\u{903}", "\u{E000}", "a", "ß", "👩", "\u{1F3FD}", "\u{1F1F5}"]
        var generator = SeededGenerator(state: 1)
        for _ in 0..<2000 {
            var scalars = String.UnicodeScalarView()
            for _ in 0..<Int.random(in: 1...120, using: &generator) { scalars.append(pool.randomElement(using: &generator)!) }
            if let cleaned = PlaylistName(String(scalars)) { assertStable(cleaned) }
        }
    }

    func testNameBytesAreCapped() {
        XCTAssertEqual(PlaylistName("xy" + String(repeating: "\u{200C}", count: 5000))?.text, "x")
        XCTAssertNil(PlaylistName("x" + String(repeating: "\u{200C}", count: 5000)))
    }

    func testMatchingIgnoresCaseAndUnicodeForm() {
        XCTAssertTrue(name("Hip Hop Old School").matches(name("hip hop old school")))
        XCTAssertTrue(name("Café").matches(name("CAFE\u{301}")))
        XCTAssertFalse(name("Café").matches(name("Cafe")))
        XCTAssertFalse(name("Cafe\u{301}").matches(name("Cafe")))
        XCTAssertNotEqual(name("Jazz"), name("jazz"))
    }

    func testMatchingFoldsCaseInEveryScript() {
        XCTAssertTrue(name("ΟΔΟΣ").matches(name("οδος")))
        XCTAssertTrue(name("Straße").matches(name("STRASSE")))
    }

    func testMatchingIgnoresInvisibleCharactersTheNameKeeps() {
        for suffix in ["\u{200D}", "\u{200C}", "\u{FE0F}", "\u{3164}", " \u{3164}", "\u{2800}", "\u{FFFC}"] {
            let other = name("Jazz" + suffix)
            XCTAssertNotEqual(other, name("Jazz"), suffix.debugDescription)
            XCTAssertTrue(other.matches(name("Jazz")), suffix.debugDescription)
        }
        XCTAssertTrue(name("Hip \u{3164} hop").matches(name("Hip hop")))
        // Without the filler between them, the skin tone joins the space, and must not go with it.
        XCTAssertFalse(name("Jazz \u{1160}\u{1F3FD}").matches(name("Jazz")))
    }

    func testNumberedCutsTheBaseFirst() {
        let short = name("Jazz").numbered(2)
        XCTAssertEqual(short.text, "Jazz 2")
        let long = name(String(repeating: "a", count: 50)).numbered(10)
        XCTAssertEqual(long.text, String(repeating: "a", count: 47) + " 10")
        let spaced = name(String(repeating: "a", count: 47) + " bc").numbered(2)
        XCTAssertEqual(spaced.text, String(repeating: "a", count: 47) + " 2")
        for numbered in [short, long, spaced] { assertStable(numbered) }
    }

    func testCreateRefusesATakenNameAndTheLimit() {
        var playlists = Playlists()
        XCTAssertNotNil(playlists.create(name("Jazz")))
        XCTAssertNil(playlists.create(name("jazz")))

        playlists = Playlists()
        for n in 1...50 { XCTAssertNotNil(playlists.create(name("List \(n)"))) }
        XCTAssertTrue(playlists.isFull)
        XCTAssertNil(playlists.create(name("One more")))
        XCTAssertEqual(playlists.items.count, 50)
    }

    func testListOrder() {
        var playlists = Playlists()
        for text in ["b", "Jazz 10", "A", "jazz 2"] { _ = playlists.create(name(text)) }
        XCTAssertEqual(playlists.items.map(\.name.text), ["A", "b", "jazz 2", "Jazz 10"])
    }

    func testRename() throws {
        var playlists = Playlists()
        let blues = try XCTUnwrap(playlists.create(name("Blues")))
        _ = playlists.create(name("Jazz"))
        let before = playlists

        XCTAssertFalse(playlists.rename(blues, to: name("JAZZ")))
        XCTAssertEqual(playlists, before)

        XCTAssertTrue(playlists.rename(blues, to: name("BLUES")))
        XCTAssertEqual(playlists[blues]?.name.text, "BLUES")
        XCTAssertNotEqual(playlists, before)

        XCTAssertTrue(playlists.rename(blues, to: name("Soul")))
        XCTAssertEqual(playlists.items.map(\.name.text), ["Jazz", "Soul"])
        XCTAssertEqual(playlists.items.last?.id, blues)

        XCTAssertFalse(playlists.rename(999, to: name("Folk")))
    }

    func testDeleteReturnsThePlaylistOnce() throws {
        var playlists = Playlists()
        let id = try XCTUnwrap(playlists.create(name("Jazz")))
        XCTAssertEqual(playlists.delete(id)?.name.text, "Jazz")
        XCTAssertNil(playlists.delete(id))
        XCTAssertTrue(playlists.items.isEmpty)
    }

    func testAddSkipsRepeatsAndKeepsTheFirstStart() throws {
        var playlists = Playlists()
        let id = try XCTUnwrap(playlists.create(name("Jazz")))
        let result = playlists.add([request(1), request(2), request(1, start: 9)], to: id)
        XCTAssertEqual(result, PlaylistAdd(added: 2, skipped: 1, full: 0))
        XCTAssertEqual(playlists[id]?.rows.map(\.request), [request(1), request(2)])
        XCTAssertEqual(playlists[id]?.rows.map(\.title), [.pending, .pending])
    }

    func testAddStopsAt100() throws {
        var playlists = Playlists()
        let id = try XCTUnwrap(playlists.create(name("Jazz")))
        _ = playlists.add((0..<99).map { request($0) }, to: id)
        let result = playlists.add([request(200), request(0), request(201), request(202)], to: id)
        XCTAssertEqual(result, PlaylistAdd(added: 1, skipped: 1, full: 2))
        XCTAssertEqual(playlists[id]?.rows.count, 100)
        XCTAssertEqual(playlists[id]?.isFull, true)
        XCTAssertEqual(playlists.rowCount, 100)
    }

    func testRemoveRow() throws {
        var playlists = Playlists()
        let id = try XCTUnwrap(playlists.create(name("Jazz")))
        _ = playlists.add([request(1), request(2), request(3)], to: id)
        XCTAssertTrue(playlists.removeRow(request(2).id, from: id))
        XCTAssertEqual(ids(playlists, id), videos(1, 3))
        XCTAssertFalse(playlists.removeRow(request(2).id, from: id))
        XCTAssertFalse(playlists.removeRow(request(1).id, from: 999))
    }

    func testMoveRow() throws {
        var playlists = Playlists()
        let id = try XCTUnwrap(playlists.create(name("Jazz")))
        _ = playlists.add([request(1), request(2), request(3), request(4)], to: id)

        for (video, offset, expected) in [(1, 3, videos(2, 3, 1, 4)), (4, 0, videos(4, 1, 2, 3)), (2, 4, videos(1, 3, 4, 2))] {
            var moved = playlists
            XCTAssertTrue(moved.moveRow(request(video).id, in: id, toOffset: offset))
            XCTAssertEqual(ids(moved, id), expected)
        }

        let before = playlists
        for offset in [1, 2, -1, 5] { XCTAssertFalse(playlists.moveRow(request(2).id, in: id, toOffset: offset)) }
        XCTAssertFalse(playlists.moveRow(request(9).id, in: id, toOffset: 0))
        XCTAssertFalse(playlists.moveRow(request(2).id, in: 999, toOffset: 0))
        XCTAssertEqual(playlists, before)
    }

    func testTitles() throws {
        var playlists = Playlists()
        let first = try XCTUnwrap(playlists.create(name("A")))
        let second = try XCTUnwrap(playlists.create(name("B")))
        _ = playlists.add([request(1), request(2)], to: first)
        _ = playlists.add([request(3), request(1), request(4)], to: second)
        XCTAssertNil(playlists.title(for: request(1).id))

        playlists.resolve(request(1).id, as: found("One"))

        XCTAssertEqual(playlists[first]?.rows.first?.title, found("One"))
        XCTAssertEqual(playlists[second]?.rows[1].title, found("One"))
        XCTAssertEqual(playlists.title(for: request(1).id), VideoTitle(title: "One", author: nil))
        XCTAssertNil(playlists.nextLookup(in: nil))
        XCTAssertEqual(playlists.nextLookup(in: first)?.id, request(2).id)
        XCTAssertTrue(playlists.needsTitle(request(2).id, in: first))
        XCTAssertFalse(playlists.needsTitle(request(2).id, in: second))
        XCTAssertFalse(playlists.needsTitle(request(2).id, in: nil))
        XCTAssertFalse(playlists.needsTitle(request(1).id, in: first))

        playlists.resolve(request(3).id, as: .unavailable)
        XCTAssertEqual(playlists.nextLookup(in: second)?.id, request(4).id)
    }

    func testRestoringRefusesBrokenLimits() throws {
        func lists(_ count: Int, rows: [PlaylistRow]) -> [(name: PlaylistName, rows: [PlaylistRow])] {
            (0..<count).map { (name("List \($0)"), rows) }
        }
        XCTAssertNil(Playlists(restoring: lists(51, rows: [])))
        XCTAssertNil(Playlists(restoring: lists(1, rows: rows(101))))
        XCTAssertNil(Playlists(restoring: [(name("Jazz"), []), (name("JAZZ"), [])]))
        XCTAssertEqual(Playlists(restoring: lists(50, rows: rows(100)))?.rowCount, 5000)

        let repeated = [request(1), request(2), request(1, start: 9)].map { PlaylistRow(request: $0, title: .pending) }
        let restored = try XCTUnwrap(Playlists(restoring: [(name("b"), repeated), (name("A"), [])]))
        XCTAssertEqual(restored.items.map(\.name.text), ["A", "b"])
        XCTAssertEqual(restored.items.last?.rows.map(\.request), [request(1), request(2)])
    }

    func testCountText() throws {
        var playlists = Playlists()
        let id = try XCTUnwrap(playlists.create(name("Jazz")))
        XCTAssertEqual(playlists[id]?.countText, "0 videos")
        _ = playlists.add([request(1)], to: id)
        XCTAssertEqual(playlists[id]?.countText, "1 video")
        _ = playlists.add([request(2)], to: id)
        XCTAssertEqual(playlists[id]?.countText, "2 videos")
    }
}
