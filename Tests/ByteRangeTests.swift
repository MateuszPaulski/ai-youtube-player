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

    func testTotalFromContentRange() {
        XCTAssertEqual(ByteRange.total(contentRange: "bytes 0-1/21700000"), 21_700_000)
        XCTAssertNil(ByteRange.total(contentRange: "bytes */100"))
        XCTAssertNil(ByteRange.total(contentRange: "garbage"))
        XCTAssertNil(ByteRange.total(contentRange: nil))
    }
}
