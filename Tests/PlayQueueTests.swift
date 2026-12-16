import XCTest

final class PlayQueueTests: XCTestCase {
    private let a = VideoRequest(id: "aaaaaaaaaaa", start: 0)
    private let b = VideoRequest(id: "bbbbbbbbbbb", start: 0)

    private func fill(_ queue: inout PlayQueue, _ requests: [VideoRequest]) -> [QueueItem.ID] {
        requests.compactMap { queue.add($0, keeping: nil)?.id }
    }

    func testAddKeepsOrderAndAllowsDuplicates() {
        var queue = PlayQueue()
        let first = queue.add(a, keeping: nil)?.id, second = queue.add(a, keeping: nil)?.id, third = queue.add(b, keeping: nil)?.id
        XCTAssertEqual(queue.items.map(\.id), [first, second, third].compactMap { $0 })
        XCTAssertEqual(Set(queue.items.map(\.id)).count, 3)
        XCTAssertEqual(queue.items.map(\.request), [a, a, b])
    }

    func testFullQueueOfUnplayedRefusesAdd() {
        var queue = PlayQueue()
        for _ in 0..<PlayQueue.limit { XCTAssertNotNil(queue.add(a, keeping: nil)) }
        XCTAssertNil(queue.add(a, keeping: nil))
        XCTAssertEqual(queue.items.count, PlayQueue.limit)
    }

    func testFullQueueDropsOldestPlayed() throws {
        var queue = PlayQueue()
        let ids = fill(&queue, Array(repeating: a, count: PlayQueue.limit))
        queue.markPlayed(ids[3])
        queue.markPlayed(ids[7])
        let first = try XCTUnwrap(queue.add(b, keeping: nil))
        XCTAssertEqual(first.dropped?.id, ids[3])
        XCTAssertEqual(queue.items.count, PlayQueue.limit)
        XCTAssertEqual(queue.items.last?.id, first.id)
        XCTAssertEqual(try XCTUnwrap(queue.add(b, keeping: nil)).dropped?.id, ids[7])
        XCTAssertNil(queue.add(b, keeping: nil))
    }

    func testFullQueueNeverDropsCurrent() throws {
        var queue = PlayQueue()
        let ids = fill(&queue, Array(repeating: a, count: PlayQueue.limit))
        queue.markPlayed(ids[0])
        queue.markPlayed(ids[1])
        XCTAssertEqual(try XCTUnwrap(queue.add(b, keeping: ids[0])).dropped?.id, ids[1])
        XCTAssertNil(queue.add(b, keeping: ids[0]))
        XCTAssertEqual(queue.items.first?.id, ids[0])
    }

    func testRemoveReturnsItemOnce() throws {
        var queue = PlayQueue()
        let id = try XCTUnwrap(queue.add(a, keeping: nil)).id
        XCTAssertEqual(queue.remove(id)?.request, a)
        XCTAssertNil(queue.remove(id))
        XCTAssertNil(queue.remove(999))
    }

    func testRemoveAllEmptiesAndIdsKeepGrowing() throws {
        var queue = PlayQueue()
        let first = try XCTUnwrap(queue.add(a, keeping: nil)).id
        _ = queue.add(b, keeping: nil)
        queue.removeAll()
        XCTAssertTrue(queue.items.isEmpty)
        XCTAssertNil(queue.next(after: nil))
        XCTAssertGreaterThan(try XCTUnwrap(queue.add(a, keeping: nil)).id, first)
    }

    func testMarkPlayedKeepsRowInPlace() {
        var queue = PlayQueue()
        let ids = fill(&queue, [a, b, a])
        queue.markPlayed(ids[1])
        XCTAssertEqual(queue.items.map(\.id), ids)
        XCTAssertEqual(queue.items.map(\.played), [false, true, false])
        let before = queue
        queue.markPlayed(999)
        XCTAssertEqual(queue, before)
    }

    func testNextIsFirstUnplayedBelowCurrent() {
        var queue = PlayQueue()
        let ids = fill(&queue, [a, b, a, b])
        queue.markPlayed(ids[1])
        XCTAssertEqual(queue.next(after: ids[1])?.id, ids[2])
        queue.markPlayed(ids[2])
        XCTAssertEqual(queue.next(after: ids[2])?.id, ids[3])
    }

    func testNextWrapsToFirstUnplayedFromTop() {
        var queue = PlayQueue()
        let ids = fill(&queue, [a, b, a])
        queue.markPlayed(ids[1])
        queue.markPlayed(ids[2])
        XCTAssertEqual(queue.next(after: ids[2])?.id, ids[0])
    }

    func testNextWithoutCurrentStartsFromTop() {
        var queue = PlayQueue()
        let ids = fill(&queue, [a, b, a])
        queue.markPlayed(ids[0])
        XCTAssertEqual(queue.next(after: nil)?.id, ids[1])
    }

