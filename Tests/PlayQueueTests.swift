import XCTest

final class PlayQueueTests: XCTestCase {
    private let a = VideoRequest(id: "aaaaaaaaaaa", start: 0)
    private let b = VideoRequest(id: "bbbbbbbbbbb", start: 0)

    func testAddKeepsOrderAndAllowsDuplicates() {
        var queue = PlayQueue()
        let first = queue.add(a), second = queue.add(a), third = queue.add(b)
        XCTAssertEqual(queue.items.map(\.id), [first, second, third].compactMap { $0 })
        XCTAssertEqual(Set(queue.items.map(\.id)).count, 3)
        XCTAssertEqual(queue.items.map(\.request), [a, a, b])
    }

    func testAddRefusedAtLimit() {
        var queue = PlayQueue()
        for _ in 0..<PlayQueue.limit { XCTAssertNotNil(queue.add(a)) }
        XCTAssertNil(queue.add(a))
        XCTAssertEqual(queue.items.count, PlayQueue.limit)
    }

    func testRemoveReturnsItemOnce() throws {
        var queue = PlayQueue()
        let id = try XCTUnwrap(queue.add(a))
        XCTAssertEqual(queue.remove(id)?.request, a)
        XCTAssertNil(queue.remove(id))
        XCTAssertNil(queue.remove(999))
    }

    func testRemoveAllEmptiesAndIdsKeepGrowing() throws {
        var queue = PlayQueue()
        let first = try XCTUnwrap(queue.add(a))
        _ = queue.add(b)
        queue.removeAll()
        XCTAssertTrue(queue.items.isEmpty)
        XCTAssertNil(queue.popFirst())
        XCTAssertGreaterThan(try XCTUnwrap(queue.add(a)), first)
    }

    func testPopFirstTakesOldest() {
        var queue = PlayQueue()
        XCTAssertNil(queue.popFirst())
        _ = queue.add(a)
        _ = queue.add(b)
        XCTAssertEqual(queue.popFirst()?.request, a)
        XCTAssertEqual(queue.popFirst()?.request, b)
        XCTAssertNil(queue.popFirst())
    }

    func testSetTitleIgnoredForRemovedItem() throws {
        var queue = PlayQueue()
        let id = try XCTUnwrap(queue.add(a))
        _ = queue.remove(id)
        let before = queue
        queue.setTitle(.failed, for: id)
        XCTAssertEqual(queue, before)
    }

    func testNextLookupIsOldestPending() throws {
        var queue = PlayQueue()
        XCTAssertNil(queue.nextLookup)
        let first = try XCTUnwrap(queue.add(a))
        let second = try XCTUnwrap(queue.add(b))
        let third = try XCTUnwrap(queue.add(a))
        queue.setTitle(.found(VideoTitle(title: "T", author: nil)), for: first)
        queue.setTitle(.failed, for: second)
        XCTAssertEqual(queue.nextLookup?.id, third)
        queue.setTitle(.failed, for: third)
        XCTAssertNil(queue.nextLookup)
    }

    func testCopyKnownTitlesFillsOnlyWaitingItemsOfTheSameVideo() throws {
        var queue = PlayQueue()
        let first = try XCTUnwrap(queue.add(a))
        let other = try XCTUnwrap(queue.add(b))
        let again = try XCTUnwrap(queue.add(a))
        let failedTwin = try XCTUnwrap(queue.add(b))
        let title = VideoTitle(title: "T", author: nil)
        queue.setTitle(.found(title), for: first)
        queue.setTitle(.failed, for: failedTwin)
        queue.copyKnownTitles()
        XCTAssertEqual(queue.items.first { $0.id == again }?.title, .found(title))
        XCTAssertEqual(queue.items.first { $0.id == other }?.title, .pending)
        XCTAssertEqual(queue.items.first { $0.id == failedTwin }?.title, .failed)
        XCTAssertEqual(queue.nextLookup?.id, other)
    }

    func testCopyKnownTitlesIsNoOpWithoutAFoundTitle() throws {
        var queue = PlayQueue()
        _ = queue.add(a)
        let second = try XCTUnwrap(queue.add(a))
        queue.setTitle(.failed, for: second)
        let before = queue
        queue.copyKnownTitles()
        XCTAssertEqual(queue, before)
    }

    func testPlaysOfSameRequestDiffer() {
        XCTAssertNotEqual(Play(request: a, serial: 1), Play(request: a, serial: 2))
        XCTAssertEqual(Play(request: a, serial: 1), Play(request: a, serial: 1))
    }

    func testAdvanceOnlyForCurrentPlayWithQueueNearEnd() {
        let p1 = Play(request: a, serial: 1), p2 = Play(request: b, serial: 2)
        XCTAssertTrue(AutoAdvance.shouldAdvance(ended: p1, current: p1, queued: 1, time: 98, duration: 100))
        XCTAssertFalse(AutoAdvance.shouldAdvance(ended: p1, current: p1, queued: 0, time: 98, duration: 100))
        XCTAssertFalse(AutoAdvance.shouldAdvance(ended: p1, current: p2, queued: 1, time: 98, duration: 100))
        XCTAssertFalse(AutoAdvance.shouldAdvance(ended: p1, current: nil, queued: 1, time: 98, duration: 100))
        XCTAssertFalse(AutoAdvance.shouldAdvance(ended: p1, current: p1, queued: 1, time: 3, duration: 100))
        XCTAssertTrue(AutoAdvance.shouldAdvance(ended: p1, current: p1, queued: 1, time: 0, duration: 0))
    }
}
