import XCTest

/// Ordinary launches on a folder of their own. Every video has a saved title, so no lookup goes out.
@MainActor
final class PlayerModelResumeTests: XCTestCase {
    private let a = VideoRequest(id: "aqz-KE-bpKQ", start: 0), b = VideoRequest(id: "jNQXAC9IVRw", start: 0), c = VideoRequest(id: "M7lc1UVf-VE", start: 0)
    private var folder: URL!
    private var file: URL { folder.appending(path: "resume.json") }

    override func setUp() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        folder = url
    }

    private func launch(_ arguments: [String: String] = [:]) -> PlayerModel {
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let own = defaults.volatileDomain(forName: domain)
        defaults.setVolatileDomain(arguments, forName: domain)
        defer { defaults.setVolatileDomain(own, forName: domain) }
        return PlayerModel(fileURL: { folder.appending(path: $0) })
    }

    private func seed(queue rows: [VideoRequest] = []) throws {
        var queue = PlayQueue(), history = PlayHistory()
        for request in rows { _ = queue.add(request, keeping: nil) }
        for request in [a, b, c] {
            let title = TitleState.found(VideoTitle(title: "T", author: nil))
            history.record(request)
            history.resolve(request.id, as: title)
            queue.resolve(request.id, as: title)
        }
        try SavedLists.encode(queue: queue, history: history).write(to: folder.appending(path: "lists.json"))
    }

    private func play(_ model: PlayerModel) throws -> Play {
        let play: Play? = if case .playing(let play) = model.phase { play } else { nil }
        return try XCTUnwrap(play)
    }

    @discardableResult
    private func load(_ model: PlayerModel, at time: Double, of duration: Double = 1000) throws -> PlaybackState {
        let state = PlaybackState()
        (state.isLoading, state.currentTime, state.duration, state.volume, state.isMuted) = (false, time, duration, 0.4, true)
        model.playerLoaded(try play(model), state: state)
        return state
    }

    private func write(_ point: ResumePoint) throws { try point.encoded().write(to: file) }

    func testARestartComesBackToTheSameVideoAndRow() throws {
        try seed(queue: [a, b, a, c])
        let first = launch()
        first.playQueued(first.queue.items[2].id)
        try load(first, at: 754.5)
        first.saveForQuit()
        let lists = try Data(contentsOf: folder.appending(path: "lists.json"))

        let second = launch()

        XCTAssertEqual(try play(second).resume, ResumePoint(request: a, position: 754.5, volume: 0.4, muted: true, row: 2))
        XCTAssertEqual(second.playingRequest, a)
        XCTAssertEqual(second.currentItem, second.queue.items[2].id)
        XCTAssertEqual(second.history, first.history)
        XCTAssertFalse(second.panelOpen)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        second.saveNow()
        XCTAssertEqual(try Data(contentsOf: folder.appending(path: "lists.json")), lists)

        second.playNext()
        XCTAssertEqual(second.playingRequest, c)
        XCTAssertNil(try play(second).resume)
    }

    func testQuittingBeforeThePlayerLoadedKeepsThePoint() throws {
        try seed(queue: [a, b])
        let point = ResumePoint(request: b, position: 12, volume: 0.4, muted: true, row: 1)
        try write(point)
        launch().saveForQuit()
        XCTAssertEqual(try play(launch()).resume, point)
    }

    func testAFinishedVideoIsNotSavedUnlessItWasPlayedAgain() throws {
        try seed()
        let model = launch()
        model.play(a)
        let state = try load(model, at: 999.6)
        model.playerEnded(try play(model), time: 999.6, duration: 1000)
        model.saveForQuit()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        state.currentTime = 10
        model.saveForQuit()
        XCTAssertEqual(ResumePoint.decode(try Data(contentsOf: file))?.position, 10)
    }

    func testAFinishedVideoThatPlaysAgainIsSavedEvenNearTheEnd() throws {
        try seed()
        for duration in [1000.0, 0] {
            let model = launch()
            model.play(a)
            let state = try load(model, at: 999.6)
            model.playerEnded(try play(model), time: 999.6, duration: 1000)
            model.playerPlaying()
            (state.currentTime, state.duration) = (996, duration)
            model.saveForQuit()
            XCTAssertEqual(ResumePoint.decode(try Data(contentsOf: file))?.position, 996, "duration \(duration)")
        }
    }

    func testAFinishedVideoRestartedByAPlayerSwitchIsSaved() throws {
        try seed()
        let model = launch()
        model.play(a)
        try load(model, at: 999.6)
        model.playerEnded(try play(model), time: 999.6, duration: 1000)
        model.playerLoaded(try play(model), state: PlaybackState())
        model.saveForQuit()
        XCTAssertEqual(ResumePoint.decode(try Data(contentsOf: file))?.position, 0)
    }

    func testAfterAnAutoAdvanceTheNewRowIsSaved() throws {
        try seed(queue: [a, b])
        let model = launch()
        model.playQueued(model.queue.items[0].id)
        try load(model, at: 999.6)
        model.playerEnded(try play(model), time: 999.6, duration: 1000)
        try load(model, at: 10)
        model.saveForQuit()
        XCTAssertEqual(ResumePoint.decode(try Data(contentsOf: file)), ResumePoint(request: b, position: 10, volume: 0.4, muted: true, row: 1))
    }

    func testAVideoWhoseRowWasRemovedIsSavedWithoutOne() throws {
        try seed(queue: [a, b])
        let model = launch()
        model.playQueued(model.queue.items[1].id)
        try load(model, at: 10)
        model.removeQueued(model.queue.items[1].id)
        model.saveForQuit()
        XCTAssertEqual(ResumePoint.decode(try Data(contentsOf: file)), ResumePoint(request: b, position: 10, volume: 0.4, muted: true, row: nil))
    }

    func testALiveStreamAtItsEdgeIsKept() throws {
        try seed()
        let model = launch()
        model.play(a)
        try load(model, at: 16_347_812.1, of: 16_347_811.3)
        model.saveForQuit()
        XCTAssertEqual(ResumePoint.decode(try Data(contentsOf: file)), ResumePoint(request: a, position: 0, volume: 0.4, muted: true, row: nil))
    }

    func testNothingIsSavedWithNoVideoOpen() throws {
        try seed()
        let model = launch()
        model.saveForQuit()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        model.play(a)
        try load(model, at: 10)
        model.fail("x")
        model.saveForQuit()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testAPointWithoutItsRowStillOpensTheVideo() throws {
        for row in [1, 9, -1] {
            try seed(queue: [a, b])
            try write(ResumePoint(request: a, position: 12, volume: 1, muted: false, row: row))
            let model = launch()
            XCTAssertEqual(model.playingRequest, a)
            XCTAssertNil(model.currentItem)
        }
    }

    func testABadFileCostsNothing() throws {
        try seed(queue: [a, b])
        try Data("not json".utf8).write(to: file)
        let model = launch()
        XCTAssertEqual(model.phase, .input(error: nil))
        XCTAssertEqual(model.queue.items.map(\.request), [a, b])
        XCTAssertEqual(model.history.items.count, 3)
    }

    func testLinksAtLaunch() throws {
        try seed()
        let point = ResumePoint(request: a, position: 12, volume: 1, muted: false, row: nil)
        try write(point)
        let model = launch()
        model.open(try XCTUnwrap(URL(string: "aiytplayer://add?url=\(b.id)")))
        XCTAssertEqual(try play(model).resume, point)
        XCTAssertEqual(model.queue.items.map(\.request), [b])
        model.open(try XCTUnwrap(URL(string: "aiytplayer://play?url=\(c.id)")))
        XCTAssertEqual(model.playingRequest, c)
        XCTAssertNil(try play(model).resume)
    }

    func testTheURLArgumentWinsAndThePointIsGone() throws {
        try seed()
        try write(ResumePoint(request: a, position: 12, volume: 1, muted: false, row: nil))
        XCTAssertEqual(launch(["url": b.id]).playingRequest, b)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testASmokeRunLeavesTheFileAlone() throws {
        try write(ResumePoint(request: a, position: 12, volume: 1, muted: false, row: nil))
        let bytes = try Data(contentsOf: file)
        let model = launch(["smokeTest": "YES", "store": "t", "url": b.id])
        try load(model, at: 10)
        model.saveForQuit()
        XCTAssertNil(try play(model).resume)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }
}
