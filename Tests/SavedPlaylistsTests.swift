import XCTest

final class SavedPlaylistsTests: XCTestCase {
    private func request(_ n: Int, start: Int = 0) -> VideoRequest { VideoRequest(id: String(format: "q%010d", n), start: start) }
    private func found(_ title: String, _ author: String? = nil) -> TitleState { .found(VideoTitle(title: title, author: author)) }
    private func item(_ n: Int, start: Int = 0, _ title: TitleState = .pending) -> PlaylistRow { PlaylistRow(request: request(n, start: start), title: title) }
    private func row(_ id: String, start: Int = 0, title: String? = nil, author: String? = nil) -> SavedLists.Row {
        SavedLists.Row(id: id, start: start, title: title, author: author)
    }

    private func playlists(_ lists: [(String, [PlaylistRow])]) throws -> Playlists {
        try XCTUnwrap(Playlists(restoring: lists.map { (name: PlaylistName($0.0)!, rows: $0.1) }))
    }

    private func data(_ lists: [(String, [SavedLists.Row])]) -> Data {
        try! JSONEncoder().encode(SavedPlaylists.File(version: 1, playlists: lists.map { SavedPlaylists.List(name: $0.0, rows: $0.1) }))
    }

    private func restore(_ data: Data) throws -> SavedPlaylists.Restored {
        try SavedPlaylists.decode(data).get()
    }

    private func encodedLists(_ data: Data) throws -> [[String: Any]] {
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(file["playlists"] as? [[String: Any]])
    }

    private func scalars(_ playlists: Playlists) -> [[Unicode.Scalar]] {
        playlists.items.map { Array($0.name.text.unicodeScalars) }
    }

    func testRoundTrip() throws {
        let saved = try playlists([
            ("Jazz", [item(3, start: 90, found("Three", "Chan")), item(1, .unavailable), item(2)]),
            ("Rock", [item(5, start: 7, .failed), item(1, found("One"))]),
            ("Empty", []),
        ])

        let restored = try restore(SavedPlaylists.encode(saved))

        XCTAssertEqual(restored.playlists.items.map(\.name.text), ["Empty", "Jazz", "Rock"])
        XCTAssertEqual(restored.playlists.items.map { $0.rows.map(\.request) }, [[], [request(3, start: 90), request(1), request(2)], [request(5, start: 7), request(1)]])
        XCTAssertEqual(restored.playlists.items.map { $0.rows.map(\.title) }, [[], [found("Three", "Chan"), .unavailable, .pending], [.pending, found("One")]])
        XCTAssertEqual(restored.dropped, 0)
    }

    func testShape() throws {
        let data = try SavedPlaylists.encode(playlists([("Jazz", [item(1, found("One", "Chan")), item(2)])]))
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(file.keys), ["playlists", "version"])
        XCTAssertEqual(file["version"] as? Int, 1)
        let lists = try encodedLists(data)
        XCTAssertEqual(lists.map { Set($0.keys) }, [["name", "rows"]])
        let rows = try XCTUnwrap(lists[0]["rows"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.allSatisfy { $0["played"] == nil })
    }

    func testNamesSurviveARoundTrip() throws {
        let cut = String(repeating: "a", count: 49) + " bcd"
        let saved = try playlists(["\"/quoted\" 🎧", String(repeating: "n", count: PlaylistName.maxCharacters), cut].map { ($0, []) })
        XCTAssertEqual(scalars(try restore(SavedPlaylists.encode(saved)).playlists), scalars(saved))
    }

    func testBadRowsAreDroppedAndCounted() throws {
        let rows = ["", "short", " aqz-KE-bpKQ", "aqz-KE-bpKQ", "aqz-KE-bpKQ"].map { row($0) }
        let restored = try restore(data([("Jazz", rows)]))
        XCTAssertEqual(restored.playlists.items.map { $0.rows.map(\.id) }, [["aqz-KE-bpKQ"]])
        XCTAssertEqual(restored.dropped, 4)

        let starts = try restore(data([("Jazz", [row(request(1).id, start: -1), row(request(2).id, start: 1_000_000_000)])]))
        XCTAssertEqual(starts.playlists.items.flatMap(\.rows).map(\.request.start), [0, 0])
    }

