# Playlists Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Named playlists of YouTube videos inside the app, filled by hand, by add-only `aiytplayer://` links or by import, sent to the queue in one step, and kept in their own file.

**Architecture:** The rules are pure value types beside `PlayQueue` and `SavedLists`: `Playlists`, `PlayQueue.addAll`, `LinkCommand`, `SavedPlaylists` and `PlaylistText`, all unit tested. `PlaylistStore` owns `playlists.json` and hands out a store only when writing is safe, so "playlists are off" means there is nothing to save through. `PlayerModel` joins them to the queue, links, titles and the save timer. The UI is a third column in `QueueView`, small shared menu views, and AppKit alerts and file panels.

**Tech Stack:** Swift 6, SwiftUI, AppKit (`NSAlert`, `NSOpenPanel`, `NSSavePanel`), Foundation, XCTest, XcodeGen.

**Spec:** `docs/superpowers/specs/2026-12-21-playlists-design.md` (approved 2026-12-22). It decides everything this plan does not state.

## Global Constraints

- macOS 14.0 deployment target, Swift 6 strict concurrency. No new package, process, socket or network entitlement.
- Work only in this worktree, on branch `playlists`. Do not push or switch branches.
- **TEST** means `xcodegen generate && xcodebuild -project YTPlayer.xcodeproj -scheme YTPlayerTests -destination 'platform=macOS,arch=arm64' -derivedDataPath build test`. It must end in `** TEST SUCCEEDED **`. Baseline at e922cba: 225 tests.
- **BUILD n** means `scripts/build-app.sh PRODUCT_BUNDLE_IDENTIFIER=pl.com.c1.ytplayer.dbg<n> YTP_URL_SCHEME=aiytplayer-dbg`. It must print `claims scheme: aiytplayer-dbg` and `update feed: none`. TEST does not compile the app, so every code task runs both. Never build without these two overrides.
- The built app is `build/Build/Products/Release/YTPlayer.app`. Stop a test copy by its process id only, never by name.
- Never touch `/Applications/YTPlayer.app`, or the real bundle id, scheme or container (`pl.com.c1.ytplayer`, `aiytplayer`). Never run `generate_keys` or touch signing keys.
- `YTPlayerTests` has no host app: it compiles only `Tests/` and the source files listed under it in `project.yml`. A new pure file is added at the end of that list and may use only listed files. `ListStore.swift`, `PlayerModel.swift` and the views are not listed.
- `lists.json` keeps its format and version 1. The log lines `store loaded …`, `store saved …`, `store none`, `store unreadable …`, `store save failed` and `store off` keep their exact form (`scripts/e2e-update.sh` reads them).
- `add?url=…` and `play?url=…` links, and single adds to the queue, behave exactly as today.
- Limits: 50 playlists, 100 videos in each, 50 characters in a name, 16 MiB for `playlists.json`, 1 KiB for a stored title and channel together, 1 MiB for an import file, 2,048 bytes for an import line.
- Links can only add. No link may remove, rename, reorder, delete or overwrite anything.
- Logs go through `Log.event` and hold counts, reasons and video ids. Never a playlist name, a title, a path or a file name.
- Show names and titles with `Text(verbatim:)`. They are untrusted.
- Comments: write code that needs none. At most one or two lines, for what the code cannot show. Minimum code, no unrequested features.
- Line ranges are as of e922cba. Earlier tasks move them, so find the symbol named next to the range.
- Not in this plan: `MARKETING_VERSION`, `plugin/skills/ai-youtube-player/SKILL.md`, `plugin/.claude-plugin/plugin.json`.
- Every commit message ends with the attribution line your session gives you.

## Review Focus

1. **A name that changes when cleaned again, or is huge in bytes.** `TitleLookup.clean` is not idempotent (a cut at 50 can leave a trailing space), and one character can carry 15,000 bytes of joiners. Two saved names could then match on reload and send the whole file to `limits`. A name must reload as it was saved. Tests: Task 1 (`testNameIsStable…`, `testNameBytes…`), Task 4 (`testNamesSurviveARoundTrip`).
2. **`add?playlist=%FF&url=ID`, or `add?playlist&url=ID`.** Foundation reports the value as nil. The link must be ignored, not read as a plain queue add. Test: Task 3 (`testUnreadableNameIsNeverAPlainAdd`).
3. **An import file saved by another editor:** CRLF, a byte-order mark, indented lines, links without `https://`. Swift treats `"\r\n"` as one `Character`, so splitting a `String` on `"\n"` finds one line. Test: Task 6 (`testCRLF…`).
4. **Exporting a playlist whose name is long in UTF-16.** 50 family emoji are 550 units, and APFS refuses a file name over 255. The suggested name must be usable. Test: Task 6 (`testFileName…`).
5. **Queue all or Play all that adds little or nothing.** Play all closes the panel, so "the queue is full" could never be seen, and a playlist that is already waiting would look like a dead button. Tests: Task 2 (`testNotice…`). Task 8 keeps the panel open when there is something to say, and a person checks it in Task 12.

## Settled builder's calls

- Create and rename ask through an `NSAlert` with a text field. The commands also run from the menu bar with no panel or window open, where a sheet has nothing to attach to.
- Three columns from 696 pt (3 × 224 + 2 × 12). Below that, the picker with three segments replaces side by side. Windows between 460 and 696 pt therefore go from two columns to the picker.
- The Playlists list shows whenever the lists area shows, also with no playlists yet.
- The open playlist lives in `PlayerModel`, because the title worker needs it. It stays open when the panel closes.
- Playlist saves share the queue's once-a-second timer, with their own unsaved flag.
- In "Queued N of M", M counts the videos that needed queueing. Videos already waiting are not in it.
- A paced play logs `link add playlist queued=… paced`, because today's paced `play?url=` logs `link add … paced`.
- Blank lines in an import file are separators and are not counted as skipped.

**Additions where the spec is silent:**
- A name is also cut to 2,048 bytes, on a character boundary.
- A stored name that cleans to nothing makes the file unreadable (`limits`). A version below 1 counts as `json`.
- All nameless links in one import file go into one playlist.
- The lists area also shows when playlists are off, so the reason can be read.

## File Structure

| File | Task | Responsibility |
| --- | --- | --- |
| `Sources/YTPlayer/Playlists.swift` (new) | 1 | `PlaylistName`, `Playlist`, `Playlists`: names, limits, rows |
| `Sources/YTPlayer/PlayQueue.swift` | 2 | `BulkAdd` and `addAll` |
| `Sources/YTPlayer/LinkCommand.swift` | 3 | The `playlist` parameter and refusal reasons |
| `Sources/YTPlayer/SavedPlaylists.swift` (new), `SavedLists.swift` | 4 | The file format and its checks; shared row code |
| `Sources/YTPlayer/AppFiles.swift` (new), `PlaylistStore.swift` (new), `ListStore.swift` | 5 | Bounded reads; the bad-file rule; saving |
| `Sources/YTPlayer/PlaylistText.swift` (new) | 6 | Export text, import parsing and applying, report text |
| `Sources/YTPlayer/PlayerModel.swift` | 3, 7–10 | Joins it all: links, queueing, saves, titles, edits |
| `Sources/YTPlayer/PlaylistsColumn.swift`, `PlaylistPrompts.swift` (new), `QueueView.swift` | 8 | The third list, notices, name and delete prompts |
| `Sources/YTPlayer/PlaylistMenus.swift` (new), `YTPlayerApp.swift` | 8–10 | Menu items |
| `Sources/YTPlayer/PlaylistFiles.swift` (new), `YTPlayer.entitlements` | 10 | Open and Save panels, alerts, the entitlement |
| `docs/adr/0013-…md` (new), `ADR.md`, ADR-0005, ADR-0006, `README.md`, `docs/development.md`, `IDEAS.md` | 11 | Records and docs |

---

### Task 1: Playlists and their rules

**Files:**
- Create: `Sources/YTPlayer/Playlists.swift`, `Tests/PlaylistsTests.swift`
- Modify: `project.yml` (end of the `YTPlayerTests` source list: `Sources/YTPlayer/Playlists.swift`)

**Interfaces:**
- Consumes (existing): `TitleLookup.clean(_ text: String, limit: Int) -> String?`, `VideoRequest(id:start:)`, `TitleState.receiving(_:)`, `HistoryItem(request:title:)` whose `id` is the video id.
- Produces:

