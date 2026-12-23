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

    func testPreviousIsRowAboveCurrentPlayedOrNot() {
        var queue = PlayQueue()
        let ids = fill(&queue, [a, b, a])
        XCTAssertEqual(queue.previous(before: ids[1])?.id, ids[0])
        queue.markPlayed(ids[1])
        XCTAssertEqual(queue.previous(before: ids[2])?.id, ids[1])
    }

    func testPreviousIsNilForFirstRowNilOrRemovedCurrent() {
        var queue = PlayQueue()
        let ids = fill(&queue, [a, b, a])
        XCTAssertNil(queue.previous(before: ids[0]))
        XCTAssertNil(queue.previous(before: nil))
        _ = queue.remove(ids[1])
        XCTAssertNil(queue.previous(before: ids[1]))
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

    private let c = VideoRequest(id: "ccccccccccc", start: 0)
    private let title = VideoTitle(title: "T", author: nil)

    func testNextLookupIsOldestPendingIncludingPlayed() {
        var queue = PlayQueue()
        XCTAssertNil(queue.nextLookup)
        let ids = fill(&queue, [a, b, c])
        queue.resolve(a.id, as: .found(title))
        queue.resolve(b.id, as: .failed)
        XCTAssertEqual(queue.nextLookup?.id, ids[2])
        queue.markPlayed(ids[2])
        XCTAssertEqual(queue.nextLookup?.id, ids[2])
        queue.resolve(c.id, as: .failed)
        XCTAssertNil(queue.nextLookup)
    }

    func testFailureSettlesOnlyPendingRowsOfThatVideo() {
        var queue = PlayQueue()
        _ = fill(&queue, [a, b, a])
        queue.resolve(a.id, as: .found(title))
        _ = fill(&queue, [a, a])
        queue.resolve(a.id, as: .failed)
        XCTAssertEqual(queue.items.map(\.title), [.found(title), .pending, .found(title), .failed, .failed])
        queue.resolve(c.id, as: .failed)
        XCTAssertEqual(queue.items[1].title, .pending)
    }

    func testFoundReplacesFailedAndPendingRowsOfThatVideoOnly() {
        var queue = PlayQueue()
        _ = fill(&queue, [a, b, a, a])
        queue.resolve(a.id, as: .failed)
        _ = fill(&queue, [a])
        queue.resolve(a.id, as: .found(title))
        XCTAssertEqual(queue.items.map(\.title), [.found(title), .pending, .found(title), .found(title), .found(title)])
    }

    func testUnavailableReplacesPendingAndFailedButYieldsToFound() {
        var queue = PlayQueue()
        _ = fill(&queue, [a, b, a])
        queue.resolve(a.id, as: .failed)
        _ = fill(&queue, [a])
        queue.resolve(a.id, as: .unavailable)
        XCTAssertEqual(queue.items.map(\.title), [.unavailable, .pending, .unavailable, .unavailable])
        queue.resolve(a.id, as: .failed)
        queue.resolve(a.id, as: .pending)
        XCTAssertEqual(queue.items.map(\.title), [.unavailable, .pending, .unavailable, .unavailable])
        XCTAssertEqual(queue.nextLookup?.request.id, b.id)
        XCTAssertFalse(queue.needsTitle(a.id))
        queue.resolve(a.id, as: .found(title))
        XCTAssertEqual(queue.items.map(\.title), [.found(title), .pending, .found(title), .found(title)])
    }

    func testFoundTitleIsNeverReplaced() {
        var queue = PlayQueue()
        _ = fill(&queue, [a])
        queue.resolve(a.id, as: .found(title))
        queue.resolve(a.id, as: .found(VideoTitle(title: "Other", author: nil)))
        queue.resolve(a.id, as: .failed)
        XCTAssertEqual(queue.items.first?.title, .found(title))
    }

    func testTitleForReturnsFoundOnly() {
        var queue = PlayQueue()
        _ = fill(&queue, [a, b, a])
        XCTAssertNil(queue.title(for: a.id))
        queue.resolve(b.id, as: .failed)
        XCTAssertNil(queue.title(for: b.id))
        queue.resolve(a.id, as: .found(title))
        XCTAssertEqual(queue.title(for: a.id), title)
        XCTAssertNil(queue.title(for: c.id))
    }

    func testNeedsTitle() {
        var queue = PlayQueue()
        let ids = fill(&queue, [a, b])
        XCTAssertTrue(queue.needsTitle(a.id))
        XCTAssertFalse(queue.needsTitle(c.id))
        queue.resolve(a.id, as: .found(title))
        XCTAssertFalse(queue.needsTitle(a.id))
        XCTAssertTrue(queue.needsTitle(b.id))
        _ = queue.remove(ids[1])
        XCTAssertFalse(queue.needsTitle(b.id))
    }

    private func videos(_ numbers: Range<Int>) -> [VideoRequest] {
        numbers.map { VideoRequest(id: String(format: "v%010d", $0), start: 0) }
    }

    func testAddAllAppendsInOrder() {
        var queue = PlayQueue()
        let result = queue.addAll([a, b, c], keeping: nil)
        XCTAssertEqual(result.ids, queue.items.map(\.id))
        XCTAssertEqual(result.ids.count, 3)
        XCTAssertEqual(queue.items.map(\.request), [a, b, c])
        XCTAssertEqual(result.skipped, 0)
        XCTAssertNil(result.notice)
    }

    func testAddAllSkipsWaitingRowsButNotPlayedOnes() {
        var queue = PlayQueue()
        let old = fill(&queue, [a, b])
        queue.markPlayed(old[0])
        let result = queue.addAll([a, b, c], keeping: old[0])
        XCTAssertEqual(result.skipped, 1)
        XCTAssertEqual(queue.items.map(\.request), [a, b, a, c])
    }

    func testAddAllSkipsTheSameVideoAtAnotherStart() {
        var queue = PlayQueue()
        _ = fill(&queue, [a])
        let result = queue.addAll([VideoRequest(id: a.id, start: 90)], keeping: nil)
        XCTAssertEqual(result.skipped, 1)
        XCTAssertEqual(queue.items.map(\.request), [a])
    }

    func testAddAllStopsWhenTheQueueIsFull() {
        var queue = PlayQueue()
        _ = fill(&queue, videos(0..<98))
        let new = videos(200..<205)
        let result = queue.addAll(new, keeping: nil)
        XCTAssertEqual(result.ids.count, 2)
        XCTAssertEqual(result.full, 3)
        XCTAssertEqual(queue.items.suffix(2).map(\.request), Array(new.prefix(2)))
        XCTAssertEqual(result.notice, "Queued 2 of 5: the queue is full.")
    }

    func testAddAllCountsWaitingVideosAfterTheQueueFills() {
        var queue = PlayQueue()
        let x = videos(0..<1)[0]
        _ = fill(&queue, [x] + videos(1..<99))
        let result = queue.addAll(videos(200..<202) + [x], keeping: nil)
        XCTAssertEqual(result.ids.count, 1)
        XCTAssertEqual(result.full, 1)
        XCTAssertEqual(result.skipped, 1)
    }

    func testAddAllDropsPlayedRowsFirstAndNeverTheCurrentOne() {
        var queue = PlayQueue()
        let old = fill(&queue, videos(0..<PlayQueue.limit))
        old.prefix(3).forEach { queue.markPlayed($0) }
        let result = queue.addAll(videos(200..<203), keeping: old[0])
        XCTAssertEqual(result.ids.count, 2)
        XCTAssertEqual(result.full, 1)
        XCTAssertEqual(result.dropped.map(\.id), [old[1], old[2]])
        XCTAssertEqual(queue.items.first?.id, old[0])
    }

    func testFirstAlwaysPlaysThePlaylistBeforeOlderRows() {
        var queue = PlayQueue()
        let x = videos(0..<1)[0]
        _ = fill(&queue, [x, a])
        let result = queue.addAll([a, b, c], keeping: nil, firstAlways: true)
        XCTAssertEqual(result.ids.count, 3)
        XCTAssertEqual(result.skipped, 0)
        queue.markPlayed(result.ids[0])
        XCTAssertEqual(queue.next(after: result.ids[0])?.request, b)
        queue.markPlayed(result.ids[1])
        queue.markPlayed(result.ids[2])
        XCTAssertEqual(queue.next(after: result.ids[2])?.request, x)
    }

    func testFirstAlwaysWithNoRoom() {
        var queue = PlayQueue()
        _ = fill(&queue, videos(0..<PlayQueue.limit))
        let before = queue
        let result = queue.addAll(videos(200..<203), keeping: nil, firstAlways: true)
        XCTAssertEqual(result.ids, [])
        XCTAssertEqual(result.full, 3)
        XCTAssertEqual(queue, before)
        XCTAssertEqual(result.notice, "Queued 0 of 3: the queue is full.")
    }

    func testNoticeWhenEverythingIsWaiting() {
        var queue = PlayQueue()
        _ = queue.addAll([a, b], keeping: nil)
        let again = queue.addAll([a, b], keeping: nil)
        XCTAssertEqual(again.ids, [])
        XCTAssertEqual(again.notice, "These videos are already waiting in the queue.")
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

    func testARowCountsOnlyForItsOwnVideo() throws {
        var queue = PlayQueue()
        _ = fill(&queue, [a, b, a])
        XCTAssertEqual(queue.item(at: 2, for: a.id), queue.items[2].id)
        XCTAssertEqual(queue.item(at: 0, for: a.id), queue.items[0].id)
        for row in [1, 3, -1, nil] { XCTAssertNil(queue.item(at: row, for: a.id)) }
    }

    func testAtEndIsWithinFiveSecondsOrAnUnknownDuration() {
        XCTAssertTrue(AutoAdvance.atEnd(time: 95, duration: 100))
        XCTAssertFalse(AutoAdvance.atEnd(time: 94.9, duration: 100))
        XCTAssertTrue(AutoAdvance.atEnd(time: 0, duration: 0))
    }
}
