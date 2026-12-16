import XCTest

final class PlayHistoryTests: XCTestCase {
    private let a = VideoRequest(id: "aaaaaaaaaaa", start: 0)
    private let b = VideoRequest(id: "bbbbbbbbbbb", start: 0)
    private let title = VideoTitle(title: "T", author: nil)

    func testRecordPutsNewestFirst() {
        var history = PlayHistory()
        history.record(a)
        history.record(b)
        XCTAssertEqual(history.items.map(\.request), [b, a])
    }

    func testRecordMovesRepeatToTopOnce() {
        var history = PlayHistory()
        history.record(a)
        history.record(b)
        let later = VideoRequest(id: a.id, start: 42)
        history.record(later)
        XCTAssertEqual(history.items.map(\.request), [later, b])
    }

    func testRecordKeepsTitleOfTheRowItReplaces() {
        var history = PlayHistory()
        history.record(a)
        history.record(b)
        history.resolve(a.id, as: .found(title))
        history.resolve(b.id, as: .failed)
        history.record(a)
        history.record(b)
        XCTAssertEqual(history.items.map(\.title), [.failed, .found(title)])
        history.record(VideoRequest(id: "ccccccccccc", start: 0))
        XCTAssertEqual(history.items.first?.title, .pending)
    }

    func testLimitDropsOldest() {
        var history = PlayHistory()
        let requests = (0...PlayHistory.limit).map { VideoRequest(id: String(format: "%011d", $0), start: 0) }
        requests.forEach { history.record($0) }
        XCTAssertEqual(history.items.count, PlayHistory.limit)
        XCTAssertEqual(history.items.first?.request, requests.last)
        XCTAssertFalse(history.items.contains { $0.request == requests.first })
    }

    func testRemoveAll() {
        var history = PlayHistory()
        history.record(a)
        history.removeAll()
        XCTAssertTrue(history.items.isEmpty)
        XCTAssertNil(history.nextLookup)
    }

    func testFoundReplacesFailedAndPendingButNeverFound() {
        var history = PlayHistory()
        history.record(a)
        history.resolve(a.id, as: .failed)
        history.record(b)
        history.resolve(a.id, as: .found(title))
        history.resolve(b.id, as: .found(title))
        XCTAssertEqual(history.items.map(\.title), [.found(title), .found(title)])
        history.resolve(a.id, as: .found(VideoTitle(title: "Other", author: nil)))
        history.resolve(a.id, as: .failed)
        XCTAssertEqual(history.title(for: a.id), title)
    }

    func testFailureReplacesOnlyPending() {
        var history = PlayHistory()
        history.record(a)
        history.record(b)
        history.resolve(a.id, as: .found(title))
        history.resolve(a.id, as: .failed)
        history.resolve(b.id, as: .failed)
        history.resolve(b.id, as: .failed)
        XCTAssertEqual(history.items.map(\.title), [.failed, .found(title)])
    }

    func testRecordedFailedRowTakesAFoundTitleLater() {
        var history = PlayHistory()
        history.record(a)
        history.resolve(a.id, as: .failed)
        history.record(a)
        XCTAssertEqual(history.items.map(\.title), [.failed])
        history.resolve(a.id, as: .found(title))
        XCTAssertEqual(history.title(for: a.id), title)
        XCTAssertFalse(history.needsTitle(a.id))
    }

    func testUnavailableRowIsNeverAskedAboutAndTakesAFoundTitleLater() {
        var history = PlayHistory()
        history.record(a)
        history.record(b)
        history.resolve(b.id, as: .unavailable)
        history.resolve(a.id, as: .failed)
        history.resolve(a.id, as: .unavailable)
        XCTAssertEqual(history.items.map(\.title), [.unavailable, .unavailable])
        XCTAssertNil(history.nextLookup)
        XCTAssertFalse(history.needsTitle(a.id))
        history.resolve(b.id, as: .failed)
        history.resolve(b.id, as: .found(title))
        XCTAssertEqual(history.title(for: b.id), title)
    }

    func testResolveIgnoresMissingVideo() {
        var history = PlayHistory()
        history.record(a)
        let before = history
        history.resolve(b.id, as: .failed)
        XCTAssertEqual(history, before)
        XCTAssertTrue(history.needsTitle(a.id))
        XCTAssertFalse(history.needsTitle(b.id))
    }

    func testNextLookupIsTopmostPending() {
        var history = PlayHistory()
        XCTAssertNil(history.nextLookup)
        history.record(a)
        history.record(b)
        XCTAssertEqual(history.nextLookup?.id, b.id)
        history.resolve(b.id, as: .failed)
        XCTAssertEqual(history.nextLookup?.id, a.id)
        history.resolve(a.id, as: .found(title))
        XCTAssertNil(history.nextLookup)
    }

    func testTitleForReturnsFoundOnly() {
        var history = PlayHistory()
        history.record(a)
        history.record(b)
        history.resolve(a.id, as: .found(title))
        history.resolve(b.id, as: .failed)
        XCTAssertEqual(history.title(for: a.id), title)
        XCTAssertNil(history.title(for: b.id))
        XCTAssertNil(history.title(for: "ccccccccccc"))
    }
}