```swift
struct PlaylistName: Equatable, Sendable {
    static let maxCharacters = 50
    static let maxBytes = 2048
    let text: String
    init?(_ raw: String)                              // nil when nothing visible is left
    var key: String                                   // text.lowercased()
    func matches(_ other: PlaylistName) -> Bool       // equal keys
    func numbered(_ n: Int) -> PlaylistName           // "<base> <n>", the base cut first so the whole fits both limits
}
typealias PlaylistRow = HistoryItem
struct Playlist: Identifiable, Equatable, Sendable {
    static let rowLimit = 100
    let id: Int                                       // in memory only; a rename keeps it
    fileprivate(set) var name: PlaylistName
    fileprivate(set) var rows: [PlaylistRow]
    var isFull: Bool
    var countText: String                             // "1 video", "12 videos"
    func contains(_ videoID: String) -> Bool
}
struct PlaylistAdd: Equatable { var added = 0; var skipped = 0; var full = 0 }
struct Playlists: Equatable {
    static let limit = 50
    private(set) var items: [Playlist]                // always in list order
    init()
    init?(restoring lists: [(name: PlaylistName, rows: [PlaylistRow])])   // nil when a limit is broken or two names match
    var isFull: Bool
    var rowCount: Int
    subscript(id: Playlist.ID) -> Playlist? { get }
    func named(_ name: PlaylistName) -> Playlist?
    mutating func create(_ name: PlaylistName) -> Playlist.ID?            // nil when the name is taken or 50 exist
    mutating func rename(_ id: Playlist.ID, to name: PlaylistName) -> Bool // false when another playlist has the name, or id is gone
    mutating func delete(_ id: Playlist.ID) -> Playlist?
    mutating func add(_ requests: [VideoRequest], to id: Playlist.ID) -> PlaylistAdd
    mutating func removeRow(_ videoID: String, from id: Playlist.ID) -> Bool
    mutating func moveRow(_ videoID: String, in id: Playlist.ID, toOffset offset: Int) -> Bool
    func title(for videoID: String) -> VideoTitle?                        // first found title in any playlist
    func needsTitle(_ videoID: String, in id: Playlist.ID?) -> Bool
    func nextLookup(in id: Playlist.ID?) -> PlaylistRow?                  // first pending row of that playlist, top-down
    mutating func resolve(_ videoID: String, as answer: TitleState)       // every playlist
}
```

Rules the signatures do not show:
- `PlaylistName` compares by exact text, not by key. A case-only rename must count as a change, or it is never saved.
- `init?(_:)` repeats the cleaning until it changes nothing:

```swift
var name = raw
while true {
    guard var next = TitleLookup.clean(name, limit: Self.maxCharacters) else { return nil }
    while next.utf8.count > Self.maxBytes { next.removeLast() }
    if next.unicodeScalars.elementsEqual(name.unicodeScalars) { break }
    name = next
}
text = name
```

- List order is `localizedStandardCompare` on the names, ties broken by `text <`. Keep `items` sorted after `create`, `rename` and `init?(restoring:)`.
- `add` handles each request in turn: an id already in the playlist counts as skipped (also when the playlist is full), otherwise a full playlist counts it as full, otherwise it is appended with a pending title.
- `init?(restoring:)` returns nil for more than 50 lists, more than 100 rows in one, or two names that match. In a list with a repeated video it keeps the first row.
- `moveRow` uses `onMove`'s meaning: the row goes before the row that was at `offset` before the move, and `rows.count` means the end. It returns false when nothing moves (its own offset, the one after it, an offset out of range, an unknown row or playlist).

- [ ] **Step 1: Write the failing tests** in `Tests/PlaylistsTests.swift`. Helpers: `request(_ n: Int, start: Int = 0)` as in `SavedListsTests`, and `name(_ s: String) -> PlaylistName` (force-unwrapped). Tests and their assertions:
  - `testNameIsCleanedAsATitle`: `name(" Hip\u{7}hop\u{202E}  old ").text == "Hip hop old"`; `name("🎧").text == "🎧"`; `PlaylistName("")`, `PlaylistName("  ")` and `PlaylistName("\u{200B}\u{200D}")` are nil.
  - `testNameIsCutAt50Characters`: 60 × `"a"` gives 50 characters.
  - `testNameIsStableWhenCleanedAgain`: for `String(repeating: "a", count: 49) + " bcd"` the text is 49 × `"a"` with no trailing space. For that name, for `"\u{94D}\u{94D}\u{1F3FD}\u{1160}\u{2028}\u{200C}\u{1F3FD}x"`, and for 2,000 random strings built from a pool of space, U+0300, U+200C, U+200D, U+0007, U+2028, U+00A0, U+3000, U+1160, U+1100, U+094D, U+0903, U+E000, `"a"`, `"ß"`, 👩, 🏽 and 🇵: `PlaylistName(n.text)?.text` has the same unicode scalars as `n.text`. Use a seeded generator so a failure repeats.
  - `testNameBytesAreCapped`: `"xy" + String(repeating: "\u{200C}", count: 5000)` gives text `"x"`, because the oversized character goes whole. `PlaylistName("x" + String(repeating: "\u{200C}", count: 5000))` is nil.
  - `testMatchingIgnoresCaseAndUnicodeForm`: `"Hip Hop Old School"` matches `"hip hop old school"`; `"Café"` matches `"CAFE\u{301}"`; `"Café"` does not match `"Cafe"`; `name("Jazz") != name("jazz")`.
  - `testNumberedCutsTheBaseFirst`: `name("Jazz").numbered(2).text == "Jazz 2"`; 50 × `"a"` numbered 10 is 47 × `"a"` + `" 10"`; 47 × `"a"` + `" bc"` numbered 2 is 47 × `"a"` + `" 2"` (no double space); each result is stable under `PlaylistName(_:)`.
  - `testCreateRefusesATakenNameAndTheLimit`: a second `"jazz"` after `"Jazz"` is nil. 50 creates succeed, `isFull` is true, the 51st is nil and `items.count == 50`.
  - `testListOrder`: creating `"b"`, `"Jazz 10"`, `"A"`, `"jazz 2"` lists as `["A", "b", "jazz 2", "Jazz 10"]`.
  - `testRename`: to a name another playlist has (other case) is false and changes nothing. A case-only change of its own name is true, shows the new text, and makes the value `!=` the old one. The id stays, the order follows the new name, and an unknown id is false.
  - `testDeleteReturnsThePlaylistOnce`.
  - `testAddSkipsRepeatsAndKeepsTheFirstStart`: adding `[1, 2, 1 at start 9]` gives `PlaylistAdd(added: 2, skipped: 1, full: 0)`, and row 1 keeps start 0.
  - `testAddStopsAt100`: with 99 rows, adding `[new, existing, new, new]` gives `(added: 1, skipped: 1, full: 2)`.
  - `testRemoveRow` and `testMoveRow`: from `[1, 2, 3, 4]`, row 1 to offset 3 gives `[2, 3, 1, 4]`; row 4 to offset 0 gives `[4, 1, 2, 3]`; row 2 to offset 4 gives `[1, 3, 4, 2]`; row 2 to offsets 1, 2, -1 and 5 returns false with no change.
  - `testTitles`: `resolve` fills the video in two playlists. `title(for:)` finds it. `nextLookup(in: nil)` is nil. `nextLookup(in: id)` is that playlist's first pending row. `needsTitle` is false for another playlist's id. An `.unavailable` row is not looked up.
  - `testRestoringRefusesBrokenLimits`: 51 lists, 101 rows, or `"Jazz"` with `"JAZZ"` are nil. 50 lists of 100 rows are not. A repeated video keeps the first row.
  - `testCountText`: 0, 1 and 2 give `"0 videos"`, `"1 video"`, `"2 videos"`.
- [ ] **Step 2: Run TEST.** Expected: a compile failure naming `PlaylistName`.
- [ ] **Step 3: Implement `Playlists.swift`** to the interface above.
- [ ] **Step 4: Run TEST and BUILD 21.** Expected: both succeed.
- [ ] **Step 5: Commit** `project.yml`, the source and the test: `Add playlists and their rules`.

---

### Task 2: Queueing many videos at once

**Files:**
- Modify: `Sources/YTPlayer/PlayQueue.swift` (after `add`, lines 41–51)
- Test: `Tests/PlayQueueTests.swift`

**Interfaces:**
- Consumes (existing): `PlayQueue.add(_:keeping:) -> (id: QueueItem.ID, dropped: QueueItem?)?`, `markPlayed(_:)`, `next(after:)`.
- Produces:

```swift
struct BulkAdd: Equatable {
    var ids: [QueueItem.ID] = []      // new rows, in order
    var skipped = 0                   // already waiting unplayed when the call began
    var full = 0                      // videos that needed a row and got none
    var dropped: [QueueItem] = []     // played rows dropped to make room
    var notice: String? { get }
}
extension PlayQueue {
    mutating func addAll(_ requests: [VideoRequest], keeping current: QueueItem.ID?, firstAlways: Bool = false) -> BulkAdd
}
```

- `addAll` appends in order through `add` and stops adding at the first video that does not fit. The rest count as `full`, except those already waiting, which count as `skipped`. Played rows do not count as waiting, the one on screen included.
- `firstAlways` (Play all) gives the first video a new row even if it already waits. When `ids` is empty in that case, not even the first video fitted.
- `notice`, in this order: `full > 0` gives `"Queued N of M: the queue is full."` with N = `ids.count` and M = `ids.count + full`. No ids and `skipped > 0` gives `"These videos are already waiting in the queue."`. Otherwise nil.

