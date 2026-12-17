import XCTest

final class BoxScanTests: XCTestCase {
    private func be(_ value: UInt64, bytes: Int) -> Data {
        Data((0..<bytes).map { UInt8(truncatingIfNeeded: value >> UInt64(8 * (bytes - 1 - $0))) })
    }

    private func rawBox(type: String, size: UInt32, payload: Int, fill: UInt8 = 0xAB) -> Data {
        be(UInt64(size), bytes: 4) + Data(type.utf8) + Data(repeating: fill, count: payload)
    }

    private func box(_ type: String, _ payload: Int, fill: UInt8 = 0xAB) -> Data {
        rawBox(type: type, size: UInt32(8 + payload), payload: payload, fill: fill)
    }

    private func largeBox(_ type: String, _ payload: Int) -> Data {
        be(1, bytes: 4) + Data(type.utf8) + be(UInt64(16 + payload), bytes: 8) + Data(repeating: 0xAB, count: payload)
    }

    private func scanned(_ file: Data, piece: Int, order: [Int]? = nil) -> BoxScan {
        var scan = BoxScan(total: Int64(file.count))
        let count = (file.count + piece - 1) / piece
        for index in order ?? Array(0..<count) {
            scan.feed(file.subdata(in: index * piece..<min(file.count, (index + 1) * piece)), at: Int64(index * piece))
        }
        return scan
    }

    private var file: Data {
        box("ftyp", 16) + box("moov", 100) + box("sidx", 40) + (0..<3).reduce(Data()) { data, _ in data + box("moof", 50) + box("mdat", 1000, fill: 0x11) }
    }

    func testKeepsEveryBoxButTheMediaData() {
        let file = file
        XCTAssertEqual(file.count, 3378)
        let scan = scanned(file, piece: file.count)
        XCTAssertEqual(scan.state, .done)
        XCTAssertEqual(scan.pinnedBytes, 378)
        XCTAssertEqual(scan.pinned(from: 0, through: nil), file.subdata(in: 0..<246))
        XCTAssertNil(scan.pinned(from: 246, through: nil))
        XCTAssertNil(scan.pinned(from: 1245, through: nil))
        XCTAssertEqual(scan.pinned(from: 1246, through: nil), file.subdata(in: 1246..<1312))
    }

    func testPinnedReadStopsAtTheRequestOrTheRunEnd() {
        let file = file
        let scan = scanned(file, piece: file.count)
        XCTAssertEqual(scan.pinned(from: 30, through: 39), file.subdata(in: 30..<40))
        XCTAssertEqual(scan.pinned(from: 240, through: .max), file.subdata(in: 240..<246))
        XCTAssertNil(scan.pinned(from: 5, through: 4))
    }

    func testPiecesOfAnySizeInAnyOrder() {
        let file = file
        for piece in [1, 5, 7, 64, 1000] {
            let count = (file.count + piece - 1) / piece
            let orders = [Array(0..<count), Array((0..<count).reversed()), Array(stride(from: 0, to: count, by: 2)) + Array(stride(from: 1, to: count, by: 2))]
            for order in orders {
                let scan = scanned(file, piece: piece, order: order)
                XCTAssertEqual(scan.state, .done, "piece \(piece)")
                XCTAssertEqual(scan.pinnedBytes, 378, "piece \(piece)")
                XCTAssertEqual(scan.pinned(from: 0, through: nil), file.subdata(in: 0..<246), "piece \(piece)")
                XCTAssertEqual(scan.pinned(from: 2312, through: nil), file.subdata(in: 2312..<2378), "piece \(piece)")
            }
        }
    }

    func testWaitsForTheMissingPiece() {
        let file = file
        let count = (file.count + 99) / 100
        var scan = BoxScan(total: Int64(file.count))
        for index in 1..<count { scan.feed(file.subdata(in: index * 100..<min(file.count, (index + 1) * 100)), at: Int64(index * 100)) }
        XCTAssertEqual(scan.state, .scanning)
        XCTAssertEqual(scan.pinnedBytes, 0)
        XCTAssertNil(scan.pinned(from: 0, through: nil))
        scan.feed(file.subdata(in: 0..<100), at: 0)
        XCTAssertEqual(scan.state, .done)
    }

    func testAPieceFedAgainIsIgnored() {
        let file = file
        var scan = BoxScan(total: Int64(file.count))
        for _ in 0..<2 {
            for index in 0..<(file.count + 99) / 100 { scan.feed(file.subdata(in: index * 100..<min(file.count, (index + 1) * 100)), at: Int64(index * 100)) }
        }
        XCTAssertEqual(scan.state, .done)
        XCTAssertEqual(scan.pinnedBytes, 378)
    }

