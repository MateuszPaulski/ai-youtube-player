import XCTest

final class PlaylistStoreTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-22T10:15:00Z")!
    private let keptName = "playlists-unreadable-20261222-101500.json"

    /// Not made yet, so a test can see that saving makes it.
    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func file(_ contents: Data) throws -> URL {
        let folder = folder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "playlists.json")
        try contents.write(to: url)
        return url
    }

    private func ready(_ url: URL, line: UInt = #line) throws -> (store: PlaylistStore, playlists: Playlists, keptAs: String?) {
        var opened: (PlaylistStore, Playlists, String?)?
        if case .ready(let store, let playlists, let keptAs) = PlaylistStore.open(url, now: now) { opened = (store, playlists, keptAs) }
        return try XCTUnwrap(opened, line: line)
    }

    private func off(_ url: URL) -> PlaylistsOff? {
        guard case .off(let why) = PlaylistStore.open(url, now: now) else { return nil }
        return why
    }

    private func entries(_ folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    private func sample() throws -> Playlists {
        let rows = [PlaylistRow(request: VideoRequest(id: "aqz-KE-bpKQ", start: 90), title: .found(VideoTitle(title: "One", author: "Chan")))]
        return try XCTUnwrap(Playlists(restoring: [(PlaylistName("Jazz")!, rows), (PlaylistName("Empty")!, [])]))
    }

    func testMissingFileStartsEmptyAndSaves() throws {
        let folder = folder()
        let url = folder.appending(path: "playlists.json")

        let first = try ready(url)
        XCTAssertEqual(first.playlists.items.count, 0)
        XCTAssertNil(first.keptAs)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))

        let saved = try sample()
        XCTAssertTrue(first.store.save(saved))

        let second = try ready(url)
        XCTAssertNil(second.keptAs)
        XCTAssertEqual(second.playlists.items.map(\.name), saved.items.map(\.name))
        XCTAssertEqual(second.playlists.items.map(\.rows), saved.items.map(\.rows))
    }

    func testUnreadableFilesAreKeptAside() throws {
        let tooMany = SavedPlaylists.File(version: 1, playlists: (0...Playlists.limit).map { SavedPlaylists.List(name: "List \($0)", rows: []) })
        let cases = [
            ("json", Data("not json".utf8)),
            ("limits", try JSONEncoder().encode(tooMany)),
            ("size", Data(count: SavedPlaylists.maxBytes + 1)),
            ("limits", try JSONEncoder().encode(SavedPlaylists.File(version: 1, playlists: ["Jazz", "Jazz\u{200D}"].map { SavedPlaylists.List(name: $0, rows: []) }))),
        ]
        for (reason, bytes) in cases {
            let url = try file(bytes)
            let kept = url.deletingLastPathComponent().appending(path: keptName)

            let opened = try ready(url)
            XCTAssertEqual(opened.playlists.items.count, 0, reason)
            XCTAssertEqual(opened.keptAs, keptName, reason)
            XCTAssertEqual(try Data(contentsOf: kept), bytes, reason)
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), reason)

            XCTAssertTrue(opened.store.save(try sample()), reason)
            XCTAssertEqual(try Data(contentsOf: kept), bytes, reason)
        }
    }

    func testRenameFailureTurnsPlaylistsOff() throws {
        let bytes = Data("not json".utf8), earlier = Data("kept earlier".utf8)
        let url = try file(bytes)
        let kept = url.deletingLastPathComponent().appending(path: keptName)
        try earlier.write(to: kept)

        XCTAssertEqual(off(url), .unreadable)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        XCTAssertEqual(try Data(contentsOf: kept), earlier)
    }

    func testNewerVersionIsLeftUntouched() throws {
        let bytes = Data(#"{"version":2,"x":1}"#.utf8)
        let url = try file(bytes)

        XCTAssertEqual(off(url), .newer)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        XCTAssertEqual(try entries(url.deletingLastPathComponent()), ["playlists.json"])
    }

    func testReadErrorsLeaveTheFileAlone() throws {
        let good = try SavedPlaylists.encode(sample())

        let directory = folder().appending(path: "playlists.json")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        XCTAssertEqual(off(directory), .unreadable)
        XCTAssertEqual(try entries(directory.deletingLastPathComponent()), ["playlists.json"])
        XCTAssertEqual(try entries(directory), [])

        let target = try file(good)
        let link = target.deletingLastPathComponent().appending(path: "link.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertEqual(off(link), .unreadable)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), target.path)
        XCTAssertEqual(try Data(contentsOf: target), good)

        let locked = try file(good)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        XCTAssertEqual(off(locked), .unreadable)
        XCTAssertEqual(try entries(locked.deletingLastPathComponent()), ["playlists.json"])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: locked.path)
        XCTAssertEqual(try Data(contentsOf: locked), good)
    }

    func testFailedSaveReturnsFalse() throws {
        let folder = folder()
        let store = try ready(folder.appending(path: "playlists.json")).store
        let bytes = Data("in the way".utf8)
        try bytes.write(to: folder)

        XCTAssertFalse(store.save(try sample()))
        XCTAssertEqual(try Data(contentsOf: folder), bytes)
    }
}