- [ ] **Step 1: Write the failing tests** in `PlayQueueTests`, using its `a`, `b` and `fill(_:_:)` plus generated ids:
  - `testAddAllAppendsInOrder`: `[a, b, c]` into an empty queue gives three ids, those requests, no skips, nil notice.
  - `testAddAllSkipsWaitingRowsButNotPlayedOnes`: with `[a, b]` queued and `a` played, `addAll([a, b, c], keeping: a's row)` gives `skipped == 1` and requests `[a, b, a, c]`.
  - `testAddAllSkipsTheSameVideoAtAnotherStart`: `a` waiting at start 0, and `a` at start 90 is skipped.
  - `testAddAllStopsWhenTheQueueIsFull`: 98 waiting rows, then 5 new videos, gives `ids.count == 2`, `full == 3`, the first two in order, and notice `"Queued 2 of 5: the queue is full."`.
  - `testAddAllCountsWaitingVideosAfterTheQueueFills`: 99 waiting rows including `x`, then `[p, q, x]`, gives one id, `full == 1`, `skipped == 1`.
  - `testAddAllDropsPlayedRowsFirstAndNeverTheCurrentOne`: 100 rows, the first three played, the first current. Adding 3 gives `ids.count == 2`, `full == 1`, `dropped` = the second and third rows, and the current row is still there.
  - `testFirstAlwaysPlaysThePlaylistBeforeOlderRows`: queue `[x, a]` waiting, `addAll([a, b, c], keeping: nil, firstAlways: true)` gives 3 ids and `skipped == 0`. After `markPlayed(ids[0])`, `next(after: ids[0])?.request == b`. After `b` and `c` are played too, `next(after: ids[2])?.request == x`.
  - `testFirstAlwaysWithNoRoom`: 100 waiting rows, 3 new videos: `ids` is empty, `full == 3`, the queue is unchanged, notice `"Queued 0 of 3: the queue is full."`.
  - `testNoticeWhenEverythingIsWaiting`: a second `addAll` of the same videos gives no ids and `"These videos are already waiting in the queue."`.
- [ ] **Step 2: Run TEST.** Expected: a compile failure naming `addAll`.
- [ ] **Step 3: Implement** `BulkAdd` and `addAll`.
- [ ] **Step 4: Run TEST and BUILD 22.** Expected: both succeed.
- [ ] **Step 5: Commit:** `Queue many videos at once, skipping those already waiting`.

---

### Task 3: The playlist parameter in links

The parser learns the new links. The app has no playlists yet, so it ignores them with `playlists-off` until Task 7.

**Files:**
- Modify: `Sources/YTPlayer/LinkCommand.swift` (3–47), `Sources/YTPlayer/YTPlayerApp.swift` (`application(_:open:)`, 41–43), `Sources/YTPlayer/PlayerModel.swift` (`init`, 88–90; `open(_:)`, 178–190)
- Test: `Tests/LinkCommandTests.swift`

**Interfaces:**
- Consumes (Task 1): `PlaylistName(_:)`, `Playlists.named(_:) -> Playlist?`, `Playlists.isFull`, `Playlist.rows`.
- Produces:

```swift
struct LinkCommand: Equatable {
    enum Refusal: String, Error {
        case unusable                                  // not one of our links, or no video: today's nil
        case playlistRepeated = "playlist-repeated", playlistName = "playlist-name", playlistNoVideo = "playlist-novideo"
        case playlistMixed = "playlist-mixed", playlistMissing = "playlist-missing", playlistEmpty = "playlist-empty"
        case playlistLimit = "playlist-limit", playlistsOff = "playlists-off"
        var logLine: String { get }                    // .unusable: "link ignored"; others: "link ignored reason=<rawValue>"
    }
    let action: Action
    let requests: [VideoRequest]
    let dropped: Int
    var playlist: PlaylistName? = nil
    static func parse(_ url: URL) -> Result<LinkCommand, Refusal>
    func refusal(in playlists: Playlists) -> Refusal?   // nil for a link with no playlist
}
// PlayerModel; logs its own line, nil when honoured
@discardableResult func open(_ command: LinkCommand) -> LinkCommand.Refusal?
```

Parser rules, after today's address checks (which still give `.unusable`). Only the exact name `playlist` counts, compared after percent-decoding, as `url` is. In this order:
1. No `playlist` item: as today. No valid video is `.unusable`.
2. More than one: `.playlistRepeated`.
3. The value is nil (a bare `playlist`, or invalid percent bytes) or `PlaylistName` refuses it: `.playlistName`.
4. `play` with any `url` item: `.playlistMixed`.
5. `add` with `url` items but no valid video: `.playlistNoVideo`.
6. Otherwise a command with the name, 0 to 20 requests, and today's `dropped`.

`refusal(in:)`: with requests, a missing playlist is `.playlistLimit` when 50 exist, else nil (it will be created). Without requests, a missing one is `.playlistMissing`, and `play` on an empty one is `.playlistEmpty`.

- [ ] **Step 1: Adapt the test helper.** Split `parse(_:)` (7–9) into `result(_ link: String) throws -> Result<LinkCommand, LinkCommand.Refusal>` and `parse(_ link: String) throws -> LinkCommand?`, which returns the success value or nil. Every existing assertion stays as it is.
- [ ] **Step 2: Write the failing tests.** `A` is `aqz-KE-bpKQ`, `B` is `jNQXAC9IVRw`.
  - `testPlaylistForms`: `add?playlist=Jazz&url=A&url=B` gives action add, `[a, b]`, name `Jazz`. `add?playlist=Jazz` and `play?playlist=Jazz` give no requests and the name. `add?url=A&playlist=Jazz` equals `add?playlist=Jazz&url=A`. `add?url=A` has a nil playlist.
  - `testRepeatedPlaylist`: `add?playlist=a&playlist=a&url=A` is `.playlistRepeated`.
  - `testUnreadableNameIsNeverAPlainAdd`: with `&url=A` appended, each of `playlist=`, `playlist`, `playlist=%FF`, `playlist=a%FFb`, `playlist=%20%20` and `playlist=%E2%80%8B` is `.playlistName`. The same without the `url`.
  - `testVideosThatAreNotVideos`: `add?playlist=N&url=x` and `add?playlist=N&url=` are `.playlistNoVideo`.
  - `testPlayWithBothIsMixed`: `play?playlist=N&url=A` and `play?playlist=N&url=x` are `.playlistMixed`.
  - `testNameEncoding`: `playlist=Stara%20szko%C5%82a` is `Stara szkoła`; `playlist=a+b` is `a+b`; `playlist=a%26url%3Dx&url=A` is `a&url=x` with `[a]`; 60 × `a` is cut to 50.
  - `testLimitsHoldWithAPlaylist`: 25 `url` values give 20 requests and `dropped == 5`. A link of 8,193 bytes is `.unusable`.
  - `testRefusalInPlaylists`: `add` with a video to a missing name is nil with 49 playlists and `.playlistLimit` with 50; to an existing name in another case it is nil with 50. `add?playlist=N` and `play?playlist=N` for a missing N are `.playlistMissing`. For an empty N, `play` is `.playlistEmpty` and `add` is nil. A plain `url` link is nil.
  - `testLogLines`: `.unusable` is `"link ignored"`; `.playlistsOff` is `"link ignored reason=playlists-off"`.
  - In `PlayPacingTests`, `testPlaylistPlayIsPaced`: the parsed `play?playlist=N` action becomes `.add` 4 s after the last play and stays `.play` at 5 s.
- [ ] **Step 3: Run TEST.** Expected: a compile failure naming `Refusal`.
- [ ] **Step 4: Implement the parser and `refusal(in:)`.** Update the type's doc comments to cover `playlist`.
- [ ] **Step 5: Adapt the callers.**
  - `application(_:open:)`: open on success, log `logLine` on failure.
  - `PlayerModel.open`: when `command.playlist != nil`, log `Refusal.playlistsOff.logLine` and return it. Otherwise today's behaviour, returning nil.
  - `init`: `-openURL` fails when the text is not a URL, parsing fails, or `open` returns a refusal. A refused link logs its `logLine` first. New text: `-openURL needs an add or play link with a YouTube video, or one that this run's playlists can honour.`
- [ ] **Step 6: Run TEST and BUILD 23.** Then run `build/Build/Products/Release/YTPlayer.app/Contents/MacOS/YTPlayer -url aqz-KE-bpKQ -openURL "aiytplayer-dbg://add?playlist=X&url=jNQXAC9IVRw" -smokeTest YES; echo $?`. Expected: `link ignored reason=playlists-off`, then `failed: -openURL needs …`, and `2`.
- [ ] **Step 7: Commit:** `Parse playlist links, ignored until the app has playlists`.

---

### Task 4: The playlists file format

**Files:**
- Create: `Sources/YTPlayer/SavedPlaylists.swift`, `Tests/SavedPlaylistsTests.swift`
- Modify: `Sources/YTPlayer/SavedLists.swift` (24–36, 61–70), `project.yml` (test list)

**Interfaces:**
- Consumes (Task 1): `Playlists`, `Playlists(restoring:)`, `PlaylistName`, `PlaylistRow(request:title:)`, `Playlist.rowLimit`. Existing: `SavedLists.Row(id:start:played:title:author:untitled:)`.
- Produces in `SavedLists`, no longer private or nested, with unchanged results for `lists.json`:
  - `static func row(_ request: VideoRequest, _ title: TitleState, played: Bool? = nil) -> Row`
  - `static func check(_ row: Row, maxTitleBytes: Int = TitleLookup.maxBytes) -> (request: VideoRequest, title: TitleState)?`
