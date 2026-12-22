import XCTest

final class PlaylistTextTests: XCTestCase {
    private let a = "aqz-KE-bpKQ", b = "jNQXAC9IVRw", c = "M7lc1UVf-VE"
    private func request(_ id: String, start: Int = 0) -> VideoRequest { VideoRequest(id: id, start: start) }
    private func numbered(_ n: Int) -> VideoRequest { request(String(format: "q%010d", n)) }
    private func link(_ id: String) -> String { "https://youtu.be/\(id)" }
    private func name(_ s: String) -> PlaylistName { PlaylistName(s)! }
    private func section(_ n: String, _ requests: [VideoRequest]) -> PlaylistText.Section { PlaylistText.Section(name: name(n), requests: requests) }
    private func sections(_ playlists: Playlists) -> [PlaylistText.Section] {
        playlists.items.map { PlaylistText.Section(name: $0.name, requests: $0.rows.map(\.request)) }
    }

    private func playlists(_ lists: [(String, [VideoRequest])]) -> Playlists {
        var playlists = Playlists()
        for (title, requests) in lists {
            let id = playlists.create(name(title))!
            _ = playlists.add(requests, to: id)
        }
        return playlists
    }

    private func parse(_ text: String, fileName: String = "list.txt") -> PlaylistText.Parsed {
        try! PlaylistText.parse(Data(text.utf8), fileName: fileName).get()
    }

    private func refusal(_ bytes: Data) -> PlaylistText.Refusal? {
        if case .failure(let refusal) = PlaylistText.parse(bytes, fileName: "list.txt") { return refusal }
        return nil
    }

    func testExportLayout() {
        let two = playlists([("DJ sets", [request(c)]), ("Hip hop old school", [request(a), request(b, start: 90)])])
        XCTAssertEqual(PlaylistText.export(two.items), "# DJ sets\nhttps://www.youtube.com/watch?v=M7lc1UVf-VE\n\n# Hip hop old school\nhttps://www.youtube.com/watch?v=aqz-KE-bpKQ\nhttps://www.youtube.com/watch?v=jNQXAC9IVRw&t=90\n")
        XCTAssertEqual(PlaylistText.export(playlists([("Empty", [])]).items), "# Empty\n")
    }

    func testRoundTrip() {
        let several = playlists([("Empty", []), ("# odd", [request(a)]), ("Starts", [request(b, start: 90), request(c, start: 3600)]), ("\u{301}accent", [request(c)])])
        for original in [playlists([("Starts", [request(a, start: 1), request(b)])]), several] {
            var copy = Playlists()
            let report = copy.importing(parse(PlaylistText.export(original.items)))
            XCTAssertEqual(sections(copy), sections(original))
            XCTAssertEqual(report, ImportReport(playlists: original.items.count, rows: original.rowCount))
        }
    }

