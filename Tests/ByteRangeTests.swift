import XCTest

final class ByteRangeTests: XCTestCase {
    private let mebi: Int64 = 1 << 20

    func testChunksAreAligned() {
        XCTAssertEqual(ByteRange.chunk(containing: 0, total: nil), 0...(mebi - 1))
        XCTAssertEqual(ByteRange.chunk(containing: mebi - 1, total: nil), 0...(mebi - 1))
        XCTAssertEqual(ByteRange.chunk(containing: mebi, total: nil), mebi...(2 * mebi - 1))
        XCTAssertEqual(ByteRange.chunk(containing: 5_006_148, total: 9_806_435), (4 * mebi)...(5 * mebi - 1))
    }

    func testLastChunkIsShortAndClampsToTotal() {
        XCTAssertEqual(ByteRange.chunk(containing: 4 * mebi + 5, total: 4 * mebi + 100), (4 * mebi)...(4 * mebi + 99))
        XCTAssertEqual(ByteRange.chunk(containing: 0, total: 1000), 0...999)
    }

    func testNothingPastTheEnd() {
        XCTAssertNil(ByteRange.chunk(containing: 1000, total: 1000))
        XCTAssertNil(ByteRange.chunk(containing: 2000, total: 1000))
        XCTAssertNil(ByteRange.chunk(containing: -1, total: nil))
    }

    func testChunksCoverTheResourceOnce() {
        XCTAssertEqual(ByteRange.chunks(total: 2 * mebi + 5), [0...(mebi - 1), mebi...(2 * mebi - 1), (2 * mebi)...(2 * mebi + 4)])
        XCTAssertEqual(ByteRange.chunks(total: mebi), [0...(mebi - 1)])
        XCTAssertEqual(ByteRange.chunks(total: 1), [0...0])
        XCTAssertEqual(ByteRange.chunks(total: 0), [])
    }

    func testChunkListNeverOutgrowsTheLimit() {
        XCTAssertEqual(ByteRange.chunks(total: ByteRange.maxTotal).count, 1024)
        XCTAssertEqual(ByteRange.chunks(total: .max).count, 1024)
        XCTAssertEqual(ByteRange.chunks(total: .max).last, (1023 * mebi)...(1024 * mebi - 1))
    }

    func testNothingIsDroppedWithinTheBudget() {
        XCTAssertEqual(ByteRange.evictions(sizes: [0: mebi, mebi: mebi, 2 * mebi: mebi], budget: 3 * mebi, anchor: 0), [])
        XCTAssertEqual(ByteRange.evictions(sizes: [:], budget: 0, anchor: 0), [])
    }

    func testTheChunksFarthestFromTheLastReadGoFirst() {
        let sizes = Dictionary(uniqueKeysWithValues: (0..<10).map { (Int64($0) * mebi, mebi) })
        XCTAssertEqual(ByteRange.evictions(sizes: sizes, budget: 4 * mebi, anchor: 5 * mebi + 100), [0, mebi, 9 * mebi, 2 * mebi, 8 * mebi, 3 * mebi])
    }

    func testATieDropsTheChunkBehindTheRead() {
        XCTAssertEqual(ByteRange.evictions(sizes: [0: mebi, 2 * mebi: mebi, 4 * mebi: mebi], budget: 2 * mebi, anchor: 2 * mebi + 5), [0])
    }

    func testTheShortLastChunkCountsItsOwnSize() {
        XCTAssertEqual(ByteRange.evictions(sizes: [0: mebi, mebi: 10], budget: mebi, anchor: 0), [mebi])
        XCTAssertEqual(ByteRange.evictions(sizes: [0: mebi, mebi: 10], budget: mebi + 10, anchor: 0), [])
    }

    func testAReadPastTheCachedChunksDropsTheLowestFirst() {
        let sizes = Dictionary(uniqueKeysWithValues: (0..<4).map { (Int64($0) * mebi, mebi) })
        XCTAssertEqual(ByteRange.evictions(sizes: sizes, budget: 2 * mebi, anchor: 100 * mebi), [0, mebi])
    }