- Produces:

```swift
enum SavedPlaylists {
    static let version = 1
    static let maxBytes = 16 << 20
    static let maxTitleBytes = 1024
    struct List: Codable { var name: String; var rows: [SavedLists.Row] }
    struct File: Codable { var version: Int; var playlists: [List] }
    struct Restored: Equatable { var playlists: Playlists; var dropped: Int }
    enum Unreadable: String, Error { case json, version, limits }
    static func encode(_ playlists: Playlists) throws -> Data          // sorted keys, no `played`
    static func decode(_ data: Data) -> Result<Restored, Unreadable>
}
```

- The version is read before the rest. Above 1 is `.version`, whatever else the file holds. Below 1, a missing field or a wrong type is `.json`.
- `.limits`: more than 50 playlists, more than 100 rows in one (counted before bad rows are dropped), two names that match after cleaning, or a name that cleans to nothing.
- Rows go through `check` with `maxTitleBytes: 1024`. A row with a bad id and a repeated video are dropped and counted in `dropped`.
- A title and channel over 1,024 bytes of UTF-8 together are not written. The row is saved without a title and without `untitled`, so it is looked up again.

- [ ] **Step 1: Write the failing tests:**
  - `testRoundTrip`: two playlists with order, starts, found, unavailable and pending titles come back with the same names, requests and titles, `dropped == 0`. A failed title comes back pending. An empty playlist survives.
  - `testShape`: the top keys are `version` and `playlists`, a list's keys are `name` and `rows`, and no row has `played`.
  - `testNamesSurviveARoundTrip`: `"/quoted\" 🎧"`, a 50-character name, and `PlaylistName(String(repeating: "a", count: 49) + " bcd")!` come back scalar for scalar.
  - `testBadRowsAreDroppedAndCounted`: ids `""`, `"short"`, `" aqz-KE-bpKQ"`, one valid row, and the valid one repeated give one row and `dropped == 4`. A start of `-1` or `1_000_000_000` becomes 0.
  - `testNewerVersionWins`: `{"version":2}` and `{"version":2,"playlists":"x"}` are `.version`.
  - `testWrongStructureIsJSON`: `""`, `"[]"`, `{}`, `{"version":1}`, `{"version":0,"playlists":[]}`, a list without `rows`, and a string `start` are `.json`.
  - `testBrokenLimits`: 51 playlists; 101 rows, one of them invalid; `"Jazz"` and `"jazz "`; a name of `"\u{200B}"`. All are `.limits`. Exactly 50 playlists of 100 rows is a success.
  - `testStoredTitleLimit`: a title and channel of exactly 1,024 bytes survive; 1,025 come back pending, and the encoded row has no `title`, `author` or `untitled`. The same two sizes in a hand-written file decode as found and pending.
  - `testWorstCaseFileStaysUnderMaxBytes`: 50 playlists of 100 rows. The title is 200 × `"/"` + `"\u{300}\u{300}"` + 240 × `"\u{200C}"` and the channel 100 × `"\""`, together 1,024 bytes (assert it). The name of playlist `i` is two digits + 48 × `"/"` + 666 × `"\u{200C}"`, 2,048 bytes and stable (assert both). The start is 999,999,999. The encoded size is over 6,000,000 and under `maxBytes`, and it decodes with `dropped == 0`.
- [ ] **Step 2: Run TEST.** Expected: a compile failure naming `SavedPlaylists`.
- [ ] **Step 3: Implement,** sharing `row` and `check` with `SavedLists`. All `SavedListsTests` must pass unedited.
- [ ] **Step 4: Run TEST and BUILD 24.** Expected: both succeed.
- [ ] **Step 5: Commit:** `Add the playlists file format`.

---

### Task 5: Reading and keeping the playlists file

**Files:**
- Create: `Sources/YTPlayer/AppFiles.swift`, `Sources/YTPlayer/PlaylistStore.swift`, `Tests/PlaylistStoreTests.swift`
- Modify: `Sources/YTPlayer/ListStore.swift` (7–37), `project.yml` (test list: both new files)

**Interfaces:**
- Consumes (Task 4): `SavedPlaylists.encode(_:)`, `decode(_:)`, `maxBytes`, `Unreadable`. Task 1: `Playlists.items`, `rowCount`.
- Produces:

```swift
enum AppFiles {
    enum ReadFailure: String, Error { case read, size }
    static func url(fileName: String) -> URL?          // the folder ListStore uses today
    /// nil when there is no file.
    static func read(_ url: URL, maxBytes: Int) throws(ReadFailure) -> Data?
}
enum PlaylistsOff: Equatable { case newer, unreadable, smoke }
struct PlaylistStore {
    enum Opened { case ready(PlaylistStore, Playlists, keptAs: String?), off(PlaylistsOff) }
    static func open(_ url: URL, now: Date = .now) -> Opened
    func save(_ playlists: Playlists) -> Bool          // false when nothing was written
}
```

- `AppFiles.read` takes over `ListStore.load`'s reading: only a regular file, never a symlink, and at most one byte past the cap. `ListStore` then uses `AppFiles` and keeps its behaviour and log lines.
- `PlaylistStore`'s initialiser is private, so a store exists only after `open` returned `.ready`. No code path can then save over a file that is being kept.

| File found | Action | Result | Log |
| --- | --- | --- | --- |
| None | – | ready, empty | `playlists none` |
| Good | – | ready | `playlists loaded count=… rows=… dropped=…` |
| `json`, `limits` or `size` | rename aside | ready, empty, `keptAs` = new file name | `playlists unreadable reason=… kept=yes` |
| The same, rename fails | left as it is | off, `.unreadable` | `playlists unreadable reason=… kept=no` |
| `version` | left as it is | off, `.newer` | `playlists unreadable reason=version kept=no` |
| `read` | left as it is | off, `.unreadable` | `playlists unreadable reason=read kept=no` |

- The kept name is `<file name without .json>-unreadable-<yyyyMMdd-HHmmss in UTC>.json` in the same folder, for example `playlists-unreadable-20261222-101500.json`. Use `FileManager.moveItem`, which refuses to replace an existing file.
- `save` makes the folder if needed, writes atomically and logs `playlists saved count=… rows=…` or `playlists save failed`.

- [ ] **Step 1: Write the failing tests,** each in its own temporary folder that is removed afterwards, with a fixed `now` (2026-12-22 10:15:00 UTC):
  - `testMissingFileStartsEmptyAndSaves`: `.ready`, no items, `keptAs` nil. After `save`, a second `open` returns the same names and rows. The folder did not exist before the save.
  - `testUnreadableFilesAreKeptAside`: for `"not json"`, a file with 51 playlists, and `maxBytes + 1` bytes: `.ready`, `keptAs == "playlists-unreadable-20261222-101500.json"`, that file has the original bytes, and `playlists.json` is gone. After a `save`, the kept copy still has its bytes.
  - `testRenameFailureTurnsPlaylistsOff`: the kept name already exists. `.off(.unreadable)`, and both files have their original bytes.
  - `testNewerVersionIsLeftUntouched`: `{"version":2,"x":1}` gives `.off(.newer)`, the same bytes, and only that file in the folder.
  - `testReadErrorsLeaveTheFileAlone`: a folder at that path, a symlink to a good file, and a file with mode 000 each give `.off(.unreadable)`. The entry is still there, and the mode-000 file has its bytes once readable again.
  - `testFailedSaveReturnsFalse`: a regular file stands where the folder should be.
- [ ] **Step 2: Run TEST.** Expected: a compile failure naming `PlaylistStore`.
- [ ] **Step 3: Implement** both files and move `ListStore` onto `AppFiles`.
- [ ] **Step 4: Run TEST and BUILD 25.** Check that `ListStore`'s log lines survived: `git diff e922cba -- Sources/YTPlayer/ListStore.swift | grep '^[-+].*Log.event'` shows no changed text.
- [ ] **Step 5: Commit:** `Keep playlists in their own file, and never overwrite an unread one`.

---

### Task 6: Export and import text

**Files:**
- Create: `Sources/YTPlayer/PlaylistText.swift`, `Tests/PlaylistTextTests.swift`
- Modify: `project.yml` (test list)

**Interfaces:**
- Consumes (Task 1): `PlaylistName(_:)`, `.numbered(_:)`, `Playlists.create`, `.add`, `.named`, `.isFull`, `Playlist.name`, `.rows`. Existing: `YouTubeURL.parseURL(_:) -> VideoRequest?`.
- Produces:

```swift
enum PlaylistText {
    static let maxBytes = 1 << 20
    static let maxLineBytes = 2048
    static let allFileName = "AI YouTube Player playlists.txt"
    enum Refusal: String, Error { case size, encoding, read; var message: String { get } }
    struct Section: Equatable { var name: PlaylistName; var requests: [VideoRequest] }
    struct Parsed: Equatable { var sections: [Section]; var linesSkipped: Int }
    static func export(_ playlists: [Playlist]) -> String
    static func fileName(for name: PlaylistName) -> String
    /// `fileName` names the playlist for links outside any named one.
    static func parse(_ data: Data, fileName: String) -> Result<Parsed, Refusal>
}
struct ImportReport: Equatable {
    var playlists = 0, rows = 0, renamed = 0, linesSkipped = 0, rowsSkipped = 0, overLimit = 0
    var title: String { get }
    var details: String { get }
}
extension Playlists { mutating func importing(_ parsed: PlaylistText.Parsed) -> ImportReport }
```

