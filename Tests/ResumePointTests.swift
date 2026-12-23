import XCTest

final class ResumePointTests: XCTestCase {
    private let id = "aqz-KE-bpKQ"
    private var point: ResumePoint { ResumePoint(request: VideoRequest(id: id, start: 90), position: 754.5, volume: 0.4, muted: true, row: 2) }

    private func decode(_ changes: [String: Any]) throws -> ResumePoint? {
        let valid: [String: Any] = ["version": 1, "id": id, "start": 90, "position": 754.5, "volume": 0.4, "muted": true, "row": 2]
        return ResumePoint.decode(try JSONSerialization.data(withJSONObject: valid.merging(changes) { $1 }))
    }

    private func store() throws -> ResumeStore {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return ResumeStore(url: folder.appending(path: "resume.json"))
    }

    func testRoundTrip() throws {
        XCTAssertEqual(ResumePoint.decode(try point.encoded()), point)
        var direct = point
        direct.row = nil
        XCTAssertEqual(ResumePoint.decode(try direct.encoded()), direct)
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: direct.encoded()) as? [String: Any])
        XCTAssertNil(file["row"])
    }

    func testShapeIsVersion1() throws {
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: point.encoded()) as? [String: Any])
        XCTAssertEqual(Set(file.keys), ["version", "id", "start", "position", "volume", "muted", "row"])
        XCTAssertEqual(file["version"] as? Int, 1)
    }

    func testValuesOutsideTheirRangeFallBack() throws {
        XCTAssertEqual(try decode([:]), point)
        for bad in [-1, 1_000_000_000] {
            XCTAssertEqual(try decode(["start": bad])?.request.start, 0)
            XCTAssertEqual(try decode(["position": bad])?.position, 0)
        }
        for bad in [-0.1, 1.1] { XCTAssertEqual(try decode(["volume": bad])?.volume, 1) }
    }

    func testAnUnusableFileIsNoPoint() throws {
        let bad: [[String: Any]] = [["version": 2], ["id": "short"], ["id": 1], ["position": "754"], ["muted": 1], ["volume": NSNull()], ["row": "2"]]
        for change in bad { XCTAssertNil(try decode(change), "\(change)") }
        for text in ["", "[]", "{}", #"{"version":1}"#] { XCTAssertNil(ResumePoint.decode(Data(text.utf8)), text) }
    }

    func testAPointIsTakenOnce() throws {
        let store = try store()
        XCTAssertNil(store.take())
        store.save(point)
        XCTAssertEqual(store.take(), point)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url.path))
        XCTAssertNil(store.take())
    }

    func testAnUnusableFileIsReplacedByTheNextSave() throws {
        for bytes in [Data("not json".utf8), Data(count: 4097)] {
            let store = try store()
            store.save(point)
            try bytes.write(to: store.url)
            XCTAssertNil(store.take())
            XCTAssertFalse(FileManager.default.fileExists(atPath: store.url.path))
            store.save(point)
            XCTAssertEqual(store.take(), point)
        }
    }
}
