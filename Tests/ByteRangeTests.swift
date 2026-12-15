import XCTest

final class ByteRangeTests: XCTestCase {
    private let mebi: Int64 = 1 << 20

    func testFirstChunkIsOneMebibyte() {
        XCTAssertEqual(ByteRange.next(offset: 0, end: nil, total: 5 * mebi), 0...(mebi - 1))
    }

    func testLastChunkIsShortAndClampsToTotal() {
        XCTAssertEqual(ByteRange.next(offset: 4 * mebi, end: nil, total: 4 * mebi + 100), (4 * mebi)...(4 * mebi + 99))
    }

    func testRequestedEndIsHonoured() {
        XCTAssertEqual(ByteRange.next(offset: 10, end: 99, total: 5 * mebi), 10...99)
    }

    func testNothingLeftIsNil() {
        XCTAssertNil(ByteRange.next(offset: 100, end: 99, total: nil))
        XCTAssertNil(ByteRange.next(offset: 1000, end: nil, total: 1000))
        XCTAssertNil(ByteRange.next(offset: 2000, end: nil, total: 1000))
    }

    func testUnknownTotalWithoutEndIsOneChunk() {
        XCTAssertEqual(ByteRange.next(offset: 0, end: nil, total: nil), 0...(mebi - 1))
    }

    func testTotalFromContentRange() {
        XCTAssertEqual(ByteRange.total(contentRange: "bytes 0-1/21700000"), 21_700_000)
        XCTAssertNil(ByteRange.total(contentRange: "bytes */100"))
        XCTAssertNil(ByteRange.total(contentRange: "garbage"))
        XCTAssertNil(ByteRange.total(contentRange: nil))
    }
}