    func testLargeSizesAndBoxesToTheEnd() {
        let large = box("ftyp", 16) + largeBox("mdat", 500) + rawBox(type: "free", size: 0, payload: 20)
        var scan = scanned(large, piece: large.count)
        XCTAssertEqual(scan.state, .done)
        XCTAssertEqual(scan.pinned(from: 0, through: nil), large.subdata(in: 0..<40))
        XCTAssertNil(scan.pinned(from: 40, through: nil))
        XCTAssertEqual(scan.pinned(from: 540, through: nil), large.subdata(in: 540..<568))
        XCTAssertEqual(scan.pinnedBytes, 68)
        let toEnd = box("ftyp", 16) + rawBox(type: "mdat", size: 0, payload: 300)
        scan = scanned(toEnd, piece: toEnd.count)
        XCTAssertEqual(scan.state, .done)
        XCTAssertEqual(scan.pinnedBytes, 32)
    }

    func testGarbageSizesFail() {
        let ftyp = box("ftyp", 16)
        let tooSmall = ftyp + rawBox(type: "moov", size: 4, payload: 0)
        let pastTheEnd = ftyp + rawBox(type: "moov", size: 5000, payload: 10)
        let largeTooSmall = ftyp + be(1, bytes: 4) + Data("moov".utf8) + be(8, bytes: 8)
        let largeHuge = ftyp + be(1, bytes: 4) + Data("moov".utf8) + be(.max, bytes: 8)
        let unfinished = file + Data([0, 0, 0, 9])
        let garbage = [tooSmall, pastTheEnd, largeTooSmall, largeHuge, unfinished]
        for (index, bytes) in garbage.enumerated() { XCTAssertEqual(scanned(bytes, piece: bytes.count).state, .failed, "case \(index)") }
    }

    func testKeptBytesAreBounded() {
        var scan = BoxScan(total: 1 << 30)
        scan.feed(be(UInt64(BoxScan.maxPinned + 1), bytes: 4) + Data("free".utf8), at: 0)
        XCTAssertEqual(scan.state, .failed)
        scan = BoxScan(total: 1 << 30)
        scan.feed(be(1 << 29, bytes: 4) + Data("mdat".utf8), at: 0)
        XCTAssertEqual(scan.state, .scanning)
        XCTAssertEqual(scan.pinnedBytes, 8)
    }

    func testTooManyRunsFail() {
        for (count, expected) in [(BoxScan.maxRuns, BoxScan.State.done), (BoxScan.maxRuns + 1, .failed)] {
            let bytes = box("ftyp", 8) + (0..<count).reduce(Data()) { data, _ in data + box("mdat", 1) }
            XCTAssertEqual(scanned(bytes, piece: bytes.count).state, expected, "\(count) boxes")
        }
    }

    func testNothingMoreAfterFailing() {
        var scan = BoxScan(total: 3378)
        scan.feed(rawBox(type: "moov", size: 4, payload: 0), at: 0)
        XCTAssertEqual(scan.state, .failed)
        let pinned = scan.pinnedBytes
        scan.feed(file.subdata(in: 12..<3378), at: 12)
        XCTAssertEqual(scan.state, .failed)
        XCTAssertEqual(scan.pinnedBytes, pinned)
    }

    private func pieces(_ file: Data, size: Int) -> [Data] {
        stride(from: 0, to: file.count, by: size).map { file.subdata(in: $0..<min(file.count, $0 + size)) }
    }

    func testAPieceFarPastTheFrontierIsNotHeld() {
        let mebi = 1 << 20
        let big = box("ftyp", 16) + box("moov", 100) + box("mdat", 20 * mebi)
        let parts = pieces(big, size: mebi)
        var scan = BoxScan(total: Int64(big.count))
        scan.feed(parts[0], at: 0)
        scan.feed(parts[18], at: Int64(18 * mebi))
        for index in 1...17 { scan.feed(parts[index], at: Int64(index * mebi)) }
        XCTAssertEqual(scan.state, .scanning)
        XCTAssertEqual(scan.frontier, Int64(18 * mebi))
        for index in 18..<parts.count { scan.feed(parts[index], at: Int64(index * mebi)) }
        XCTAssertEqual(scan.state, .done)
        let inOrder = scanned(big, piece: mebi)
        XCTAssertEqual(scan.pinnedBytes, inOrder.pinnedBytes)
        XCTAssertEqual(scan.pinned(from: 0, through: nil), inOrder.pinned(from: 0, through: nil))
    }

    func testAPieceWithinTheBoundIsHeldUntilTheWalkReachesIt() {
        let mebi = 1 << 20
        let big = box("ftyp", 16) + box("moov", 100) + box("mdat", 20 * mebi)
        let parts = pieces(big, size: mebi)
        var scan = BoxScan(total: Int64(big.count))
        scan.feed(parts[0], at: 0)
        scan.feed(parts[17], at: Int64(17 * mebi))
        for index in 1...16 { scan.feed(parts[index], at: Int64(index * mebi)) }
        XCTAssertEqual(scan.frontier, Int64(18 * mebi))
        for index in 18..<parts.count { scan.feed(parts[index], at: Int64(index * mebi)) }
        XCTAssertEqual(scan.state, .done)
        XCTAssertEqual(scan.pinnedBytes, scanned(big, piece: mebi).pinnedBytes)
    }
}