    func testNewerVersionWins() {
        for text in [#"{"version":2}"#, #"{"version":2,"playlists":"x"}"#] {
            XCTAssertEqual(SavedPlaylists.decode(Data(text.utf8)), .failure(.version), text)
        }
    }

    func testWrongStructureIsJSON() {
        let texts = [
            "", "[]", "{}", #"{"version":1}"#, #"{"version":0,"playlists":[]}"#,
            #"{"version":1,"playlists":[{"name":"Jazz"}]}"#,
            #"{"version":1,"playlists":[{"name":"Jazz","rows":[{"id":"aqz-KE-bpKQ","start":"0"}]}]}"#,
        ]
        for text in texts {
            XCTAssertEqual(SavedPlaylists.decode(Data(text.utf8)), .failure(.json), text)
        }
    }

    func testBrokenLimits() throws {
        func lists(_ count: Int, rows: [SavedLists.Row]) -> [(String, [SavedLists.Row])] { (0..<count).map { ("List \($0)", rows) } }
        let full = (0..<Playlist.rowLimit).map { row(request($0).id) }
        let broken = [
            data(lists(51, rows: [])),
            data([("Jazz", full + [row("bad")])]),
            data([("Jazz", []), ("jazz ", [])]),
            data([("\u{200B}", [])]),
        ]
        for file in broken {
            XCTAssertEqual(SavedPlaylists.decode(file), .failure(.limits), String(decoding: file.prefix(80), as: UTF8.self))
        }

        let largest = try restore(data(lists(50, rows: full)))
        XCTAssertEqual(largest.playlists.items.count, 50)
        XCTAssertEqual(largest.playlists.rowCount, 5000)
        XCTAssertEqual(largest.dropped, 0)
    }

    func testStoredTitleLimit() throws {
        let title = "x" + String(repeating: "\u{200C}", count: 308)
        let atLimit = String(repeating: "a", count: 99), over = String(repeating: "a", count: 100)
        XCTAssertEqual(title.utf8.count + atLimit.utf8.count, SavedPlaylists.maxTitleBytes)

        let encoded = try SavedPlaylists.encode(playlists([("Jazz", [item(1, found(title, atLimit)), item(2, found(title, over))])]))
        XCTAssertEqual(try restore(encoded).playlists.items.flatMap(\.rows).map(\.title), [found(title, atLimit), .pending])
        let rows = try XCTUnwrap(encodedLists(encoded)[0]["rows"] as? [[String: Any]])
        XCTAssertEqual(Set(rows[1].keys), ["id", "start"])

        let written = data([("Jazz", [row(request(1).id, title: title, author: atLimit), row(request(2).id, title: title, author: over)])])
        XCTAssertEqual(try restore(written).playlists.items.flatMap(\.rows).map(\.title), [found(title, atLimit), .pending])
    }

    /// Worst case for `SavedPlaylists.maxBytes`: every list and row full, with the longest names and stored titles, mostly characters that JSON escapes.
    func testWorstCaseFileStaysUnderMaxBytes() throws {
        let zwnj = "\u{200C}"
        let title = String(repeating: "/", count: TitleLookup.maxTitle) + "\u{300}\u{300}" + String(repeating: zwnj, count: 240)
        let author = String(repeating: "\"", count: TitleLookup.maxAuthor)
        XCTAssertEqual(title.utf8.count + author.utf8.count, SavedPlaylists.maxTitleBytes)
        let rows = (0..<Playlist.rowLimit).map { item($0, start: 999_999_999, found(title, author)) }
        let names = (0..<Playlists.limit).map { String(format: "%02d", $0) + String(repeating: "/", count: 48) + String(repeating: zwnj, count: 666) }
        for name in names {
            XCTAssertEqual(name.utf8.count, PlaylistName.maxBytes)
            XCTAssertEqual(PlaylistName(name).map { Array($0.text.unicodeScalars) }, Array(name.unicodeScalars))
        }

        let saved = try playlists(names.map { ($0, rows) })
        let encoded = try SavedPlaylists.encode(saved)

        XCTAssertGreaterThan(encoded.count, 6_000_000)
        XCTAssertLessThan(encoded.count, SavedPlaylists.maxBytes)
        let restored = try restore(encoded)
        XCTAssertEqual(restored.dropped, 0)
        XCTAssertEqual(restored.playlists.rowCount, 5000)
        XCTAssertEqual(restored.playlists.items.first?.rows.first?.title, found(title, author))
    }
}
