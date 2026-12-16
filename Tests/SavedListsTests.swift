import XCTest

final class SavedListsTests: XCTestCase {
    private func request(_ n: Int, start: Int = 0) -> VideoRequest { VideoRequest(id: String(format: "q%010d", n), start: start) }
    private func found(_ title: String, _ author: String? = nil) -> TitleState { .found(VideoTitle(title: title, author: author)) }

    private func row(_ id: String, start: Int = 0, played: Bool? = nil, title: String? = nil, author: String? = nil) -> SavedLists.Row {
        SavedLists.Row(id: id, start: start, played: played, title: title, author: author)
    }

    private func data(queue: [SavedLists.Row] = [], history: [SavedLists.Row] = [], version: Int = 1) -> Data {
        try! JSONEncoder().encode(SavedLists.File(version: version, queue: queue, history: history))
    }

    private func restore(_ data: Data) throws -> SavedLists.Restored {
        try SavedLists.decode(data).get()
    }

    private func json(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testRoundTripKeepsOrderStartPlayedAndFoundTitles() throws {
        var queue = PlayQueue()
        let first = try XCTUnwrap(queue.add(request(1), keeping: nil)).id
        _ = queue.add(request(2, start: 90), keeping: nil)
        _ = queue.add(request(3), keeping: nil)
        queue.markPlayed(first)
        queue.resolve(request(1).id, as: found("One", "Chan"))
        queue.resolve(request(3).id, as: .failed)
        var history = PlayHistory()
        history.record(request(1))
        history.record(request(2, start: 90))
        history.resolve(request(2).id, as: found("Two"))

        let restored = try restore(SavedLists.encode(queue: queue, history: history))

        XCTAssertEqual(restored.queue.items.map(\.request), [request(1), request(2, start: 90), request(3)])
        XCTAssertEqual(restored.queue.items.map(\.played), [true, false, false])
        XCTAssertEqual(restored.queue.items.map(\.title), [found("One", "Chan"), .pending, .pending])
        XCTAssertEqual(restored.history.items.map(\.request), [request(2, start: 90), request(1)])
        XCTAssertEqual(restored.history.items.map(\.title), [found("Two"), .pending])
        XCTAssertEqual(restored.dropped, 0)
    }

    func testPendingAndFailedTitlesAreNotWritten() throws {
        var queue = PlayQueue()
        _ = queue.add(request(1), keeping: nil)
        _ = queue.add(request(2), keeping: nil)
        queue.resolve(request(2).id, as: .failed)
        var history = PlayHistory()
        history.record(request(1))

        let file = try json(SavedLists.encode(queue: queue, history: history))
        let rows = try XCTUnwrap(file["queue"] as? [[String: Any]]) + (try XCTUnwrap(file["history"] as? [[String: Any]]))

        XCTAssertTrue(rows.allSatisfy { $0["title"] == nil && $0["author"] == nil })
        XCTAssertTrue(try XCTUnwrap(file["history"] as? [[String: Any]]).allSatisfy { $0["played"] == nil })
    }

    func testUnavailableTitleIsWrittenAsUntitledAndRestored() throws {
        var queue = PlayQueue()
        _ = queue.add(request(1), keeping: nil)
        _ = queue.add(request(2), keeping: nil)
        queue.resolve(request(1).id, as: .unavailable)
        queue.resolve(request(2).id, as: .failed)
        var history = PlayHistory()
        history.record(request(1))
        history.resolve(request(1).id, as: .unavailable)

        let encoded = try SavedLists.encode(queue: queue, history: history)
        let file = try json(encoded)
        let queueRows = try XCTUnwrap(file["queue"] as? [[String: Any]])
        XCTAssertEqual(queueRows.map { $0["untitled"] as? Bool }, [true, nil])
        XCTAssertNil(queueRows[0]["title"])
        let restored = try restore(encoded)
        XCTAssertEqual(restored.queue.items.map(\.title), [.unavailable, .pending])
        XCTAssertEqual(restored.history.items.map(\.title), [.unavailable])
        XCTAssertEqual(restored.queue.nextLookup?.request, request(2))
    }

    func testTitleBeatsUntitledAndFalseMeansPending() throws {
        let text = #"{"version":1,"queue":[{"id":"aqz-KE-bpKQ","start":0,"title":"T","untitled":true},{"id":"jNQXAC9IVRw","start":0,"untitled":false},{"id":"M7lc1UVf-VE","start":0,"untitled":true}],"history":[]}"#
        let restored = try restore(Data(text.utf8))
        XCTAssertEqual(restored.queue.items.map(\.title), [found("T"), .pending, .unavailable])
    }

    func testUntitledThatIsNotABoolRefusesTheFile() {
        for value in ["1", #""true""#, "[]"] {
            let text = #"{"version":1,"queue":[{"id":"aqz-KE-bpKQ","start":0,"untitled":\#(value)}],"history":[]}"#
            XCTAssertEqual(SavedLists.decode(Data(text.utf8)), .failure(.json), value)
        }
    }

    func testShapeIsVersion1() throws {
        let file = try json(SavedLists.encode(queue: PlayQueue(), history: PlayHistory()))
        XCTAssertEqual(Set(file.keys), ["history", "queue", "version"])
        XCTAssertEqual(file["version"] as? Int, 1)
    }

    func testUnknownVersionIsRefused() {
        for text in [#"{"version":2,"queue":[],"history":[]}"#, #"{"version":0,"queue":[],"history":[]}"#] {
            XCTAssertEqual(SavedLists.decode(Data(text.utf8)), .failure(.version))
        }
    }

    func testGarbageIsRefused() {
        let valid = String(decoding: data(queue: [row("aqz-KE-bpKQ")]), as: UTF8.self)
        let texts = [
            "", "not json", "[]", "{}", #"{"version":1}"#, String(valid.dropLast(10)),
            #"{"version":1,"queue":[{"id":"aqz-KE-bpKQ","start":"0"}],"history":[]}"#,
            #"{"version":1,"queue":[{"id":null,"start":0}],"history":[]}"#,
        ]
        for text in texts {
            XCTAssertEqual(SavedLists.decode(Data(text.utf8)), .failure(.json), text)
        }
    }

    func testBadIdsAreDropped() throws {
        let bad = ["", "short", "aaaaaaaaaa!", "aaaaaaaaaaaa", " aqz-KE-bpKQ", "https://youtu.be/aqz-KE-bpKQ"]
        let rows = [row("aqz-KE-bpKQ")] + bad.map { row($0) } + [row("jNQXAC9IVRw")]
        let restored = try restore(data(queue: rows, history: rows))
        XCTAssertEqual(restored.queue.items.map(\.request.id), ["aqz-KE-bpKQ", "jNQXAC9IVRw"])
        XCTAssertEqual(restored.history.items.map(\.request.id), ["aqz-KE-bpKQ", "jNQXAC9IVRw"])
        XCTAssertEqual(restored.dropped, 2 * bad.count)
    }

    func testStartOutsideRangeIsZero() throws {
        let starts = [-1, 1_000_000_000, 1_000_000_000_000, 999_999_999, 90]
        let restored = try restore(data(queue: starts.enumerated().map { row(request($0.offset).id, start: $0.element) }))
        XCTAssertEqual(restored.queue.items.map(\.request.start), [0, 0, 0, 999_999_999, 90])
    }

    func testTitlesAreCleaned() throws {
        let rows = [
            row(request(1).id, title: "A\u{7}B\u{202E}C", author: "X\u{0}Y"),
            row(request(2).id, title: String(repeating: "t", count: 300), author: String(repeating: "a", count: 150)),
            row(request(3).id, title: "\u{200B}\u{200B}", author: "Only author"),
            row(request(4).id, title: nil, author: "Only author"),
        ]
        let items = try restore(data(queue: rows)).queue.items
        XCTAssertEqual(items[0].title, found("A BC", "X Y"))
        XCTAssertEqual(items[1].title, found(String(repeating: "t", count: TitleLookup.maxTitle), String(repeating: "a", count: TitleLookup.maxAuthor)))
        XCTAssertEqual(items[2].title, .pending)
        XCTAssertEqual(items[3].title, .pending)
    }

    func testQueueKeepsFirst100ValidRowsAndDuplicates() throws {
        let invalid = (0..<3).map { _ in row("bad") }
        let valid = (0..<150).map { row(request($0 % 50).id) }
        let restored = try restore(data(queue: invalid + valid))
        XCTAssertEqual(restored.queue.items.map(\.request.id), valid.prefix(PlayQueue.limit).map(\.id))
        XCTAssertEqual(restored.dropped, 53)
    }

    func testHistoryCollapsesDuplicatesAndKeepsNewest100() throws {
        let rows = (0..<120).map { row(request($0).id) } + (0..<30).map { row(request($0 + 90).id) } + [row("bad")]
        let restored = try restore(data(history: rows))
        let expected = Array(NSOrderedSet(array: rows.dropLast().map(\.id)).array.prefix(PlayHistory.limit)) as? [String]
        XCTAssertEqual(restored.history.items.count, 100)
        XCTAssertEqual(restored.history.items.map(\.request.id), expected)
        XCTAssertEqual(restored.dropped, 51)

        let order = [row(request(1).id, start: 5), row(request(2).id), row(request(1).id, start: 9)]
        XCTAssertEqual(try restore(data(history: order)).history.items.map(\.request), [request(1, start: 5), request(2)])
    }

    func testTitleAndChannelBytesAreKeptAtTheLimitAndDroppedBeyondIt() throws {
        let title = "x" + String(repeating: "\u{200C}", count: 5428)
        let atLimit = String(repeating: "a", count: 99), over = String(repeating: "a", count: 100)
        XCTAssertEqual(title.utf8.count + atLimit.utf8.count, TitleLookup.maxBytes)
        let items = try restore(data(queue: [row(request(1).id, title: title, author: atLimit), row(request(2).id, title: title, author: over)])).queue.items
        XCTAssertEqual(items.map(\.title), [found(title, atLimit), .pending])
    }

    func testWrongTypesAndUnreadableBytesRefuseTheWholeFile() {
        let nested = String(repeating: "[", count: 600) + String(repeating: "]", count: 600)
        let texts = [
            #"{"version":1,"queue":[{"id":"aqz-KE-bpKQ","start":90.5}],"history":[]}"#,
            #"{"version":1,"queue":[{"id":"aqz-KE-bpKQ","start":99999999999999999999}],"history":[]}"#,
            #"{"version":1,"queue":[{"id":"aqz-KE-bpKQ","start":0,"played":1}],"history":[]}"#,
            #"{"version":1,"queue":[{"id":"aqz-KE-bpKQ","start":0,"played":"true"}],"history":[]}"#,
            #"{"version":1,"queue":[],"history":[],"x":"#+nested+"}",
        ]
        for text in texts {
            XCTAssertEqual(SavedLists.decode(Data(text.utf8)), .failure(.json), String(text.prefix(80)))
        }
        var bytes = Data(#"{"version":1,"queue":[{"id":"aqz-KE-bpKQ","start":0,"title":"A"#.utf8)
        bytes.append(contentsOf: [0xFF, 0xFE])
        bytes.append(Data(#"B"}],"history":[]}"#.utf8))
        XCTAssertEqual(SavedLists.decode(bytes), .failure(.json))
    }

    /// Pins what the decoder does with a repeated key (the first one wins), so a change shows up here.
    func testRepeatedKeyIsReadWithoutCrashing() {
        let first = SavedLists.decode(Data(#"{"version":1,"version":2,"queue":[],"history":[]}"#.utf8))
        let second = SavedLists.decode(Data(#"{"version":2,"version":1,"queue":[],"history":[]}"#.utf8))
        XCTAssertEqual(first, .success(SavedLists.Restored(queue: PlayQueue(), history: PlayHistory(), dropped: 0)))
        XCTAssertEqual(second, .failure(.version))
    }

    func testMissingPlayedIsUnplayedAndUnknownKeysAreIgnored() throws {
        let text = #"{"version":1,"extra":true,"queue":[{"id":"aqz-KE-bpKQ","start":0,"more":1}],"history":[]}"#
        let restored = try restore(Data(text.utf8))
        XCTAssertEqual(restored.queue.items.map(\.played), [false])
    }

    func testIdsAreReassigned() throws {
        var restored = try restore(data(queue: (0..<3).map { row(request($0).id) }))
        XCTAssertEqual(restored.queue.items.map(\.id), [1, 2, 3])
        XCTAssertEqual(restored.queue.add(request(9), keeping: nil)?.id, 4)
    }

    func testTitleBeyondOneReplyIsNotKept() throws {
        let huge = "/" + String(repeating: "\u{200C}", count: 40_000)
        let rows = (0..<100).map { row(request(0).id, title: $0 == 99 ? huge : nil) } + [row(request(1).id, title: "t", author: huge)]
        let restored = try restore(data(queue: rows, history: rows))
        XCTAssertTrue(restored.queue.items.allSatisfy { $0.title == .pending })
        XCTAssertTrue(restored.history.items.allSatisfy { $0.title == .pending })
        XCTAssertLessThan(try SavedLists.encode(queue: restored.queue, history: restored.history).count, 100_000)
    }

    /// Worst case for `SavedLists.maxBytes`: 200 rows, each with title and channel of exactly `TitleLookup.maxBytes`, as few characters (the last slash carries the marks and ZWNJs) so cleaning keeps them, and 300 characters that JSON escapes.
    func testWorstCaseFileStaysUnderMaxBytes() throws {
        let zwnj = "\u{200C}"
        let title = String(repeating: "/", count: TitleLookup.maxTitle) + "\u{300}\u{300}" + String(repeating: zwnj, count: 5360)
        let author = String(repeating: "\"", count: TitleLookup.maxAuthor)
        XCTAssertEqual(title.utf8.count + author.utf8.count, TitleLookup.maxBytes)
        let rows = (0..<200).map { row(request($0).id, start: 999_999_999, played: true, title: title, author: author) }
        let restored = try restore(data(queue: Array(rows[..<100]), history: Array(rows[100...])))
        XCTAssertEqual(restored.queue.items.first?.title, found(title, author))
        let encoded = try SavedLists.encode(queue: restored.queue, history: restored.history)
        XCTAssertGreaterThan(encoded.count, 3_000_000)
        XCTAssertLessThan(encoded.count, SavedLists.maxBytes)
    }
}
