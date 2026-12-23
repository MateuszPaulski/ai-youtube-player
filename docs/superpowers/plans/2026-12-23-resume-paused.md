# Resume Paused Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** After a quit or an update, the app opens the video that was on screen at the same position, paused.

**Architecture:** `ResumePoint` is one checked value in its own file, `resume.json`, written on quit and read and deleted at launch by `ResumeStore`. `PlayerModel` takes it from the loaded player's `PlaybackState` on quit and turns it back into a `Play` at launch. `PlayerSession` starts such a play with `PlayerStart.paused`, which each backend honours.

**Tech Stack:** Swift 6, SwiftUI, AppKit, WebKit (YouTube IFrame API), AVFoundation, XCTest, XcodeGen.

**Spec:** `docs/superpowers/specs/2026-12-23-resume-paused-design.md`. It holds the trial's measurements that the embed rules below come from.

## Global Constraints

- macOS 14.0 deployment target, Swift 6 strict concurrency. No new package, entitlement or setting.
- Work only in this worktree, on branch `resume-paused`. Do not push, switch branches or use `git stash`.
- **TEST** means `xcodegen generate && xcodebuild -project YTPlayer.xcodeproj -scheme YTPlayerTests -destination 'platform=macOS,arch=arm64' -derivedDataPath build test`. It must end in `** TEST SUCCEEDED **`. Baseline at 3bc8eec: 303 tests.
- **BUILD** means `scripts/build-app.sh PRODUCT_BUNDLE_IDENTIFIER=pl.com.c1.ytplayer.dbg40 YTP_URL_SCHEME=aiytplayer-dbg`. It must print `claims scheme: aiytplayer-dbg` and `update feed: none`. TEST does not compile the whole app, so every code task runs both. Never build without these two overrides.
- The built app is `build/Build/Products/Release/YTPlayer.app`. Stop a test copy by its process id only, never by name.
- Never touch `/Applications/YTPlayer.app`, or the real bundle id, scheme or container (`pl.com.c1.ytplayer`, `aiytplayer`). Never run `generate_keys` or touch the keychain.
- The owner is using this Mac: no sound, no taking focus, no clicks or key presses.
- `YTPlayerTests` has no host app. It compiles only `Tests/` and the source files listed under it in `project.yml`.
- `lists.json` and `playlists.json` keep their format, and all existing log lines keep their exact form.
- Nothing may play by itself after a launch, and a restored video must not change History.
- Logs go through `Log.event`: video ids, counts and reasons. Never a title, a path or a position.
- Comments: write code that needs none. At most one or two lines, for what the code cannot show. Minimum code, no unrequested features.
- Not in this plan: `MARKETING_VERSION`.
- Every commit message ends with the attribution line your session gives you.

## Review Focus

1. **An arrow key before the first play.** YouTube's `seekTo` starts playback from the cued state, so a seek would play aloud. It must move the spot and stay paused. Task 2, Step 4; no unit test reaches the web page, so a person checks it in Task 5.
2. **Space pressed while the restored video still loads.** The page cannot take the command yet. The video must start once it is ready, not show a pause icon over a still picture. Task 2, Step 4; Task 5.
3. **Quit again without pressing play, or before the player has loaded.** The position must survive any number of restarts. Task 3: `testQuittingBeforeThePlayerLoadedKeepsThePoint`; Task 5, Step 2.
4. **The same video twice in the queue, or a queue that no longer matches.** Next must follow the row that was playing, or count from the top. Tasks 1 and 3: `testARowCountsOnlyForItsOwnVideo`, `testARestartComesBackToTheSameVideoAndRow`, `testAPointWithoutItsRowStillOpensTheVideo`.
5. **A live stream paused at its live edge.** Its time is at or past its duration, which looks like the end. It must come back. Task 3: `testALiveStreamAtItsEdgeIsKept`.

## File Structure

| File | Task | Responsibility |
| --- | --- | --- |
| `Sources/YTPlayer/ResumePoint.swift` (new) | 1 | `ResumePoint` (the value and its checks) and `ResumeStore` (the file) |
| `Sources/YTPlayer/PlayQueue.swift` | 1 | `Play.resume`, row lookup by index, `AutoAdvance.atEnd` |
| `PlayerBackend.swift`, `PlayerSession.swift`, `EmbedBackend.swift`, `NativeVideoBackend.swift`, `MusicBackend.swift` | 2 | A start that comes up paused |
| `PlayerModel.swift`, `PlayerSession.swift` (one line), `YTPlayerApp.swift` | 3 | Capture on quit, restore at launch |
| `docs/adr/0014-…md` (new), `ADR.md`, ADR-0006, `README.md`, `docs/development.md` | 4 | Records and docs |