    func testNextAfterCurrentRemovedStartsFromTop() {
        var queue = PlayQueue()
        let ids = fill(&queue, [a, b, a])
        queue.markPlayed(ids[1])
        _ = queue.remove(ids[1])
        XCTAssertEqual(queue.next(after: ids[1])?.id, ids[0])
        queue.markPlayed(ids[0])
        XCTAssertEqual(queue.next(after: ids[1])?.id, ids[2])
    }

    func testNextIsNilWhenEmptyOrAllPlayed() {
        var queue = PlayQueue()
        XCTAssertNil(queue.next(after: nil))
        let ids = fill(&queue, [a, b])
        ids.forEach { queue.markPlayed($0) }
        XCTAssertNil(queue.next(after: nil))
        XCTAssertNil(queue.next(after: ids[0]))
    }

    func testNextIgnoresCurrentRowPlayedAgain() {
        var queue = PlayQueue()
        let ids = fill(&queue, [a, b])
        queue.markPlayed(ids[0])
        queue.markPlayed(ids[0])
        XCTAssertEqual(queue.next(after: ids[0])?.id, ids[1])
        var single = PlayQueue()
        let only = fill(&single, [a])
        single.markPlayed(only[0])
        XCTAssertNil(single.next(after: only[0]))
    }

    func testDuplicateRowsPlayIndependently() {
        var queue = PlayQueue()
        let ids = fill(&queue, [a, a])
        queue.markPlayed(ids[0])
        XCTAssertEqual(queue.next(after: ids[0])?.id, ids[1])
        XCTAssertEqual(queue.next(after: nil)?.id, ids[1])
    }

    func testNextAfterClearUsesNewRows() {
        var queue = PlayQueue()
        let old = fill(&queue, [a])[0]
        queue.markPlayed(old)
        queue.removeAll()
        let new = fill(&queue, [b])[0]
        XCTAssertEqual(queue.next(after: old)?.id, new)
    }

    func testSetTitleIgnoredForRemovedItem() throws {
        var queue = PlayQueue()
        let id = try XCTUnwrap(queue.add(a, keeping: nil)).id
        _ = queue.remove(id)
        let before = queue
        queue.setTitle(.failed, for: id)
        XCTAssertEqual(queue, before)
    }

    func testNextLookupIsOldestPending() throws {
        var queue = PlayQueue()
        XCTAssertNil(queue.nextLookup)
        let first = try XCTUnwrap(queue.add(a, keeping: nil)).id
        let second = try XCTUnwrap(queue.add(b, keeping: nil)).id
        let third = try XCTUnwrap(queue.add(a, keeping: nil)).id
        queue.setTitle(.found(VideoTitle(title: "T", author: nil)), for: first)
        queue.setTitle(.failed, for: second)
        XCTAssertEqual(queue.nextLookup?.id, third)
        queue.setTitle(.failed, for: third)
        XCTAssertNil(queue.nextLookup)
    }

    func testCopyKnownTitlesFillsOnlyWaitingItemsOfTheSameVideo() throws {
        var queue = PlayQueue()
        let first = try XCTUnwrap(queue.add(a, keeping: nil)).id
        let other = try XCTUnwrap(queue.add(b, keeping: nil)).id
        let again = try XCTUnwrap(queue.add(a, keeping: nil)).id
        let failedTwin = try XCTUnwrap(queue.add(b, keeping: nil)).id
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
        _ = queue.add(a, keeping: nil)
        let second = try XCTUnwrap(queue.add(a, keeping: nil)).id
        queue.setTitle(.failed, for: second)
        let before = queue
        queue.copyKnownTitles()
        XCTAssertEqual(queue, before)
    }

    func testPlaysOfSameRequestDiffer() {
        XCTAssertNotEqual(Play(request: a, serial: 1), Play(request: a, serial: 2))
        XCTAssertEqual(Play(request: a, serial: 1), Play(request: a, serial: 1))
        XCTAssertNotEqual(Play(request: a, serial: 1, item: 1), Play(request: a, serial: 1))
    }

    func testAdvanceOnlyForCurrentPlayWithNextNearEnd() {
        let p1 = Play(request: a, serial: 1), p2 = Play(request: b, serial: 2)
        XCTAssertTrue(AutoAdvance.shouldAdvance(ended: p1, current: p1, hasNext: true, time: 98, duration: 100))
        XCTAssertFalse(AutoAdvance.shouldAdvance(ended: p1, current: p1, hasNext: false, time: 98, duration: 100))
        XCTAssertFalse(AutoAdvance.shouldAdvance(ended: p1, current: p2, hasNext: true, time: 98, duration: 100))
        XCTAssertFalse(AutoAdvance.shouldAdvance(ended: p1, current: nil, hasNext: true, time: 98, duration: 100))
        XCTAssertFalse(AutoAdvance.shouldAdvance(ended: p1, current: p1, hasNext: true, time: 3, duration: 100))
        XCTAssertTrue(AutoAdvance.shouldAdvance(ended: p1, current: p1, hasNext: true, time: 0, duration: 0))
    }
}