    func testChunkNeverOverflows() {
        XCTAssertNotNil(ByteRange.chunk(containing: .max, total: nil))
        XCTAssertEqual(ByteRange.chunk(containing: .max - 1, total: nil)?.upperBound, .max - 1)
        XCTAssertEqual(ByteRange.chunk(containing: .max - 1, total: .max)?.upperBound, .max - 1)
        XCTAssertNil(ByteRange.chunk(containing: .max, total: .max))
        XCTAssertNil(ByteRange.chunk(containing: .min, total: nil))
        XCTAssertNil(ByteRange.chunk(containing: 0, total: .min))
        XCTAssertNil(ByteRange.chunk(containing: 0, total: 0))
    }

    func testSliceServesTheRequestedPartOfAChunk() {
        XCTAssertEqual(ByteRange.slice(offset: 100, end: nil, chunkStart: 0, length: 1000), 100..<1000)
        XCTAssertEqual(ByteRange.slice(offset: 100, end: 199, chunkStart: 0, length: 1000), 100..<200)
        XCTAssertEqual(ByteRange.slice(offset: 1_048_600, end: 2_000_000, chunkStart: 1_048_576, length: 1000), 24..<1000)
        XCTAssertEqual(ByteRange.slice(offset: 0, end: 1, chunkStart: 0, length: 1000), 0..<2)
    }

    func testSliceIsNilWhenTheChunkHoldsNothingOfIt() {
        XCTAssertNil(ByteRange.slice(offset: 1000, end: nil, chunkStart: 0, length: 1000))
        XCTAssertNil(ByteRange.slice(offset: 5, end: 4, chunkStart: 0, length: 1000))
        XCTAssertNil(ByteRange.slice(offset: 0, end: nil, chunkStart: 1000, length: 1000))
    }

    func testSliceHandlesExtremeOffsetsAndEnds() {
        XCTAssertEqual(ByteRange.slice(offset: 0, end: .max, chunkStart: 0, length: 1000), 0..<1000)
        XCTAssertEqual(ByteRange.slice(offset: 5, end: .max, chunkStart: 3, length: 10), 2..<10)
        XCTAssertNil(ByteRange.slice(offset: .max, end: nil, chunkStart: 0, length: 1000))
        XCTAssertNil(ByteRange.slice(offset: .min, end: nil, chunkStart: 0, length: 1000))
        XCTAssertNil(ByteRange.slice(offset: 0, end: .min, chunkStart: 0, length: 1000))
    }

    func testTracksOverTheLimitAreTooLong() {
        XCTAssertFalse(ByteRange.isTooLong(total: ByteRange.maxTotal))
        XCTAssertTrue(ByteRange.isTooLong(total: ByteRange.maxTotal + 1))
        XCTAssertFalse(ByteRange.isTooLong(total: 9_806_435))
        XCTAssertFalse(ByteRange.isTooLong(total: 700_000_000))
    }

    func testThreeHoursIsOverTheBudgetButNotTooLong() {
        XCTAssertGreaterThan(176_488_952, ByteRange.memoryBudget)
        XCTAssertFalse(ByteRange.isTooLong(total: 176_488_952))
    }

    func testContentRangeParses() {
        XCTAssertEqual(ByteRange.parse(contentRange: "bytes 0-1/21700000"), ByteRange.Reply(first: 0, last: 1, total: 21_700_000))
        XCTAssertEqual(ByteRange.parse(contentRange: "bytes 1048576-2097151/9806435"), ByteRange.Reply(first: 1_048_576, last: 2_097_151, total: 9_806_435))
        XCTAssertEqual(ByteRange.parse(contentRange: "bytes 0-0/1"), ByteRange.Reply(first: 0, last: 0, total: 1))
    }

    func testContentRangeRejectsWhatDoesNotAddUp() {
        for bad in ["bytes */100", "garbage", "bytes 5-4/10", "bytes 0-10/10", "bytes 0-1/0", "bytes 0-1/99999999999999999999", "bytes 0-1/", "bytes 0-1/10 "] {
            XCTAssertNil(ByteRange.parse(contentRange: bad), bad)
        }
        XCTAssertNil(ByteRange.parse(contentRange: nil))
    }
}