**Export.** Each playlist is `# <name>`, then a line per row: `https://www.youtube.com/watch?v=<id>`, plus `&t=<start>` when the start is not 0. One blank line between playlists, LF, a final newline, no byte-order mark.

**File name.** `/` and `:` become `-`, and so does a leading `.`. Then whole characters are cut from the end until `decomposedStringWithCanonicalMapping.utf16.count` is at most 200. Then `.txt` is added.

**Import:**
- Over 1 MiB is `.size`. Bytes that are not UTF-8 are `.encoding`. A leading EF BB BF is skipped.
- Split on the byte 0x0A and drop one trailing 0x0D. Do not split a `String` on `"\n"`.
- A blank line is ignored and not counted.
- A line whose first non-space unicode scalar is `#` starts a section named by the rest of the line. Only that one `#` is removed.
- Any other line over 2,048 bytes, or that `parseURL` refuses, counts in `linesSkipped`.
- Links before the first name line, or after a name line that cleans to nothing, go into one section named after `fileName` without its extension, or `Imported` when that cleans to nothing. It exists only if there is such a link, at the place of the first one.
- `importing` always creates new playlists. A taken name (in the app or earlier in the file) takes the first free number from 2 and counts as renamed. Repeats and videos past 100 count in `rowsSkipped`. Sections past the 50 limit count in `overLimit` only.

**Messages:**
- `Refusal.message`: `The file is larger than 1 MB.`, `The file is not UTF-8 text.`, `The file could not be read.`
- `title`: `No playlists were imported`, `Imported 1 playlist` or `Imported N playlists`.
- `details` is one line per item, in this order. The first always shows, the others only when not 0:
  `Videos: N`, `Renamed because the name was taken: N`, `Lines skipped: N`, `Videos skipped (repeated, or over 100 in a playlist): N`, `Playlists not created (the limit is 50): N`.

- [ ] **Step 1: Write the failing tests:**
  - `testExportLayout`: playlists `DJ sets` (`M7lc1UVf-VE`) and `Hip hop old school` (`aqz-KE-bpKQ`, `jNQXAC9IVRw` at 90) export exactly as `"# DJ sets\nhttps://www.youtube.com/watch?v=M7lc1UVf-VE\n\n# Hip hop old school\nhttps://www.youtube.com/watch?v=aqz-KE-bpKQ\nhttps://www.youtube.com/watch?v=jNQXAC9IVRw&t=90\n"`. An empty playlist is `"# Empty\n"`.
  - `testRoundTrip`: for one playlist and for all of several (one empty, one named `# odd`, one with starts), exporting and importing into an empty `Playlists` gives the same names and requests, with `renamed`, `linesSkipped` and `rowsSkipped` all 0.
  - `testCRLFByteOrderMarkAndIndentation`: a file with the byte-order mark, CRLF line ends, `"  # Jazz"`, `"\thttps://youtu.be/aqz-KE-bpKQ "` and `"youtu.be/jNQXAC9IVRw"` gives one section `Jazz` with both videos and no skipped lines.
  - `testOnlyVisibleLinksCount`: `aqz-KE-bpKQ`, `hello world`, `https://vimeo.com/1` and a YouTube link padded past 2,048 bytes are 4 skipped lines and no video.
  - `testLinksOutsideANamedPlaylist`: link A, `# Jazz`, link B, `#  `, link C with file name `my mix.txt` gives sections `my mix` with `[A, C]`, then `Jazz` with `[B]`. File name `"\u{200B}.txt"` gives `Imported`. A file of junk only gives no section.
  - `testTakenNamesAreNumbered`: with `Jazz` and `jazz 2` in the app, a file with `# JAZZ` twice adds `JAZZ 3` and `JAZZ 4`, `renamed == 2`, and the two existing playlists are unchanged. A 50-character taken name gives a 50-character name ending in `" 2"`.
  - `testLimits`: 102 distinct links and one repeat in a playlist give 100 rows and `rowsSkipped == 3`. With 49 playlists, a file of 3 creates 1 and gives `overLimit == 2`.
  - `testRefusedFiles`: `maxBytes + 1` bytes is `.size`, exactly `maxBytes` of `"\n"` is accepted, and bytes `23 20 FF` are `.encoding`.
  - `testFileName`: `AC/DC: live` gives `AC-DC- live.txt`; `..hidden` gives `-.hidden.txt`; a name of 50 × `👨‍👩‍👧‍👦` gives a non-empty base of at most 200 UTF-16 units that a test can write in a temporary folder.
  - `testReportText`: the titles for 0, 1 and 2, and `details` for all counts set and for only `rows` set.
- [ ] **Step 2: Run TEST.** Expected: a compile failure naming `PlaylistText`.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run TEST and BUILD 26.** Expected: both succeed.
- [ ] **Step 5: Commit:** `Add the playlist export and import text format`.

---

### Task 7: Playlists in the running app, driven by links

No UI yet. After this task links fill, queue and play playlists, and they survive a restart.

**Files:**
- Modify: `Sources/YTPlayer/PlayerModel.swift` (state 24–50, `init` 52–92, saving 94–112, `enqueue` 165–176, `open` 178–190, `start` to `resolve` 238–259)

**Interfaces:**
- Consumes:
  - Task 1: `Playlists.named(_:)`, `create(_:)`, `add(_:to:) -> PlaylistAdd`, `title(for:)`, `resolve(_:as:)`, `items`, subscript by id.
  - Task 2: `PlayQueue.addAll(_:keeping:firstAlways:) -> BulkAdd` (`ids`, `skipped`, `full`, `dropped`). Empty `ids` with `firstAlways` means no room at all.
  - Task 3: `LinkCommand.playlist: PlaylistName?`, `refusal(in:) -> Refusal?`, `Refusal.logLine`, `Refusal.playlistsOff`. `open` returns the refusal.
  - Task 5: `AppFiles.url(fileName:)`, `PlaylistStore.open(_:) -> .ready(store, playlists, keptAs:) | .off(PlaylistsOff)`, `save(_:) -> Bool`.