---

### Task 1: The saved point and its file

**Files:**
- Create: `Sources/YTPlayer/ResumePoint.swift`, `Tests/ResumePointTests.swift`
- Modify: `Sources/YTPlayer/PlayQueue.swift` (`Play`, `PlayQueue`, `AutoAdvance`), `project.yml` (add `ResumePoint.swift` at the end of the test target's list), `Tests/PlayQueueTests.swift`

**Interfaces:**
- Consumes: `AppFiles.read(_:maxBytes:) throws(ReadFailure) -> Data?` (nil when there is no file), `SavedLists.Row`, `SavedLists.check(_:)`, `YouTubeURL.cap`, `VideoRequest`.
- Produces:
  - `struct ResumePoint: Equatable, Sendable { var request: VideoRequest; var position: Double; var volume: Double; var muted: Bool; var row: Int? }` with `func encoded() throws -> Data` and `static func decode(_ data: Data) -> ResumePoint?`
  - `struct ResumeStore { let url: URL; func take() -> ResumePoint?; func save(_ point: ResumePoint) }`
  - `Play.resume: ResumePoint?`, default nil, declared last
  - `PlayQueue.item(at row: Int?, for videoID: String) -> QueueItem.ID?`
  - `AutoAdvance.atEnd(time: Double, duration: Double) -> Bool`

- [ ] **Step 1: Write the failing tests.** `Tests/ResumePointTests.swift`:

```swift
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
            store.save(point)
            XCTAssertEqual(store.take(), point)
        }
    }
}
```

In `Tests/PlayQueueTests.swift` (use that file's own way of building requests if it has one):

```swift
func testARowCountsOnlyForItsOwnVideo() throws {
    let a = VideoRequest(id: "aqz-KE-bpKQ", start: 0), b = VideoRequest(id: "jNQXAC9IVRw", start: 0)
    var queue = PlayQueue()
    for request in [a, b, a] { _ = queue.add(request, keeping: nil) }
    XCTAssertEqual(queue.item(at: 2, for: a.id), queue.items[2].id)
    XCTAssertEqual(queue.item(at: 0, for: a.id), queue.items[0].id)
    for row in [1, 3, -1, nil] { XCTAssertNil(queue.item(at: row, for: a.id)) }
}

func testAtEndIsWithinFiveSecondsOrAnUnknownDuration() {
    XCTAssertTrue(AutoAdvance.atEnd(time: 95, duration: 100))
    XCTAssertFalse(AutoAdvance.atEnd(time: 94.9, duration: 100))
    XCTAssertTrue(AutoAdvance.atEnd(time: 0, duration: 0))
}
```

- [ ] **Step 2: Run TEST.** Expected: the build fails with `cannot find 'ResumePoint' in scope`.
- [ ] **Step 3: Implement `ResumePoint.swift`.**
  - The file is `{"version":1,"id","start","position","volume","muted","row"}`, `row` left out when nil, through a private `Codable` struct. Any other version gives nil.
  - Check `id` and `start` with `SavedLists.check`. `position` outside `0..<Double(YouTubeURL.cap)` becomes 0, and `volume` outside `0...1` becomes 1.
  - `take()` reads at most 4096 bytes with `AppFiles.read`, deletes the file, then decodes. No file is silent. A read that throws logs `resume unreadable reason=<rawValue>`; a file that does not decode logs `resume unreadable reason=json`.
  - `save(_:)` creates the folder and writes atomically, as `ListStore.save` does. It logs `resume saved` or `resume save failed`.
- [ ] **Step 4: Implement the three additions in `PlayQueue.swift`.** `shouldAdvance` uses `atEnd` for its time rule.
- [ ] **Step 5: Run TEST, then BUILD.** Expected: 311 tests pass.
- [ ] **Step 6: Commit** `Add the saved point a restart comes back to`, with all five files.

---

### Task 2: Players that come up paused

The app does not create a play with `resume` yet, so its behaviour must not change. The test target cannot load a web page or a stream: the gate is the smoke runs, and Task 5 checks the paused start.

**Files:**
- Modify: `Sources/YTPlayer/PlayerBackend.swift` (`PlayerStart`), `PlayerSession.swift` (`start`, `handle`), `EmbedBackend.swift`, `NativeVideoBackend.swift` (`load`), `MusicBackend.swift` (`load`)

**Interfaces:**
- Consumes: `Play.resume: ResumePoint?` with `position: Double`, `volume: Double`, `muted: Bool`.
- Produces: `PlayerStart.paused: Bool`, default false, declared last. After `load`, every backend's `state.currentTime` is `start.position`, and with `paused` also `state.isPaused == true` and `state.isPlaying == false`.

- [ ] **Step 1: `PlayerStart.paused`**, with a doc comment: a restored video waits for its first play.
- [ ] **Step 2: `PlayerSession`.**
  - The position before any carry-over is `play.resume?.position`, else `request.start`. The `resumeTime` fallback stays `request.start`. With no outgoing backend, volume and mute come from `play.resume`.
  - New `private var heldPaused = false`: set to `play.resume != nil` when `start` gets a play other than `loaded`, left alone when the same play restarts in another player, and false again at `PLAYING`. Make that comparison before `loaded = play`; after it, the flag is never set and a restored video plays aloud. It is passed as `paused`.
  - The `load id=… start=… player=…` line gets the suffix ` paused` when `heldPaused`.
- [ ] **Step 3: Native and music.** In `load`, `state.isPlaying = !start.paused` and `state.isPaused = start.paused`. Keep the comment about the first press true. `AVPlaybackDriver` needs no change.
- [ ] **Step 4: Embed.** Page: with `paused`, `autoplay:0` and no `playVideo()` in `onReady`; everything else as today. Native side, with one new property, `cuedID: String?`, the video id from a paused `load` until the first play:

| Where | Rule |
| --- | --- |
| `load` | Sets `currentTime`, `isPaused` and `cuedID` from the start |
| leaving the cue (helper) | If `cuedID` is set: clear it and set `pendingSeek` to `(state.currentTime, now + 3 s)`, because the page reports time 0 for a moment as play begins |
| `play()` | Sets `isPlaying`. While `state.isLoading` that is all; otherwise leaves the cue and runs `playVideo()` |
| `ready` | After `isLoading = false`: if `state.isPlaying`, call `play()`, which carries out a press made while loading |
| `state` codes 1 and 3 | Leave the cue before the time is applied. A click on the page starts it without `play()` |
| `state`, `isPaused` | Also true while `cuedID` is set |
| `applyTime` | While `cuedID` is set: take only the duration |
| `seek(to:)` | While `cuedID` is set: ignored if `state.isLoading`; otherwise set `currentTime` to at least 0 and run `ytp.cueVideoById({videoId:'<id>',startSeconds:<%.3f>})`, because `seekTo` would start playback |

- [ ] **Step 5: Run TEST and BUILD.** Expected: 311 tests pass.
- [ ] **Step 6: Smoke runs, unchanged.** For `embed`, `native` and `music`: `build/Build/Products/Release/YTPlayer.app/Contents/MacOS/YTPlayer -url "https://youtu.be/aqz-KE-bpKQ?t=60" -player <kind> -smokeTest YES; echo $?`. Expected: `state=PLAYING`, `smoke ok`, `0`, and no ` paused` in the `load` line. A network or YouTube refusal in native or music: run the same command on a build of 3bc8eec in a scratch worktree before blaming the change.
- [ ] **Step 7: Commit** `Let every player come up paused`.

---

### Task 3: Save on quit, restore at launch

**Files:**
- Modify: `Sources/YTPlayer/PlayerModel.swift` (`init`, `playerEnded`, next to `saveNow`), `PlayerSession.swift` (`start`), `YTPlayerApp.swift` (`applicationWillTerminate`), `project.yml` (add `PlayerBackend.swift` at the end of the test target's list)
- Create: `Tests/PlayerModelResumeTests.swift`

**Interfaces:**
- Consumes: Task 1's `ResumePoint`, `ResumeStore`, `Play.resume`, `PlayQueue.item(at:for:)`, `AutoAdvance.atEnd(time:duration:)`; `PlaybackRules.resumeTime(currentTime:duration:fallback:)`.
- Produces: `PlayerModel.playerLoaded(_ play: Play, state: PlaybackState)` and `PlayerModel.saveForQuit()`.

- [ ] **Step 1: Add `PlayerBackend.swift` to the test target and write the failing tests.** These models are ordinary launches, not smoke runs, so an untitled row would start a real title lookup. `seed` gives every video a title; use no other videos.

```swift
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
```

- [ ] **Step 2: Run TEST.** Expected: the build fails, `value of type 'PlayerModel' has no member 'playerLoaded'`.
- [ ] **Step 3: Restore in `PlayerModel.init`.**
  - An ordinary launch makes a `ResumeStore` on `fileURL("resume.json")` and always calls `take()`, so a launch with `-url` uses the point up too. A smoke run makes none.
  - After the `-url` branch, with no `-url` and a point: set `phase` to a `Play` with the next serial, `item` from `queue.item(at:for:)` and `resume` set. Do not call `start` or `play`. Log `resume id=<id> row=<yes|no>`.
- [ ] **Step 4: Capture.**
  - `playerLoaded` keeps the play and its state. `PlayerSession.start` calls it right after it sets `self.backend`.
  - `playerEnded` remembers the play that ended, before the guard that decides on advancing.
  - `saveForQuit()` calls `saveNow()`, then saves a point unless one of these holds: nothing is `.playing`; that play is the one that ended and `AutoAdvance.atEnd` holds for its state's time and duration; or the play was never loaded and has no `resume`.
  - The point: `position` from `PlaybackRules.resumeTime` with `request.start` as the fallback, volume and mute from the state, and `row` as the current index of `play.item`. For a play that was never loaded, its own `resume` with the current `row`.
  - The doc comment on the kept state gives the reason: closing the window tears the player down before the app terminates, but the state keeps its values.
- [ ] **Step 5: `applicationWillTerminate` calls `saveForQuit()`** in place of `saveNow()`.
- [ ] **Step 6: Run TEST and BUILD.** Expected: 321 tests pass.
- [ ] **Step 7: Smoke run** as in Task 2, Step 6, with `embed` only. Expected: `smoke ok`, `0`, and no line starting with `resume`.
- [ ] **Step 8: Commit** `Come back to the video on screen, paused`.

---

### Task 4: Records and docs

**Files:**
- Create: `docs/adr/0014-come-back-to-the-video-on-screen-paused.md`
- Modify: `ADR.md`, `docs/adr/0006-queue-and-history-kept-in-a-json-file.md`, `README.md`, `docs/development.md`

Write in the files' existing tone. Check every statement against the code on this branch, not against this plan.

- [ ] **Step 1: ADR-0014.** `# ADR-0014 — Come back to the video on screen, paused`, `Date: 2026-12-23`, `Status: proposed`, then Context, Decision, Consequences. It must cover:
  - the owner's choice, and the rejected ones: playing by itself after an update only, playing by itself after every quit, the top History row;
  - `resume.json`: written on quit only, read and deleted at launch, and why it is not a field in `lists.json`;
  - the embed: `autoplay:0` with `start`, the thumbnail and YouTube's red play button instead of the frame, `cueVideoById` for a seek because `seekTo` starts playback, and the rejected muted play and pause;
  - consequences: a launch contacts YouTube before play is pressed; a crash, a force-quit or a failed load (offline) loses the position; Clear History does not remove the video on screen; going back to 1.3 and updating again opens that old point once; how to remove it all.
- [ ] **Step 2: Index and correction.** Add the ADR-0014 row to `ADR.md`, newest last. Append `**Correction (2026-12-23).**` to ADR-0006, in the style of the one there: "Nothing starts at launch; no row is current" no longer holds. The video that was on screen opens paused and its row is current again; nothing plays by itself. Link ADR-0014.
- [ ] **Step 3: `README.md`.**
  - Features: one line after the History line, saying that the app reopens the video that was on screen, at the same position and paused.
  - The "No telemetry" paragraph: on quit the video on screen, its position and volume are kept in a file in the app's container until the next launch, and that launch contacts YouTube to load the video before you press play.
- [ ] **Step 4: `docs/development.md`.**
  - Tests: add the saved point, and what the model does with it, to the lists of what is covered.
  - In "Saved queue and History", replace the bullet "Nothing starts at launch and no row is current." with a pointer to a new section, "Saved position", after it: path, shape, checks, when it is written, taken and not written, the rule for the row, the log lines (`resume id=… row=yes|no`, `resume saved`, `resume save failed`, `resume unreadable reason=read|size|json`, and ` paused` on the `load` line), that smoke runs neither read nor write it, and that `kill -TERM` skips the save while a quit event does not.
- [ ] **Step 5: Check.** `grep -rn "Nothing starts at launch" README.md docs/development.md` finds nothing. Every quoted log line is found in `Sources/`. All relative links resolve. `git diff --stat` shows only the files above.
- [ ] **Step 6: Commit** `Docs: record and describe the paused restart`.

---

### Task 5: Check the real app

No product code. If a check fails, stop and report the log. Do not patch.

**Setup.** BUILD at `HEAD`. The folder is `~/Library/Containers/pl.com.c1.ytplayer.dbg40/Data/Library/Application Support/pl.com.c1.ytplayer.dbg40/`. If macOS asks for access to it, leave the prompt for the owner and say so. Launch once and quit, so that the container exists.

- Start: `open -g -n -a "$app" --stdout "$log" --stderr "$log" --args -watchClipboard NO -player <kind>`, and find the process id with `pgrep -f "$app/Contents/MacOS/YTPlayer"`.
- Quit: `swift -e 'import AppKit; print(NSRunningApplication(processIdentifier: <pid>)!.terminate())'`. Not `kill -TERM`, which skips the save.
- Clicks posted by a script do nothing in an inactive window, so clicking is for a person.
- **Every saved point used here has `"muted":true`.** Look at `resume.json` before each launch. Do not send a play link to an app that is not running: it could play aloud.
- Seed, with the app stopped: `lists.json` = `{"version":1,"queue":[{"id":"jNQXAC9IVRw","start":0,"played":true,"title":"One"},{"id":"aqz-KE-bpKQ","start":0,"played":true,"title":"Two"},{"id":"M7lc1UVf-VE","start":0,"title":"Three"}],"history":[{"id":"aqz-KE-bpKQ","start":0,"title":"Two"},{"id":"jNQXAC9IVRw","start":0,"title":"One"},{"id":"M7lc1UVf-VE","start":0,"title":"Three"}]}` and `resume.json` = `{"version":1,"id":"aqz-KE-bpKQ","start":0,"position":120.5,"volume":0.4,"muted":true,"row":1}`.

**An agent checks from the command line:**

- [ ] **Step 1: Restored and silent, for each of the three players** (seed again each time). Within 20 s the log has `resume id=aqz-KE-bpKQ row=yes`, `load id=aqz-KE-bpKQ start=0 player=<kind> paused` and `ready`. Through 30 s after the launch it has no `state=PLAYING`, `watchdog`, `failed`, `history add` or `title id=`. `resume.json` is gone.
- [ ] **Step 2: Quit without playing.** `resume saved` is in the log, `resume.json` has the seeded values (the position within 0.1), and the `shasum` of `lists.json` has not changed. Repeat the launch and the quit once: the same.
- [ ] **Step 3: A video that really played.** With the restored, muted video loaded, send `open -g -a "$app" 'aiytplayer-dbg://play?url=M7lc1UVf-VE'`. The mute carries over. Expected: a `load` line without ` paused`, then `state=PLAYING`. Quit about 10 s later. `resume.json` has that id, a position above 3, `"volume":0.4`, `"muted":true` and no `row`. Launch: `resume id=M7lc1UVf-VE row=no`, `ready`, no `state=PLAYING`.
- [ ] **Step 4: Bad files.** `not json`, `{"version":2}` and 5,000 bytes in turn: `resume unreadable reason=json`, `json` and `size`, no `load` line, and `store loaded queue=3 …`.
- [ ] **Step 5: Offline is a person's check.** Do not touch the network. Stop your processes by id, and report the container left behind. `git status --short` is empty.

**A person checks by looking and clicking** (hand this list to the owner; the agent must not tick it):

1. Play a video from the middle of the queue, move into it, quit with Cmd-Q and reopen. The same video is there, paused and silent, with the right time, length, title and volume, the control bar in place and none of YouTube's extra buttons. In the embed the picture is YouTube's thumbnail with a red play button; in the native player it is the frame; in the music player the bars are at rest.
2. Start it, on separate launches, with the bar's button, with space, with a click in the middle of the video and with a click near its edge. It starts at the saved time, the slider does not jump to 0, and the bar hides again.
3. Before pressing play: arrow keys, also held down, and the slider move the time and nothing sounds; volume and mute work; a switch to another player stays paused at the same time.
4. Press space at once after the launch, while the spinner still shows: the video starts when it is ready.
5. Close the window in place of Cmd-Q: the same result.
6. Let the video end: the next row in the queue starts. Quit after the last video has ended: the start screen.
7. With the app closed, open a play link: does the window appear by itself, here and in 1.3? Only that video plays, at full volume as in 1.3. With an add link, the restored video stays paused and the queue grows.
8. Without a network: the start screen with the usual message.
9. **A real update**, with two test builds or the first release after this one: Install and Relaunch comes back to the video, paused.

---

## Finish (orchestrator)

1. The change parses one local file and builds a script string from a checked video id and a formatted number. Decide on the security review with that in mind.
2. `scripts/e2e-update.sh` quits with `kill -TERM` and plays nothing, so it does not cover this feature and needs no change.
3. The version bump and the release are separate.

## Self-review notes

- **Spec coverage:** the file, its checks and the row: Task 1. The paused start, seeks and player switches: Task 2. Capture, restore, links and smoke runs: Task 3. Privacy text and records: Task 4. What the trial left open: Task 5.
- **Not covered by an automated test:** `PlayerSession` and the backends, because the test target cannot run a player. Smoke runs show that ordinary starts are unchanged; Task 5 checks the paused ones.
