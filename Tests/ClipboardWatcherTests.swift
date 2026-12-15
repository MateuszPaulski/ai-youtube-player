import XCTest

final class ClipboardOfferTests: XCTestCase {
    private let id = "dQw4w9WgXcQ"
    private var url: String { "https://youtu.be/\(id)" }

    func testUnchangedCountOffersNothing() {
        XCTAssertNil(ClipboardOffer.decide(previousCount: 3, count: 3, text: url, playingID: nil))
    }

    func testRejectedText() {
        XCTAssertNil(ClipboardOffer.decide(previousCount: 3, count: 4, text: nil, playingID: nil))
        XCTAssertNil(ClipboardOffer.decide(previousCount: 3, count: 4, text: id, playingID: nil))
        XCTAssertNil(ClipboardOffer.decide(previousCount: 3, count: 4, text: "https://vimeo.com/123", playingID: nil))
        XCTAssertNil(ClipboardOffer.decide(previousCount: 3, count: 4, text: "watch \(url)", playingID: nil))
    }

    func testPlayingVideoIsNotOffered() {
        XCTAssertNil(ClipboardOffer.decide(previousCount: 3, count: 4, text: url, playingID: id))
    }

    func testOverLengthTextIsRejected() {
        let long = url + "?x=" + String(repeating: "a", count: 2048)
        XCTAssertNil(ClipboardOffer.decide(previousCount: 3, count: 4, text: long, playingID: nil))
    }

    func testValidURLIsOffered() {
        XCTAssertEqual(ClipboardOffer.decide(previousCount: 3, count: 4, text: url, playingID: "jNQXAC9IVRw"), VideoRequest(id: id, start: 0))
        XCTAssertEqual(ClipboardOffer.decide(previousCount: 3, count: 9, text: url + "?t=42", playingID: nil), VideoRequest(id: id, start: 42))
    }
}

@MainActor
final class ClipboardWatcherTests: XCTestCase {
    private var count = 5
    private var reads = 0
    private var link: String?
    private var offers: [VideoRequest] = []
    private var watcher: ClipboardWatcher!

    override func setUp() async throws {
        count = 5
        reads = 0
        link = nil
        offers = []
        watcher = ClipboardWatcher()
        watcher.changeCount = { [unowned self] in count }
        watcher.readLink = { [unowned self] in reads += 1; return link }
        watcher.onOffer = { [unowned self] in offers.append($0) }
    }

    override func tearDown() async throws { watcher.setEnabled(false) }

    /// `poll` starts a task; the fake read has no suspension point, so one main-actor turn finishes it.
    private func poll() async {
        watcher.poll()
        await Task.yield()
        await Task.yield()
    }

    func testEnablingDoesNotReadWhatIsAlreadyThere() async {
        watcher.setEnabled(true)
        XCTAssertTrue(watcher.isWatching)
        await poll()
        XCTAssertEqual(reads, 0)
    }

    func testDisabledWatcherNeverReads() async {
        watcher.setEnabled(true)
        watcher.setEnabled(false)
        XCTAssertFalse(watcher.isWatching)
        count = 6
        await poll()
        XCTAssertEqual(reads, 0)

        watcher.setEnabled(true)
        count = 7
        watcher.setEnabled(false)
        watcher.setEnabled(true)
        await poll()
        XCTAssertEqual(reads, 0)
    }

    func testOffersOncePerCopy() async {
        watcher.setEnabled(true)
        link = "https://youtu.be/dQw4w9WgXcQ"
        count = 8
        await poll()
        XCTAssertEqual(offers, [VideoRequest(id: "dQw4w9WgXcQ", start: 0)])
        await poll()
        XCTAssertEqual(offers.count, 1)
        XCTAssertEqual(reads, 1)
    }

    func testPlayingVideoIsNotOffered() async {
        watcher.playingID = { "dQw4w9WgXcQ" }
        watcher.setEnabled(true)
        link = "https://youtu.be/dQw4w9WgXcQ"
        count = 6
        await poll()
        XCTAssertEqual(reads, 1)
        XCTAssertTrue(offers.isEmpty)
    }
}