    func testCRLFByteOrderMarkAndIndentation() {
        let text = "  # Jazz\r\n\thttps://youtu.be/aqz-KE-bpKQ \r\nyoutu.be/jNQXAC9IVRw\r\n"
        let parsed = try! PlaylistText.parse(Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8), fileName: "list.txt").get()
        XCTAssertEqual(parsed, PlaylistText.Parsed(sections: [section("Jazz", [request(a), request(b)])], linesSkipped: 0))
    }

    func testOnlyVisibleLinksCount() {
        let padded = link(a) + "?x=" + String(repeating: "x", count: PlaylistText.maxLineBytes)
        XCTAssertNotNil(YouTubeURL.parseURL(padded))
        let parsed = parse("\(a)\nhello world\nhttps://vimeo.com/1\n\(padded)\n")
        XCTAssertEqual(parsed, PlaylistText.Parsed(sections: [], linesSkipped: 4))
    }

    func testLinksOutsideANamedPlaylist() {
        let text = "\(link(a))\n# Jazz\n\(link(b))\n#  \n\(link(c))\n"
        XCTAssertEqual(parse(text, fileName: "my mix.txt").sections, [section("my mix", [request(a), request(c)]), section("Jazz", [request(b)])])
        XCTAssertEqual(parse(link(a), fileName: "\u{200B}.txt").sections, [section("Imported", [request(a)])])
        XCTAssertEqual(parse("junk\n\nmore junk\n"), PlaylistText.Parsed(sections: [], linesSkipped: 2))
    }

    func testTakenNamesAreNumbered() {
        var existing = playlists([("Jazz", [request(a)]), ("jazz 2", [request(b)])])
        let before = sections(existing)
        let report = existing.importing(parse("# JAZZ\n\(link(c))\n# JAZZ\n\(link(c))\n"))
        XCTAssertEqual(sections(existing), before + [section("JAZZ 3", [request(c)]), section("JAZZ 4", [request(c)])])
        XCTAssertEqual(report, ImportReport(playlists: 2, rows: 2, renamed: 2))

        let long = String(repeating: "a", count: 50)
        var full = playlists([(long, [])])
        _ = full.importing(parse("# \(long)\n"))
        XCTAssertEqual(full.items.map(\.name.text).sorted(), [String(repeating: "a", count: 48) + " 2", long])
    }

    func testLimits() {
        let links = ((0..<102).map(numbered) + [numbered(0)]).map { link($0.id) }
        var playlists = Playlists()
        let report = playlists.importing(parse("# Big\n" + links.joined(separator: "\n")))
        XCTAssertEqual(playlists.items.map(\.rows.count), [100])
        XCTAssertEqual(report, ImportReport(playlists: 1, rows: 100, rowsSkipped: 3))

        var crowded = self.playlists((0..<49).map { ("p\($0)", []) })
        let over = crowded.importing(parse("# x\n# y\n\(link(a))\n# p0\n\(link(b))\n"))
        XCTAssertEqual(crowded.items.count, Playlists.limit)
        XCTAssertEqual(over, ImportReport(playlists: 1, overLimit: 2))
    }

    func testRefusedFiles() {
        XCTAssertEqual(refusal(Data(repeating: 0x0A, count: PlaylistText.maxBytes + 1)), .size)
        XCTAssertNil(refusal(Data(repeating: 0x0A, count: PlaylistText.maxBytes)))
        XCTAssertEqual(refusal(Data([0x23, 0x20, 0xFF])), .encoding)
        XCTAssertEqual(PlaylistText.Refusal.size.message, "The file is larger than 1 MB.")
        XCTAssertEqual(PlaylistText.Refusal.encoding.message, "The file is not UTF-8 text.")
        XCTAssertEqual(PlaylistText.Refusal.read.message, "The file could not be read.")
    }

    func testFileName() throws {
        XCTAssertEqual(PlaylistText.fileName(for: name("AC/DC: live")), "AC-DC- live.txt")
        XCTAssertEqual(PlaylistText.fileName(for: name("..hidden")), "-.hidden.txt")

        let file = PlaylistText.fileName(for: name(String(repeating: "👨‍👩‍👧‍👦", count: 50)))
        let base = String(file.dropLast(4))
        XCTAssertFalse(base.isEmpty)
        XCTAssertLessThanOrEqual(base.decomposedStringWithCanonicalMapping.utf16.count, 200)
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder.appending(path: file))

        let joiners = String(repeating: "\u{200D}", count: 600)
        XCTAssertEqual(PlaylistText.fileName(for: name("a" + joiners)), "Playlist.txt")
        XCTAssertEqual(PlaylistText.fileName(for: name("\u{200D}a" + joiners)), "Playlist.txt")
    }

    func testReportText() {
        XCTAssertEqual(ImportReport().title, "No playlists were imported")
        XCTAssertEqual(ImportReport(playlists: 1).title, "Imported 1 playlist")
        XCTAssertEqual(ImportReport(playlists: 2).title, "Imported 2 playlists")
        XCTAssertEqual(ImportReport(playlists: 1, rows: 7, renamed: 2, linesSkipped: 3, rowsSkipped: 4, overLimit: 5).details,
                       "Videos: 7\nRenamed because the name was taken: 2\nLines skipped: 3\nVideos skipped (repeated, or over 100 in a playlist): 4\nPlaylists not created (the limit is 50): 5")
        XCTAssertEqual(ImportReport(rows: 7).details, "Videos: 7")
        XCTAssertEqual(ImportReport().details, "Videos: 0")
    }
}