- Produces on `PlayerModel`:
  - `private(set) var playlists: Playlists`
  - `private(set) var playlistsOff: PlaylistsOff?` (nil when playlists work)
  - `private(set) var keptPlaylistsFile: String?` (the kept file's name; Task 8 shows it)
  - `private func send(_ playlist: Playlist, play: Bool) -> BulkAdd`, used by links here and by the buttons in Task 8
  - `private func rowsChanged(adding ids: [String])`, taking several ids in place of one

Behaviour:
- **Load.** A normal launch opens `playlists.json`, a smoke run with `-store <name>` opens `smoke-<name>-playlists.json`, both right after the lists and before `-url` starts. A smoke run without `-store` logs `playlists off` after `store off` and is `.smoke`. No container folder is `.unreadable`. Restoring must not mark anything unsaved.
- **Save.** `playlists` changes set their own unsaved flag and use the existing one-second task. `saveNow()` writes only the file or files that changed. A queue or History change never writes playlists, and the reverse. With playlists off there is no store and nothing is written.
- **`send(_:play:)`:**
  1. Call `addAll` with the playlist's requests, `keeping: currentItem` and `firstAlways: play`.
  2. Log `queue drop id=…` for each dropped row, as `enqueue` does, then `playlist queue added=… skipped=… full=…` (`playlist play …` for play).
  3. Copy known titles for the new rows, and let the title worker run once.
  4. For play, start the first video from its new row as `playQueued` does, with `queue play id=… reason=playlist`. With no new row, call `play(first)` directly.
- **`open(_:)` with a playlist.** In this order:
  1. Playlists off: refuse with `.playlistsOff`.
  2. `refusal(in: playlists)`: refuse with it. The pacing clock is untouched.
  3. With requests: create the playlist if missing (log `playlist create count=…`) and add, as one change to `playlists`. Log `link add playlist added=… skipped=… dropped=…`, where dropped is the link's own `dropped` plus those that found the playlist full. When it was created, call `saveNow()` afterwards.
  4. Without requests: `PlayPacing` with the shared `lastPlayLink`. An honoured play sets it. Then `send`, and log `link play playlist queued=…` or `link add playlist queued=…`, with ` paced` appended when a play became an add. `queued` is `ids.count`.
- **Titles.** `knownTitle` also asks `playlists`, and `resolve` also fills them. Lookups still come only from History and the queue in this task. At the end of `init`, copy known titles into pending queue and History rows before the first lookup, so a title only a playlist knows costs no request.

- [ ] **Step 1: Implement** the behaviour above. Update the doc comment on `init` for `-store`.
- [ ] **Step 2: Run TEST and BUILD 27.** Expected: both succeed.
- [ ] **Step 3: Start the offline player source** in the session's scratch folder. `python3 -I` runs the server from this worktree. Note its process id and stop it when done.

```sh
ffmpeg -f lavfi -i "sine=frequency=1100:sample_rate=44100:duration=8" -c:a aac -b:a 128k -movflags +dash+global_sidx+skip_trailer -frag_duration 10000000 tone8.m4a
python3 -I scripts/range-server.py --file tone8.m4a --port 8765 &
app=build/Build/Products/Release/YTPlayer.app/Contents/MacOS/YTPlayer
smoke() { "$app" -url "https://youtu.be/aqz-KE-bpKQ" -player music -musicSource "http://127.0.0.1:8765/tone8.m4a?dur=8" -smokeTest YES "$@"; echo "exit $?"; }
```

- [ ] **Step 4: Check the round trip:**

| Run | Expected lines, in this order | Exit |
| --- | --- | --- |
| `smoke -store pl-a -openURL "aiytplayer-dbg://add?playlist=Smoke&url=jNQXAC9IVRw"` | `playlists none`, `playlist create count=1`, `link add playlist added=1 skipped=0 dropped=0`, `playlists saved count=1 rows=1`, `smoke ok` | 0 |
| `smoke -store pl-a -openURL "aiytplayer-dbg://add?playlist=smoke"` | `playlists loaded count=1 rows=1 dropped=0`, `playlist queue added=1 skipped=0 full=0`, `link add playlist queued=1`, `smoke waits for the queue`, `queue play id=jNQXAC9IVRw reason=ended`, `smoke ok`; no `playlists saved` | 0 |
| `smoke -store pl-a -openURL "aiytplayer-dbg://play?playlist=SMOKE"` | `playlist play added=1 skipped=0 full=0`, `queue play id=jNQXAC9IVRw reason=playlist`, `link play playlist queued=1`, `smoke ok` | 0 |
| `smoke -store pl-a -openURL "aiytplayer-dbg://add?playlist=Nope"` | `link ignored reason=playlist-missing`, `failed: -openURL needs …` | 2 |
| `smoke -openURL "aiytplayer-dbg://add?playlist=Smoke&url=jNQXAC9IVRw"` | `store off`, `playlists off`, `link ignored reason=playlists-off` | 2 |
| `smoke -openURL "aiytplayer-dbg://add?url=jNQXAC9IVRw"` | `link add queued=1 dropped=0`, `queue play id=jNQXAC9IVRw reason=ended`, `smoke ok` | 0 |

- [ ] **Step 5: Check that the names stay out of the log.** Save the output of the runs to one file; `grep -ci 'nope\|playlist=smoke\|name=' <file>` prints `0`.
- [ ] **Step 6: Commit:** `Fill, queue and play playlists through links`.

---

### Task 8: The Playlists list

**Files:**
- Create: `Sources/YTPlayer/PlaylistsColumn.swift`, `Sources/YTPlayer/PlaylistPrompts.swift`, `Sources/YTPlayer/PlaylistMenus.swift`
- Modify: `Sources/YTPlayer/QueueView.swift` (all), `Sources/YTPlayer/PlayerModel.swift`, `Sources/YTPlayer/YTPlayerApp.swift` (83–86)

**Interfaces:**
- Consumes:
  - Task 1: `Playlists` (`items`, `isFull`, `named`, `create`, `rename`, `delete`, `removeRow`, `moveRow(_:in:toOffset:)`, `nextLookup(in:)`, `needsTitle(_:in:)`), `Playlist` (`id`, `name.text`, `rows`, `countText`), `PlaylistName(_:)`.
  - Task 2: `BulkAdd.notice`.
  - Task 7: `playlists`, `playlistsOff`, `keptPlaylistsFile`, `send(_:play:)`, `saveNow()`, `rowsChanged(adding:)`.
- Produces on `PlayerModel`:

```swift
var openPlaylist: Playlist.ID?                       // the playlist open in the panel
private(set) var notice: String?                     // one line under the URL field
func clearNotice()
func dismissKeptPlaylistsFile()
func queuePlaylist(_ id: Playlist.ID)
func playPlaylist(_ id: Playlist.ID)
@discardableResult func createPlaylist(_ name: PlaylistName) -> Playlist.ID?
@discardableResult func renamePlaylist(_ id: Playlist.ID, to name: PlaylistName) -> Bool
func deletePlaylist(_ id: Playlist.ID)
func removeFromPlaylist(_ videoID: String, _ id: Playlist.ID)
func movePlaylistRow(_ videoID: String, in id: Playlist.ID, toOffset: Int)
```

- Produces in `PlaylistPrompts.swift`, as `extension PlayerModel`: `func askForNewPlaylist()`, `func askToRename(_ playlist: Playlist)`, `func askToDelete(_ playlist: Playlist)`.
- Produces in `PlaylistMenus.swift`: `struct NewPlaylistItem: View { let model: PlayerModel; var action: (() -> Void)? = nil }`. It is the "New Playlist…" button, and `action` defaults to `askForNewPlaylist`. It is its own view so SwiftUI tracks its reads in menus, as `CheckForUpdatesItem` does.

Model behaviour:
- `createPlaylist`, `renamePlaylist` and `deletePlaylist` log `playlist create count=…`, `playlist rename`, `playlist delete rows=…` and call `saveNow()`. Remove and move log `playlist remove` and `playlist move` and use the timer. Delete and remove also call `dropUnneededLookup()`. Nothing is logged when nothing changed.
- Deleting the open playlist sets `openPlaylist` to nil.
- The title worker looks at History, then the queue, then the open playlist. Setting `openPlaylist` first copies known titles into its pending rows, then lets the worker run. `dropUnneededLookup` keeps a lookup that the open playlist still needs.
- `queuePlaylist` sets `notice` to the result's notice, or to `This playlist is empty.` for an empty one. `playPlaylist` does the same. When it has a notice after starting the video, it also sets `panelOpen = true`, because starting a video closes the panel. Links never set a notice or open the panel.
- `notice` is cleared when the panel closes (`panelOpen` becomes false), when the URL text changes, and before each Queue all or Play all.

View:
- `ListChoice` gains `playlists`. `twoColumnMinWidth` becomes `columnsMinWidth: CGFloat = 696`, with its comment updated. From that width: Queue, History and Playlists side by side. Below it: the picker with segments `Queue`, `History`, `Playlists`.
- `hasRows` is also true when a playlist exists, or when `playlistsOff` is `.newer` or `.unreadable`.
- `showNonEmptyList` runs for all three lists: when the shown one has just run empty, move to the first non-empty one in the order Queue, History, Playlists.
- The caption line under the URL field shows `parseError ?? model.notice ?? error ?? " "`.
- While `keptPlaylistsFile` is set, a line below it reads `The playlists file could not be read. It was kept as <file name>.` with a `Dismiss` button that calls `dismissKeptPlaylistsFile()`. It shows with no lists too.
- **Playlists column, list:** the header has a `New Playlist…` button. Each row is a button with the name and `countText`. Clicking it opens the playlist. Its context menu has `Rename…` and `Delete…`. With no playlists the list says `No playlists yet.`
- **Playlists column, open playlist:** a back button (`chevron.backward`, accessibility label `All Playlists`), the name, and buttons `Queue all` and `Play all`. Rows are `ListRow`s that play with `model.play(row.request)` and have an × with accessibility label `Remove from Playlist`. An empty one says `No videos yet.`
- `ListRow` takes the remove button's label as a parameter. Queue rows keep `Remove from Queue`.
- **Reordering:** a `List` with `.listStyle(.plain)` and `.onMove`, and a handle (`line.3.horizontal`) before each row's button, because a button takes the mouse-down that starts a drag. Whether the drag works can only be seen by a person. If `List` does not fit, use another technique that calls `movePlaylistRow` with the same offset meaning.
- **Playlists off:** the column shows only `Your playlists were saved by a newer version of the app. Update the app to use them.` for `.newer`, or `Your playlists could not be read. The file was left as it is.` for `.unreadable`.
- `NewPlaylistItem` is disabled when playlists are off or 50 exist. Its title is `New Playlist…`, or `New Playlist… (the limit is 50)` at the limit. File menu: after `Open URL…`.

Prompts (`NSAlert`, after `NSApp.activate()`, with the text field as first responder):
- New: title `New Playlist`, buttons `Create` and `Cancel`. Rename: title `Rename Playlist`, field filled with the current name, buttons `Rename` and `Cancel`.
- A refused entry asks again with the typed text kept and the reason as the informative text: `Enter a name with at least one visible character.` or `You already have a playlist named “<existing name>”.`
- Delete: `Delete “<name>”?`, informative text `The playlist and its <countText> will be deleted. This cannot be undone.`, buttons `Delete` (destructive) and `Cancel`. Return must not delete.
- Links can change playlists while an alert is open, so re-check by id and name when it closes. The model methods already refuse a missing id.

- [ ] **Step 1: Implement the model part,** then the prompts and views.
- [ ] **Step 2: Run TEST and BUILD 28.** Expected: both succeed.
- [ ] **Step 3: Check that the panel renders** in a normal background run. A smoke run never shows this view.

```sh
app="$PWD/build/Build/Products/Release/YTPlayer.app"; log=<scratch>/t8.log
open -g -n -a "$app" --stdout "$log" --stderr "$log" --args -watchClipboard NO
sleep 3; open -g -a "$app" 'aiytplayer-dbg://add?playlist=Panel%20check&url=aqz-KE-bpKQ'
sleep 3; pgrep -f "$app/Contents/MacOS/YTPlayer"; cat "$log"
```

  Expected: one process id, `playlists none`, `link add playlist added=1 skipped=0 dropped=0`, `playlists saved count=1 rows=1`, and no `title id=…` line, because no playlist is open. Stop that process id with `kill -TERM`.
- [ ] **Step 4: Commit:** `Show playlists beside the queue and History`.

---

### Task 9: Add to Playlist

**Files:**
- Modify: `Sources/YTPlayer/PlaylistMenus.swift`, `Sources/YTPlayer/PlaylistPrompts.swift`, `Sources/YTPlayer/PlayerModel.swift`, `Sources/YTPlayer/QueueView.swift` (queue and History rows), `Sources/YTPlayer/YTPlayerApp.swift` (File menu, `MenuBarExtra`)

**Interfaces:**
- Consumes:
  - Task 1: `Playlists.items`, `isFull`, `add(_:to:) -> PlaylistAdd`, `Playlist.contains(_:)`, `isFull`, `name.text`.
  - Task 7: `rowsChanged(adding ids: [String])`, `playlistsOff`.
  - Task 8: `NewPlaylistItem(model:action:)`, `askForNewPlaylist()`, `createPlaylist(_:)`.
- Produces:
  - `PlayerModel.playingRequest: VideoRequest?` (nil when nothing plays)
  - `PlayerModel.addToPlaylist(_ request: VideoRequest, _ id: Playlist.ID)`. It logs `playlist add added=… skipped=… full=…` and copies a known title.
  - `createPlaylist(_ name: PlaylistName, adding request: VideoRequest? = nil)` and `askForNewPlaylist(adding request: VideoRequest? = nil)`. Creating and adding are one change to `playlists`, so one save holds both.
  - `struct AddToPlaylistMenu: View { let model: PlayerModel; let title: String; let request: VideoRequest? }`

Menu content:
- The playlists in list order. One that holds the video shows a checkmark, and choosing it changes nothing. One that is full and does not hold it is disabled.
- Then a divider and `NewPlaylistItem`, which creates a playlist holding the video.
- The whole menu is disabled when `request` is nil or playlists are off.

Places:
- Context menu of queue rows and History rows: title `Add to Playlist`.
- File menu after New Playlist…, and the menu-bar icon's menu after Open URL…: title `Add Playing Video to Playlist`, with `model.playingRequest`.

- [ ] **Step 1: Implement.** The checkmark can be a `Toggle` whose binding reads `contains` and whose setter calls `addToPlaylist`. Adding a video already there is a skip.
- [ ] **Step 2: Run TEST and BUILD 29.** Expected: both succeed.
- [ ] **Step 3: Check a start.** Run `build/Build/Products/Release/YTPlayer.app/Contents/MacOS/YTPlayer -url aqz-KE-bpKQ -smokeTest YES; echo $?`. Expected: ends in `smoke ok` and `0`.
- [ ] **Step 4: Commit:** `Add videos to playlists from the lists and the menus`.

---

### Task 10: Export and import through file panels

**Files:**
- Create: `Sources/YTPlayer/PlaylistFiles.swift`
- Modify: `Sources/YTPlayer/YTPlayer.entitlements`, `Sources/YTPlayer/PlaylistMenus.swift`, `Sources/YTPlayer/PlaylistsColumn.swift` (playlist context menu), `Sources/YTPlayer/PlayerModel.swift`, `Sources/YTPlayer/YTPlayerApp.swift` (File menu)

**Interfaces:**
- Consumes:
  - Task 1: `Playlists.items`, `rowCount`, `Playlist.name`, `.rows`.
  - Task 5: `AppFiles.read(_:maxBytes:) throws(ReadFailure) -> Data?` (failures `.read` and `.size`; nil means no file).
  - Task 6: `PlaylistText.export(_:)`, `fileName(for:)`, `allFileName`, `maxBytes`, `parse(_:fileName:)`, `Refusal` (`size`, `encoding`, `read`, `message`), `Playlists.importing(_:) -> ImportReport` (`playlists`, `rows`, `renamed`, `linesSkipped`, `rowsSkipped`, `overLimit`, `title`, `details`).
  - Task 7: `saveNow()`, `playlistsOff`.
- Produces:
  - `PlayerModel.importPlaylists(_ parsed: PlaylistText.Parsed) -> ImportReport`: one change to `playlists`, then `saveNow()`, then the log line `import playlists=… rows=… renamed=… lines-skipped=… rows-skipped=… over-limit=…`
  - In `PlaylistFiles.swift`, as `extension PlayerModel`: `func askToImport()`, `func askToExport(_ playlists: [Playlist], fileName: String)`

- [ ] **Step 1: Add the entitlement** `com.apple.security.files.user-selected.read-write` = `<true/>`, after `network.client`. No other entitlement changes.
- [ ] **Step 2: Implement the panels.** Call `NSApp.activate()` first, and allow only plain text (`UTType.plainText`).
  - Import: an `NSOpenPanel` for one file. Read it with `AppFiles.read(url, maxBytes: PlaylistText.maxBytes)`; a nil result counts as `.read`. Parse the whole file, then apply. A refusal changes nothing, logs `import refused reason=size|encoding|read` and shows an alert `The file could not be imported` with `Refusal.message`. Otherwise an alert shows the report's `title` and `details`.
  - Export: an `NSSavePanel` with the suggested name. Write UTF-8 atomically. Log `export playlists=… rows=…`, or `export failed` with the alert `The playlists could not be exported` and `The file could not be written.` Export the playlists as they are when the panel closes.
  - Cancelling a panel does and logs nothing.
- [ ] **Step 3: Add the menu items.** File menu, after Add Playing Video to Playlist: a divider, `Import Playlists…`, a submenu `Export Playlist` with one item per playlist, and `Export All Playlists…` (file name `PlaylistText.allFileName`). The playlist's context menu gets `Export…` between Rename… and Delete…. Import is disabled when playlists are off. The two exports are disabled when there are no playlists.
- [ ] **Step 4: Run TEST and BUILD 30.** Then run `codesign -d --entitlements - --xml build/Build/Products/Release/YTPlayer.app 2>/dev/null | plutil -p -`. Expected: the entitlements of e922cba plus `"com.apple.security.files.user-selected.read-write" => true` (macOS may print `1`).
- [ ] **Step 5: Check that `release.sh check` follows the file:**

```sh
key=$(head -c 32 /dev/urandom | base64); pub=$(printf '%s\n' "$key" | xcrun swift scripts/ed25519.swift public-key)
scripts/release.sh package YTP_URL_SCHEME=aiytplayer-dbg PRODUCT_BUNDLE_IDENTIFIER=pl.com.c1.ytplayer.dbg30 YTP_FEED_URL= "YTP_ED_PUBLIC_KEY=$pub" && scripts/release.sh sign --adhoc
```

  Expected: it ends with `dist/YTPlayer-1.2.zip` and exit 0, with no `entitlements differ` line and no change to `release.sh`. The key is a throwaway: do not print or keep it.
- [ ] **Step 6: Commit:** `Export and import playlists as text files`.

---

### Task 11: Records and docs

**Files:**
- Create: `docs/adr/0013-playlists-kept-in-the-app-filled-by-add-only-links.md`
- Modify: `ADR.md`, `docs/adr/0005-…md`, `docs/adr/0006-…md`, `README.md`, `docs/development.md`, `IDEAS.md`

Write in the files' existing tone. Check every statement against the code on this branch, not against this plan.

- [ ] **Step 1: ADR-0013.** Header `# ADR-0013 — Playlists kept in the app, filled by add-only links`, `Date: 2026-12-22`, `Status: proposed` (as the other recent records), then Context, Decision, Consequences. It must cover:
  - the sibling file `playlists.json`, and why not version 2 of `lists.json` (every shipped build refuses version 2 and overwrites the file);
  - the bad-file rule that differs from ADR-0006, and why: a hand-built list is worth keeping a copy of;
  - the `playlist` parameter as a public contract: the three forms, and that an unclear link is ignored whole;
  - links can only add, and nothing reads playlists back; the rejected channels (files in a chosen folder, AppleScript, a local HTTP server, reading the container);
  - up to 100 videos queued by one link through a playlist, past ADR-0005's 20, and why;
  - the 50-playlist limit, and what a hostile sender can do up to it;
  - the name rule, with the repeated cleaning and the 2,048-byte cap;
  - what an app before 1.3 does: `add?playlist=N&url=…` queues the videos, the other two are ignored;
  - the `com.apple.security.files.user-selected.read-write` entitlement, used only through the Open and Save panels;
  - how to remove it all.
- [ ] **Step 2: Index and corrections.** Add the ADR-0013 row to `ADR.md`, newest last. Append `**Correction (2026-12-22).**` paragraphs, in the style of ADR-0005's, that link to ADR-0013:
  - ADR-0005: the `playlist` parameter, up to 100 queued per link through a playlist, and that an unusable playlist link is ignored whole.
  - ADR-0006: playlists are in their own file with their own bad-file rule, and the app now has the user-selected file entitlement ("No new entitlement" no longer holds). `lists.json` is unchanged.
- [ ] **Step 3: `README.md`.**
  - Features (10–18): playlists; Queue all and Play all; export and import. Extend the links line.
  - The script commands (lines 62–63): the three playlist links, that a missing playlist is created only by an add with videos, and that a name's spaces are `%20` and other characters are percent-encoded UTF-8. Say playlist links need the version that has playlists.
  - The "No telemetry" paragraph: playlists are kept in the app's container until deleted, and while links are allowed other apps and web pages can add to them, queue them and play them, but not read, change or delete them.
  - Leave the agent skill section unchanged. The skill does not know these links yet.
- [ ] **Step 4: `docs/development.md`.**
  - Tests: add playlists, their file, store and text format to the unit test list.
  - A section "Saved playlists" after "Saved queue and History": path, shape, checks, the 1 KiB title rule, the 16 MiB cap, the bad-file table, when it is written, which rows are looked up, and the log lines from `playlists none` to `playlists off`. List the `playlist …`, `link … playlist …`, `import …` and `export …` lines too, copied from the code.
  - Smoke run: `playlists off` after `store off` in the example lines, `-store` also using `smoke-<name>-playlists.json`, the first two runs of the playlist round trip (`add?playlist=Smoke&url=…`, then `add?playlist=Smoke`) with their expected lines, and the new `-openURL` failure text.
- [ ] **Step 5: `IDEAS.md`.** Its own rule asks for the status: IDEA-0009 becomes `planned` with a link to ADR-0013, in the table row and in the section line. The orchestrator sets `done` with the pull request.
- [ ] **Step 6: Check.** `grep -rn 'needs an add or play link with a YouTube video\.' docs/development.md` finds nothing (the old text). Every log line in the docs is found in `Sources/`. All relative links resolve. `git diff --stat` shows only the files above.
- [ ] **Step 7: Commit:** `Docs: record and describe playlists`.

---

### Task 12: Exercise the real app

No product code. If a check fails, stop and report the log. Do not patch.

**Files:** none changed.

**Setup.** Use BUILD 31 at `HEAD`, then, for the downgrade check only, a throwaway worktree of the last commit before playlists: `git worktree add --detach <scratch>/old b119bb9` and `scripts/build-app.sh PRODUCT_BUNDLE_IDENTIFIER=pl.com.c1.ytplayer.dbg31 YTP_URL_SCHEME=aiytplayer-dbg` inside it. The container is `~/Library/Containers/pl.com.c1.ytplayer.dbg31`, and the files are in `Data/Library/Application Support/pl.com.c1.ytplayer.dbg31/`. If macOS asks for access to it, leave the prompt for the owner and say so. Start a copy with `open -g -n -a "$app" --stdout "$log" --stderr "$log" --args -watchClipboard NO`, send links with `open -g -a "$app" '<link>'`, and stop it with `kill -TERM <pid>` after the last `saved` line. Do not send `play` links in these runs: they play aloud on the owner's Mac. Play is covered by the smoke runs, which are muted.

**An agent checks from the command line:**

- [ ] **Step 1: Links.**

| Link (after `aiytplayer-dbg://`) | Expected |
| --- | --- |
| `add?playlist=Stara%20szko%C5%82a&url=aqz-KE-bpKQ&url=jNQXAC9IVRw` | `playlist create count=1`, `link add playlist added=2 skipped=0 dropped=0`, `playlists saved count=1 rows=2`; the file's name is `Stara szkoła` |
| `add?playlist=STARA%20SZKO%C5%81A&url=aqz-KE-bpKQ&url=M7lc1UVf-VE` | `link add playlist added=1 skipped=1 dropped=0`; still one playlist, named as before |
| `add?playlist=stara%20szko%C5%82a`, sent twice | `link add playlist queued=3`, then `playlist queue added=0 skipped=3 full=0` and `link add playlist queued=0` |
| `add?playlist=a&playlist=a&url=aqz-KE-bpKQ` | `link ignored reason=playlist-repeated` |
| `add?playlist=%FF&url=aqz-KE-bpKQ` | `link ignored reason=playlist-name` |
| `add?playlist=a&url=x` | `link ignored reason=playlist-novideo` |
| `play?playlist=a&url=aqz-KE-bpKQ` | `link ignored reason=playlist-mixed` |
| `add?playlist=Nope` | `link ignored reason=playlist-missing` |
| `delete?playlist=a` | `link ignored` |

  Queueing the playlist makes the app look up its three titles and save them. Wait for three `title id=…` lines and the `playlists saved` after them, then take the `shasum` of `playlists.json`. It is unchanged after the refused links.
- [ ] **Step 2: Relaunch.** Stop and start. Expected: `playlists loaded count=1 rows=3 dropped=0`. Nothing plays, and `playlists.json` has the same `shasum`.
- [ ] **Step 3: Limit.** Add with a new name each time until 50 exist. The next logs `link ignored reason=playlist-limit`. A relaunch loads `count=50`.
- [ ] **Step 4: Bad files.** With the app stopped, put each file in place, start, send one `add?playlist=X&url=…` link, stop, and compare:

| File | Expected log | Afterwards |
| --- | --- | --- |
| `not json` | `playlists unreadable reason=json kept=yes` | `playlists-unreadable-<UTC>.json` has the original bytes; X is saved in a new file |
| 16 MiB + 1 byte | `… reason=size kept=yes` | the same |
| Two names that differ only in case | `… reason=limits kept=yes` | the same |
| `{"version":2}` | `… reason=version kept=no`, `link ignored reason=playlists-off` | the file has the same bytes, and there is no new file |
| A good file with `chmod 000` | `… reason=read kept=no`, `link ignored reason=playlists-off` | the same; restore the mode |

- [ ] **Step 5: Downgrade.** With a good file in place, run the `old` build, send `add?url=aqz-KE-bpKQ` and stop it. `playlists.json` has the same `shasum`. The new build then loads the same counts, and the queue row is there.
- [ ] **Step 6: Logs.** `grep -ciE 'stara|szko|\.json|/Users/' <all logs>` prints `0`.
- [ ] **Step 7: Smoke runs.** Repeat the table of Task 7, Step 4 with this build and a new `-store` name (`pl-b`).
- [ ] **Step 8: Clean up.** Stop your processes and the range server by id, and `git worktree remove` the old worktree. Report the container left behind. `git status --short` is empty.

**A person checks by looking and clicking** (with this test build; hand the list to the owner, the agent must not tick it):

1. New Playlist… from the File menu, from the column header and from "Add to Playlist": the field has focus, and an empty, a taken and a very long name behave.
2. Wide window: three columns. Narrow window: three segments. The panel over a playing video looks right in both.
3. Open a playlist and go back; Queue all; Play all plays the playlist in order before older waiting rows. With a nearly full queue the panel stays open and says "Queued N of M: the queue is full."
4. Drag a row to a new place, to the top and to the bottom. Relaunch: the order is kept.
5. Click a playlist row: it plays and the queue is unchanged. × removes a row.
6. Rename, a rename that changes only the case, and Delete with its question. Return does not delete.
7. "Add to Playlist ▸" on queue and History rows, and "Add Playing Video to Playlist ▸" in the File menu and the menu-bar icon: the checkmark, a full playlist disabled, all of it disabled with nothing playing.
8. Export one playlist and all of them through the Save panel, also over an existing file and with a name holding `/` and emoji. Import a file exported by another copy of the app, a plain list of links and a file that is not text. The alerts show counts. Repeat one of each with Always on Top on.
9. With `not json` as the playlists file (the agent puts it in place), the panel shows the kept file name, and Dismiss removes the line. With `{"version":2}`, the Playlists list says a newer version saved them.
10. A link with a space and a non-ASCII letter sent from Terminal with `open -g`, and one clicked in a browser after its prompt.
11. Two `play?playlist=…` links within 5 seconds: the second only queues (`paced` in the log).
12. Opening a playlist fills in its titles from the top. The rows of a closed one stay as ids.
13. VoiceOver reads the back button, the row buttons and the remove button.

---

## Finish (orchestrator)

1. The pull request needs a security review: it parses untrusted links and files and adds an entitlement.
2. `scripts/e2e-update.sh` is the only check that an installed copy updates into a build with the new entitlement. It uses its own test id (`dbg8`) and a temporary folder in `/Applications`, so it is not in any task. Decide with the owner whether to run it before the release.
3. Follow-ups outside this plan: the 1.3 version bump, then the skill and `plugin.json`.

## Self-review notes

- **Spec coverage:**
  - Playlists, names: Task 1. Queue all and Play all: Tasks 2, 7, 8. Links and pacing: Tasks 3, 7.
  - Saved data: Tasks 4, 5, 7. Titles: Tasks 7, 8. Export and import: Tasks 6, 10. In the app: Tasks 8, 9.
  - Logs: Tasks 5, 7–10. Docs and records: Task 11. Verification: the unit tests in Tasks 1–6, smoke hooks in Task 7, the rest in Task 12.
- **Not covered by an automated test:** `PlayerModel`, the views and the panels, because the test target has no host app. Their rules sit in the tested value types. The rest is in the smoke runs and Task 12.
