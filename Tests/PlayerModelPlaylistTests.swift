import XCTest

/// Each model is a `-store` smoke run on a folder of its own: no network, player or window. A `fail` there would exit the test process.
@MainActor
final class PlayerModelPlaylistTests: XCTestCase {
    private let onScreen = "aqz-KE-bpKQ", b = "jNQXAC9IVRw", c = "M7lc1UVf-VE", d = "dQw4w9WgXcQ"
    private var folder: URL!
    private var file: URL { folder.appending(path: "smoke-t-playlists.json") }

    override func setUp() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        folder = url
    }

    private func model(_ extra: [String: String] = [:]) -> PlayerModel {
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let own = defaults.volatileDomain(forName: domain)
        let arguments = ["smokeTest": "YES", "store": "t", "url": onScreen].merging(extra) { $1 }
        defaults.setVolatileDomain(arguments, forName: domain)
        defer { defaults.setVolatileDomain(own, forName: domain) }
        return PlayerModel(fileURL: { folder.appending(path: $0) })
    }

    private func open(_ model: PlayerModel, _ link: String) throws -> LinkCommand.Refusal? {
        model.open(try LinkCommand.parse(XCTUnwrap(URL(string: "aiytplayer://" + link))).get())
    }

    private func stored() throws -> [Playlist] { try SavedPlaylists.decode(Data(contentsOf: file)).get().playlists.items }

    private func parsed(_ text: String) throws -> PlaylistText.Parsed { try PlaylistText.parse(Data(text.utf8), fileName: "x.txt").get() }

    private func rows(_ model: PlayerModel, _ name: String) -> [PlaylistRow]? { PlaylistName(name).flatMap(model.playlists.named)?.rows }

    func testALinkThatCreatesAPlaylistIsOnDiskAtOnce() throws {
        let model = model()

        XCTAssertNil(try open(model, "add?playlist=Jazz&url=\(b)&url=\(c)"))

        XCTAssertEqual(try stored().map(\.name.text), ["Jazz"])
        XCTAssertEqual(try stored().first?.rows.map(\.id), [b, c])
    }

    func testAPlayLinkStartsTheFirstVideoOfThePlaylist() throws {
        let model = model()
        XCTAssertNil(try open(model, "add?playlist=Jazz&url=\(b)&url=\(c)"))

        XCTAssertNil(try open(model, "play?playlist=Jazz"))

        XCTAssertEqual(model.playingRequest?.id, b)
        XCTAssertEqual(model.queue.items.map(\.request.id), [b, c])
        XCTAssertEqual(model.currentItem, model.queue.items.first?.id)
    }

    func testASecondPlayLinkWithinFiveSecondsOnlyQueues() throws {
        let model = model()
        XCTAssertNil(try open(model, "add?playlist=Jazz&url=\(b)"))
        XCTAssertNil(try open(model, "add?playlist=Rock&url=\(c)&url=\(d)"))
        XCTAssertNil(try open(model, "play?playlist=Jazz"))
        let first = model.phase

        XCTAssertNil(try open(model, "play?playlist=Rock"))

        XCTAssertEqual(model.phase, first)
        XCTAssertEqual(model.queue.items.map(\.request.id), [b, c, d])
    }

    func testALinkToAMissingPlaylistChangesNothing() throws {
        let model = model()
        XCTAssertNil(try open(model, "add?playlist=Jazz&url=\(b)"))
        let playlists = model.playlists, phase = model.phase, bytes = try Data(contentsOf: file)

        XCTAssertEqual(try open(model, "add?playlist=Nope"), .playlistMissing)
        XCTAssertEqual(try open(model, "play?playlist=Nope"), .playlistMissing)
        model.saveNow()

        XCTAssertEqual(model.playlists, playlists)
        XCTAssertEqual(model.phase, phase)
        XCTAssertEqual(model.queue.items.count, 0)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testAFileFromANewerVersionRefusesEveryChangeAndKeepsItsBytes() throws {
        let bytes = Data(#"{"version":2}"#.utf8)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try bytes.write(to: file)
        let model = model()
        XCTAssertEqual(model.playlistsOff, .newer)

        for link in ["add?playlist=Jazz&url=\(b)", "add?playlist=Jazz", "play?playlist=Jazz"] {
            XCTAssertEqual(try open(model, link), .playlistsOff, link)
        }
        XCTAssertNil(model.createPlaylist(PlaylistName("Jazz")!))
        XCTAssertNil(model.createPlaylist(PlaylistName("Rock")!, adding: VideoRequest(id: b, start: 0)))
        XCTAssertEqual(model.importPlaylists(try parsed("# Jazz\nhttps://youtu.be/\(b)\n")), ImportReport())
        model.saveNow()

        XCTAssertEqual(model.playlists.items, [])
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testAnImportLeavesExistingPlaylistsAloneAndIsOnDiskAtOnce() throws {
        let model = model()
        XCTAssertNil(try open(model, "add?playlist=Jazz&url=\(b)"))
        let before = model.playlists.items

        let report = model.importPlaylists(try parsed("# Jazz\nhttps://youtu.be/\(c)\n# Rock\nhttps://youtu.be/\(d)\n"))

        XCTAssertEqual(report, ImportReport(playlists: 2, rows: 2, renamed: 1))
        for old in before { XCTAssertEqual(model.playlists[old.id], old) }
        XCTAssertEqual(try stored().map(\.name.text), ["Jazz", "Jazz 2", "Rock"])
        XCTAssertEqual(try stored().map { $0.rows.map(\.id) }, [[b], [c], [d]])
    }

    func testAKnownTitleIsCopiedToRowsAddedByALink() throws {
        let model = model(["smokeTitle": "Known"])

        XCTAssertNil(try open(model, "add?playlist=Jazz&url=\(onScreen)&url=\(b)"))

        XCTAssertEqual(rows(model, "Jazz")?.map(\.title.found?.title), ["Known", nil])
    }

    func testAKnownTitleIsCopiedToRowsAddedByAnImport() throws {
        let model = model(["smokeTitle": "Known"])

        _ = model.importPlaylists(try parsed("# Jazz\nhttps://youtu.be/\(onScreen)\nhttps://youtu.be/\(b)\n"))

        XCTAssertEqual(rows(model, "Jazz")?.map(\.title.found?.title), ["Known", nil])
    }

    func testALinkReachesThePlaylistWhoseNameLooksTheSame() throws {
        let model = model()
        let pairs = [("ΟΔΟΣ", "οδος"), ("Straße", "STRASSE"), ("Jazz", "Jazz\u{200D}"), ("Rock", "Rock\u{200C}"), ("Soul", "Soul\u{FE0F}")]

        for (kept, typed) in pairs {
            XCTAssertNotNil(model.createPlaylist(PlaylistName(kept)!))
            var link = URLComponents(string: "aiytplayer://add")!
            link.queryItems = [URLQueryItem(name: "playlist", value: typed), URLQueryItem(name: "url", value: b)]
            XCTAssertNil(model.open(try LinkCommand.parse(XCTUnwrap(link.url)).get()), kept)
            XCTAssertEqual(rows(model, kept)?.map(\.id), [b], kept)
        }

        XCTAssertEqual(model.playlists.items.count, pairs.count)
    }

    func testARenameThatLooksTheSameIsSaved() throws {
        let model = model()
        let id = try XCTUnwrap(model.createPlaylist(PlaylistName("Jazz")!))

        for text in ["JAZZ", "JAZZ\u{FE0F}"] {
            XCTAssertTrue(model.renamePlaylist(id, to: PlaylistName(text)!))
            XCTAssertEqual(try stored().first?.name.text.unicodeScalars.map(\.value), text.unicodeScalars.map(\.value))
        }
    }

    func testADeleteIsOnDiskAtOnceAndLeavesTheQueueAlone() throws {
        let model = model()
        XCTAssertNil(try open(model, "add?playlist=Jazz&url=\(b)&url=\(c)"))
        let id = try XCTUnwrap(model.playlists.items.first?.id)
        model.queuePlaylist(id)
        let queue = model.queue

        model.deletePlaylist(id)

        XCTAssertEqual(try stored(), [])
        XCTAssertEqual(queue.items.map(\.request.id), [b, c])
        XCTAssertEqual(model.queue, queue)
    }

    private func setWritable(_ writable: Bool) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: writable ? 0o755 : 0o555], ofItemAtPath: folder.path)
    }

    private func makeReadOnly() throws {
        try setWritable(false)
        addTeardownBlock { [folder] in try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder!.path) }
    }

    func testAFailedWriteIsReportedUntilTheNextChangeWritesIt() throws {
        let model = model()
        XCTAssertNotNil(model.createPlaylist(PlaylistName("One")!))
        XCTAssertFalse(model.playlistsSaveFailed)

        try makeReadOnly()
        XCTAssertNotNil(model.createPlaylist(PlaylistName("Two")!))
        XCTAssertTrue(model.playlistsSaveFailed)
        XCTAssertEqual(try stored().map(\.name.text), ["One"])

        try setWritable(true)
        XCTAssertNotNil(model.createPlaylist(PlaylistName("Six")!))
        XCTAssertFalse(model.playlistsSaveFailed)
        XCTAssertEqual(try stored().map(\.name.text), ["One", "Six", "Two"])
    }

    /// `saveNow` is what quitting calls.
    func testAFailedWriteIsTriedAgainAtQuit() throws {
        let model = model()
        try makeReadOnly()
        XCTAssertNotNil(model.createPlaylist(PlaylistName("One")!))

        try setWritable(true)
        model.saveNow()

        XCTAssertFalse(model.playlistsSaveFailed)
        XCTAssertEqual(try stored().map(\.name.text), ["One"])
    }

    func testAFailedDeleteOfTheLastPlaylistIsReported() throws {
        let model = model()
        let id = try XCTUnwrap(model.createPlaylist(PlaylistName("One")!))
        try makeReadOnly()

        model.deletePlaylist(id)

        XCTAssertEqual(model.playlists.items, [])
        XCTAssertTrue(model.playlistsSaveFailed)
    }

    func testTheImportAlertSaysWhenImportedPlaylistsWereNotSaved() throws {
        let model = model()
        try makeReadOnly()

        let report = model.importPlaylists(try parsed("# Jazz\nhttps://youtu.be/\(b)\n"))

        XCTAssertEqual(model.importDetails(report), "Videos: 1\nThey could not be saved yet.")
        XCTAssertEqual(model.importDetails(ImportReport()), "Videos: 0")
    }

    func testTheImportAlertAddsNothingAfterAWriteThatWorked() throws {
        let model = model()

        let report = model.importPlaylists(try parsed("# Jazz\nhttps://youtu.be/\(b)\n"))

        XCTAssertEqual(model.importDetails(report), "Videos: 1")
    }
}
