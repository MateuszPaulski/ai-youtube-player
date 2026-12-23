# Development

## Requirements

- A Mac. The built app has a deployment target of macOS 14.0 (`project.yml`). `scripts/build-app.sh` and CI build for Apple silicon only (`arch=arm64`).
- Xcode 27 (CI uses Xcode 27.2). The project uses Swift 6.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`.
- Network access for the first build, so that Xcode can fetch the two package dependencies, [YouTubeKit](https://github.com/alexeichhorn/YouTubeKit) and [Sparkle](https://github.com/sparkle-project/Sparkle).
- `git`, which `scripts/check-packages.sh` uses to verify the packages.

`scripts/build-app.sh` does four things: it generates `YTPlayer.xcodeproj` from `project.yml`, resolves the packages, checks that YouTubeKit and Sparkle are at their pinned commits, and builds the Release configuration into `build/`. It then prints the URL scheme the built app claims (`aiytplayer` for a plain build) and its update feed (`none` for a plain build).

## Build

```sh
scripts/build-app.sh   # prints the path of the built YTPlayer.app
open build/Build/Products/Release/YTPlayer.app
```

The app ends up at `build/Build/Products/Release/YTPlayer.app`. The Xcode project is generated and is not checked in.

A build from source is signed ad hoc (`CODE_SIGN_IDENTITY: "-"`, no team) and is not notarised, and so are releases until a Developer ID exists (see Releasing). Hardened runtime and the sandbox are on. A downloaded release has the same bundle id and scheme as a plain build: keep only one of them on a Mac.

A plain `scripts/build-app.sh` builds an app that claims the `aiytplayer` scheme. Build a throwaway or test copy only with `scripts/build-app.sh YTP_URL_SCHEME=aiytplayer-dbg PRODUCT_BUNDLE_IDENTIFIER=pl.com.c1.ytplayer.dbg`, and in a separate checkout or worktree: the script always writes to `build/Build/Products/Release/YTPlayer.app`, so a test build there replaces the app that answers real links. The script prints the scheme the built app claims, so a wrong build is visible.

## Tests

```sh
xcodegen generate
xcodebuild -project YTPlayer.xcodeproj -scheme YTPlayerTests -destination 'platform=macOS,arch=arm64' -derivedDataPath build test
```

The unit tests cover the pure parts: the URL parser, agent links, the queue, its next-row and auto-advance rules, History, the saved-lists file and its checks, the saved position and its file, playlists, their file, store and text format, title parsing, drag decisions, clipboard decisions, key commands, control-bar visibility, player kinds, playback rules, the updater's start decision, log lines and window-level rule, time formatting, stream-address helpers, byte ranges and chunk dropping, the box scan, fetch recovery and the spectrum. They also cover what the model does with playlists and with the saved position, run on a temporary folder with no network, player or window.

## Updates

The app updates itself through [Sparkle](https://sparkle-project.org)'s standard windows. The updater exists only when both hold: the run is not a smoke run, and the built app's `SUFeedURL` is not blank. The feed address is the build setting `YTP_FEED_URL`, empty in `project.yml`, and only a build that is given one has an updater. A plain `scripts/build-app.sh` build, an Xcode run and a test copy have none, so they never replace themselves with a release. Otherwise no updater is made and "Check for Updates…" is absent from both menus.

With an updater, "Check for Updates…" is in the app menu after "About AI YouTube Player" and in the menu-bar icon's menu, disabled while Sparkle cannot check. The first launch checks at once; after that a check is due 24 hours after the last one, at launch if it is overdue, otherwise while the app runs. While Sparkle shows an update or an alert, an Always on Top player window stops floating so the update window stays reachable.

Log lines, codes and short reasons only:

- `updater started`; `updater skipped reason=smoke|nofeed`; `updater start failed error=<domain>:<code> <reason>` (the menu items are then absent).
- At the end of each check: `update check done` (no error), `update none` (nothing newer), `update cancelled` (the user cancelled the install), or `update failed error=<domain>:<code>`, with ` underlying=<domain>:<code>` naming the deepest underlying error when there is one.

To see a started updater on a test copy, build it with `YTP_FEED_URL=https://127.0.0.1:9/appcast.xml` and a throwaway `YTP_ED_PUBLIC_KEY=…` on the build line, and launch it with `-SULastCheckTime none` to force a check. Nothing listens on port 9, so the log ends in `updater started`, then `update failed error=SUSparkleErrorDomain:…`.

## End-to-end update test

```sh
scripts/e2e-update.sh
```

Needs an Apple-silicon Mac, no arguments, no clicks and no keyboard input. It takes several minutes, because it makes two Release builds. It tests the committed `HEAD`, not the working tree: it builds a detached worktree of `HEAD` and says so if the checkout has uncommitted changes. It is not run in CI.

What it does:

1. Makes a throwaway EdDSA key (a mode-600 file in its own temp folder, never printed) and two test builds, with the test bundle id `pl.com.c1.ytplayer.dbg8`, the scheme `aiytplayer-dbg`, the feed `http://127.0.0.1:8766/appcast.xml` and build numbers 1001 and 1002. Each goes through `release.sh package` and `release.sh sign --adhoc`.
2. Installs 1001 into a folder made with `mktemp -d /Applications/YTPlayer-e2e.XXXXXX` and serves a feed folder on `127.0.0.1:8766` with `python3 -m http.server`. It fails at once if the port is in use. `release.sh appcast` is not used, because it refuses a test bundle id and a feed that is not the real one; the script signs its feeds with `sign_update` and builds them with `scripts/write-appcast.sh`, so the shipped feed template is what Sparkle parses.
3. Launches 1001 with `-SULastCheckTime none`, which makes every launch check at once, against four feeds. The checks are listed as `e2e: A ok` … `e2e: G ok`, plus `S1`–`S3`:
   - A: the updater starts. The script then queues a video through `aiytplayer-dbg://add?url=…`, so there is a queue to keep.
   - S1, an unsigned feed, and S2, a signed feed with its `<title>` changed afterwards, are both refused: `update failed error=SUSparkleErrorDomain:1000 underlying=SUSparkleErrorDomain:3002` (an appcast error caused by a validation error). Neither requests the archive.
   - S3 (check H), a signed feed whose archive signature is that of another file, is refused after the download: `update failed error=SUSparkleErrorDomain:4005 underlying=SUSparkleErrorDomain:3002` (an installation error caused by a validation error). The running 1001 stays alive. Code 4005 is `SUInstallationError` in Sparkle 2.11.0.
   - After each, the installed build is still 1001.
   - S4, a correct signed feed: 1001 logs `update check done`, the script quits it with `kill -TERM` and the installed `CFBundleVersion` becomes 1002 within 60 seconds (B). A prompt of any kind would block that, so B passing with nobody clicking is C. D: no file in the installed copy has `com.apple.quarantine`. E: `codesign --verify --deep --strict` passes and the signature is ad hoc. F: the script launches the new build, which logs `updater started`, and its running executable is the one in the install folder. G: 1002's `store loaded queue=… played=… history=…` counts equal 1001's last `store saved` counts.
4. Stops the test app and the server (by process id) and Sparkle's two launchd jobs of the test id (by label), then removes the install folder, the worktree and the temp folder, also on failure. On failure it prints `e2e: <check> failed: <reason>` and exits 1; on success it ends with `e2e: all checks passed`.

The two patches to the test copy's `Info.plist` (the shipped one has neither) are `SUAutomaticallyUpdate` = YES and `NSAppTransportSecurity` = `{NSAllowsLocalNetworking: true}`. The first makes a background check download, verify and prepare the update with no window (Sparkle's automatic update driver), and the install finishes when the app exits; without it Sparkle would show its update window and the test would need a click. The second lets the app fetch from `http://127.0.0.1`. The feed address and the public key are build settings, not patches.

F is the script's own launch of the new build, not Sparkle's relaunch: Sparkle relaunches only after a user's Install and Relaunch, and this test does not click. Install and Relaunch, and an Always on Top player window over Sparkle's windows, stay a manual check (see the design's Verification 4).

It leaves two things behind: the test copy's container, `~/Library/Containers/pl.com.c1.ytplayer.dbg8`, with its preferences and the seeded queue, and Sparkle's installer cache, `~/Library/Caches/pl.com.c1.ytplayer.dbg8`. Delete them by hand for a clean slate; the script never touches the real app's container, caches or `/Applications/YTPlayer.app`.

An upgrade of Sparkle is deliberate and re-runs this test (ADR-0012): it depends on Sparkle's allowances for ad hoc signed apps, the five Sparkle files in the bundle, and the log lines above. `SUVerifyUpdateBeforeExtraction` and `SURequireSignedFeed` are on in the tested build: S1 and S2 exercise the signed-feed requirement, and S4 installs with both on.

## Launch arguments

`YTPlayer.app/Contents/MacOS/YTPlayer -url "https://youtu.be/dQw4w9WgXcQ"` starts playing straight away.

- `-alwaysOnTop YES|NO` overrides the stored preference for that run (the menu toggle has no effect during such a run).
- `-watchClipboard YES|NO` does the same for Watch Clipboard.
- `-player embed|native|music` does the same for the Player menu. An unknown value plays in the embed; in a smoke run it fails.

## Saved queue and History

The queue and History are kept in one file in the app's container: `~/Library/Containers/pl.com.c1.ytplayer/Data/Library/Application Support/pl.com.c1.ytplayer/lists.json` (a build with another bundle id uses its own folder). It looks like `{"version":1,"queue":[{"id","start","played","title","author","untitled"}],"history":[…]}`; `played` is in queue rows only, and `title` and `author` only for a title that was found. `untitled: true` is written only for a definite answer: status 400, 401, 404 or 410, or a JSON reply from youtube.com that is too big, unreadable or has no title to show; the row is not looked up again at later launches, and a title in the same row wins over it. Everything else (no answer, a 403, 407, 408 or other status, a 200 of the wrong type, a 429) is stored with no title and looked up again at the next launch, as before. A new row for the same video (a later add) is still looked up once. Row ids are not stored.

- The app reads it once at launch and writes it whole and atomically, at most once a second after a change and on quit, so a crash loses at most the last second. A smoke run that passes also writes before it exits. Clear Queue and Clear History write at once. A write that fails logs `store save failed` and is tried again at the next change or on quit, not on a timer.
- The file is input, and `SavedLists.decode` checks every row as a pasted link is checked: the video id, a start time outside the allowed range becomes 0, titles are cleaned as a looked-up title is (a title and channel over 16,384 bytes together, more than one lookup can return, count as no title), at most 100 rows are kept per list, and History duplicates collapse to the newest. A bad row is dropped and counted. A file that is not JSON, has a missing list, a wrong type or a `version` other than 1, or is over 4 MiB is ignored whole; it is overwritten at the next change, not moved aside, so that Clear leaves no second copy.
- At launch no queue row is current, unless a saved position names one (see [Saved position](#saved-position)).
- Log lines, counts and reasons only: `store none`, `store loaded queue=… played=… history=… dropped=…`, `store unreadable reason=json|version|size|read`, `store saved queue=… played=… history=…`, `store save failed`, and `store off` (a smoke run without `-store`).

## Saved position

The video that was on screen at quit is kept in `resume.json`, beside `lists.json` (ADR-0014). It looks like `{"version":1,"id","start","position","volume","muted","row"}`: `start` is the link's start time and `position` the spot reached, both in seconds, `volume` is 0 to 1, and `row` is the index of the queue row, left out when the video has none.

- It is written only on a normal quit (`applicationWillTerminate`: Quit, closing the window, Sparkle's Install and Relaunch). A quit event reaches it, `kill -TERM` does not, and neither does a crash or a force-quit.
- The position saved is the current one, or `start` when less than 1 s from a known end or past it, as at a live edge. A restored video that no player has loaded yet is saved as it was, with its current row.
- Nothing is written with no video on screen (none opened, or it failed), for a finished one (the loaded player reported ENDED and it is still within 5 s of the end, or its length is unknown; playing it again or a player switch makes it unfinished, and it is saved), or for a newly started video that no player has loaded yet.
- An ordinary launch reads the file once and deletes it, whether or not it can be used, also when `-url` wins over it. The video opens paused; History, `lists.json` and the panel are left alone. A play link replaces it, an add link only queues.
- The file is input. `ResumePoint.decode` checks the video id as a `lists.json` row's is checked; a `start` or `position` below 0, or 1,000,000,000 or more, becomes 0, and a `volume` outside 0 to 1 becomes 1. A file that is not a regular file, is over 4 KiB, is not JSON of this shape, or has another `version` or an invalid id is not used.
- `row` counts only if the queue row at that index holds the same video (row ids are reassigned at launch, the order is kept). Otherwise the video opens with no row, and Next counts from the top.
- Log lines, ids and reasons only: `resume id=… row=yes|no`, `resume saved`, `resume save failed`, `resume unreadable reason=read|size|json`, and ` paused` at the end of the `load` line until the restored video first plays.
- Smoke runs neither read nor write it, with or without `-store`.

## Saved playlists

Playlists are kept in `playlists.json`, beside `lists.json` (ADR-0013). It looks like `{"version":1,"playlists":[{"name","rows":[{"id","start","title","author","untitled"}]}]}`; the row fields mean what they do in `lists.json`, and there is no `played`.

- On load each row is checked as a `lists.json` row is: a row with an invalid video id is dropped and counted, as is a repeated video in one playlist. Names are cleaned as typed ones are.
- A row keeps its title only if title and channel fit in 1,024 bytes of UTF-8 together; otherwise it is saved and loaded without one and looked up again. The file is refused unread over 16 MiB, and a test builds the largest file the limits allow.
- A file that cannot be used:

| The app finds | It does | Log |
| --- | --- | --- |
| no file | starts with no playlists | `playlists none` |
| not JSON, a missing field, a wrong type or a `version` below 1 | renames it to `playlists-unreadable-<yyyyMMdd-HHmmss>.json` (UTC), starts empty and says so under the URL field | `playlists unreadable reason=json kept=yes` |
| a file over 16 MiB | the same | `playlists unreadable reason=size kept=yes` |
| over 50 playlists, a playlist over 100 rows, two names that match, or a name with nothing visible | the same | `playlists unreadable reason=limits kept=yes` |
| a `version` above 1 | leaves it; playlists are off for the run | `playlists unreadable reason=version kept=no` |
| something it cannot read, or that is not a regular file | leaves it; playlists are off for the run | `playlists unreadable reason=read kept=no` |
| a file to set aside that cannot be renamed | leaves it; playlists are off for the run | `playlists unreadable reason=json\|size\|limits kept=no` |

- With playlists off, nothing is written, playlist links are ignored, and New Playlist and Import are disabled.
- The file is read once at launch and written whole and atomically, at most once a second after a change and on quit. Creating (in the app or by a link), renaming, deleting and importing write at once. A failed write is tried again at the next change or on quit. Until a write works, the Playlists column says that playlists could not be saved, and the alert after an import says so too.
- Titles are looked up by the same worker as the queue's, for History first, then the queue, then the rows of the playlist that is open in the list; rows of other playlists wait until their playlist is opened or the video is queued or played. A title already known is copied into a playlist row as soon as the menu, a link or an import adds it.
- Log lines, counts and reasons only, never a name, a title or a file name:
  - the file: `playlists none`, `playlists loaded count=… rows=… dropped=…`, `playlists unreadable reason=… kept=yes|no`, `playlists saved count=… rows=…`, `playlists save failed`, and `playlists off` (a smoke run without `-store`).
  - changes: `playlist create count=…`, `playlist rename`, `playlist delete rows=…`, `playlist add added=… skipped=… full=…` (from a menu), `playlist remove`, `playlist move`.
  - queueing: `playlist queue added=… skipped=… full=…`, `playlist play added=… skipped=… full=…`.
  - links: `link add playlist added=… skipped=… dropped=…`, `link add playlist queued=…`, `link play playlist queued=…`; a `play` link treated as `add` logs `link add playlist queued=… paced`. An ignored one logs `link ignored reason=playlist-repeated|playlist-name|playlist-novideo|playlist-mixed|playlist-missing|playlist-empty|playlist-limit|playlists-off`.
  - files: `import playlists=… rows=… renamed=… lines-skipped=… rows-skipped=… over-limit=…`, `import refused reason=size|encoding|read`, `export playlists=… rows=…`, `export failed`.

## Smoke run

`YTPlayer.app/Contents/MacOS/YTPlayer -url <url> -smokeTest YES` is the hidden test launch. It runs invisibly (transparent window, no Dock or menu-bar icon), muted, without ever taking focus and without touching the clipboard. On PLAYING it logs what it checked and `smoke ok` and exits 0. Any failure, including the app becoming active or terminating early, exits 2, and a run never outlives 30 seconds. The lines, in order:

```
store off
playlists off
history add id=… count=1
updater skipped reason=smoke
clipboard watch=off
load id=… start=… player=embed
ready
state=…
state=PLAYING
embed controls=0 iframe=true
window titled=… resizable=… fullSize=… buttonsHidden=… level=… frame=… alpha=0.0 policy=prohibited muted=true everActive=false
drag monitor=installed hitContent=true hitControls=false hitBack=false hitTitle=true title=…
teardown ok
smoke ok
```

A smoke run neither reads nor writes the saved lists or playlists unless `-store` is given; `store off` and `playlists off` say so. `teardown ok` comes after the player has been torn down as it is when you switch players, followed by a 300 ms wait for cancellations and callbacks to land; a crash there fails the run. `embed controls=0 iframe=true` is read back from the embedded player's own address, so a build that failed to hide YouTube's bar fails the run. `hitContent` says a click at the centre of the video would reach the player, `hitControls` that a click on the control bar (forced visible in a smoke run) would not; `hitBack` that a click on the back button's spot would not either; `hitTitle` that a click on the spot of the title label still reaches the player, because the label lets clicks through; `title=known` or `none` says whether the video on screen has a title, and the text is never logged; the run fails if any of the four checks is wrong.

<details>
<summary>Native run (<code>-player native</code>)</summary>

The run loads the video's stream instead of the embed and, besides the lines above, logs the following in place of the `embed controls=0 iframe=true` line:

```
load id=… start=… player=native
extract took=…s source=hls
state=BUFFERING
ready
state=PLAYING
native source=hls size=…x… duration=…
```

It waits up to 3 s for the picture to have a size and fails unless the video is playing. The player is silent (volume 0) and a run never activates the app, as in the embed. In a smoke run the player comes from `-player` alone (the embed without it), never from the menu's stored choice. A native run reads one video's page and stream address from YouTube, so keep such runs few; YouTube may bot-check an address that asks too often. `-player bogus` exits 2 at once.

</details>

<details>
<summary>Music run (<code>-player music</code>)</summary>

The run reads the audio-only stream instead and logs, in place of the `embed controls` line:

```
load id=… start=… player=music
extract took=…s source=itag140
state=BUFFERING
music ready after=…s fetched=…/…MB chunks=… slowest=…s first=206 redirected=… open=… budget=128MiB scan=… pinned=…MB kept=…MB dropped=… refetched=… ahead=… retries=… refreshed=…
ready
state=PLAYING
music source=itag140 duration=… avDuration=… clock=1.00x rate=44100 taps=… peak=… bar=… bars=28 tallest=… time=… fetched=… … refreshed=…
```

It fails unless audio samples reached the tap (`taps`) and the audio at the playhead was drawn (`peak`), the bars were drawn above their 2 pt baseline (`tallest`, in points, from one frame of the same render step the display link runs), the player is playing and its clock runs at about real time. `chunks` counts the HTTP requests, each a 1 MiB range of the file: the whole track is downloaded once before it plays, three chunks at a time plus any chunk the player is waiting for; `open` counts the reads AVPlayer made to the end of the file. A track within `budget` (128 MiB, about 2 hours) is kept whole and shows `scan=off`. A longer one shows `scan=done`, keeps its box headers (`pinned`) and at most `budget` of audio (`kept`); `dropped` counts chunks let go, `refetched` dropped chunks read again, `ahead` of those the ones fetched before a read asked for them, `retries` failed re-fetches tried again, `refreshed` stream addresses read again after a 403 (ADR-0011). `scan=failed` is a file whose boxes could not be read: kept whole, or refused over 128 MiB. The `music source=` line repeats the loader's fields at the end of the run. The load watchdog fails after 20 s with no progress (the address read, or a chunk arriving). `avDuration` is what AVPlayer reports, `duration` what the app uses. Like a native run, it reads from YouTube, so keep such runs few.

</details>

## Testing the music player offline

`-musicSource http://127.0.0.1:<port>/<file>?dur=<seconds>` (smoke runs only; the host must be `127.0.0.1` or `localhost`) plays a local file instead and never reads YouTube. It prints `extract skipped: -musicSource` and `source=local`, and anything else fails the run at once. `-url` is still needed but is not fetched.

`scripts/range-server.py` serves the file on `127.0.0.1` and answers Range requests, which `python3 -m http.server` does not. Its other options are `--redirect-first`, `--redirect-to URL`, `--status-after N CODE`, `--status-for K`, `--pad-free MIB`, `--hold N SECONDS`, `--bounded-rate` and `--open-rate`. It logs every request to stderr.

```sh
ffmpeg -f lavfi -i "sine=frequency=1100:sample_rate=44100:duration=600" -c:a aac -b:a 128k -movflags +dash+global_sidx+skip_trailer -frag_duration 10000000 tone.m4a
python3 -I scripts/range-server.py --file tone.m4a --port 8765
```

This file has the real streams' layout: one `sidx` after `moov` and a `moof`/`mdat` pair every 10 seconds, and AVPlayer walks every fragment before it is ready, as with the real streams. Without `-frag_duration` the file is one fragment and AVPlayer is ready after two reads; `-movflags +frag_keyframe+empty_moov+default_base_moof -frag_duration 10000000` makes fragments without an index, which the loader reads the same way. `*.m4a` files are ignored by git.

`-musicBudget <MiB>` (smoke runs only; a whole number from 1 to 128) keeps that much audio instead of 128 MiB, so a short file is handled as a long track: headers kept, chunks dropped and fetched again. With the server above and `tone.m4a` (10 chunks):

```sh
YTPlayer.app/Contents/MacOS/YTPlayer -url "https://youtu.be/aqz-KE-bpKQ?t=300" -player music -musicSource "http://127.0.0.1:8765/tone.m4a?dur=600" -musicBudget 2 -smokeTest YES
```

It logs `music ready … budget=2MiB scan=done pinned=0.11MB kept=2.1MB dropped=8 refetched=1`, then `refetched=2 ahead=1` on the `music source=` line and `smoke ok`; the server sees 12 requests, the last two the chunk that holds the start position and the one after it. With the server started as `--status-after 10 403 --status-for 1` the first re-fetch is refused: `music range retry status=403 …`, `music address refreshed`, `retries=1 refreshed=1`, `smoke ok`; with `--status-for 2` the fresh address is refused too and the run fails with `failed: YouTube refused the stream; try again.`. `--status-after 10 503 --status-for 2` gives two retries a second apart and `smoke ok`; with `--status-after 10 503` alone the run fails after the third retry. `--pad-free 17` checks the fallback (`music boxes unreadable`, `scan=failed`, the file kept whole); `--pad-free 130` the refusal over 128 MiB, `--pad-free 1100` the one over 1 GiB. `--hold 10 2` makes request 11 wait 2 seconds and the run still ends in `smoke ok`, so AVPlayer waits for a pending read; with `--hold 10 10` the clock stands still too long for the run's rate check, which fails; `--hold 10 15` outlasts a re-fetch's 10 s timeout, so `music range retry status=0 …` is logged and the retry is served at once, and the rate check fails as well. `--bounded-rate 1000` stalls the load, and the run ends in `watchdog` after 20 seconds.

`-openURL <aiytplayer://…>` (smoke runs only) runs a link through the same parser and model path as a link from another app, so a run checks the advance: an `add` link queues one item. With an 8-second tone (`duration=8` in the ffmpeg line above) served on port 8765, both videos play that one file:

```sh
YTPlayer.app/Contents/MacOS/YTPlayer -url "https://youtu.be/aqz-KE-bpKQ" -player music -musicSource "http://127.0.0.1:8765/tone8.m4a?dur=8" -openURL "aiytplayer://add?url=https%3A%2F%2Fyoutu.be%2FjNQXAC9IVRw" -smokeTest YES
```

The first start logs `smoke waits for the queue` instead of finishing, then `queue play id=… reason=ended` and a second `load`; the run ends at the first start that leaves no unplayed row in the queue (played rows stay, so the queue is not empty then). A link that is not honoured (neither a YouTube video nor a playlist, an action other than `add` or `play`, or a playlist link that is unclear or that this run's playlists cannot take) exits 2 with `failed: -openURL needs an add or play link with a YouTube video, or one that this run's playlists can honour.` A run makes no title lookups. The link runs during start-up, which ends by copying known titles across the lists, so a smoke run does not show which titles a link arriving later copies.

`-store <name>` (smoke runs only; 1 to 32 letters, digits or dashes) reads and writes `smoke-<name>.json` and `smoke-<name>-playlists.json` next to the real files instead of no files, so two runs can check the round trip. Do not end a name in `-playlists`: `-store x-playlists` would use the file where `-store x` keeps its playlists. A `-store` run plays every restored unplayed row before it can end, so reusing a name whose queue holds unplayed rows can run into the 30-second deadline. The first run adds a row and plays it; the second finds both lists back, replays nothing, and starts a video of its own (use a new name for each check, so the first line is `store none`):

```sh
YTPlayer.app/Contents/MacOS/YTPlayer -url "https://youtu.be/aqz-KE-bpKQ" -player music -musicSource "http://127.0.0.1:8765/tone8.m4a?dur=8" -openURL "aiytplayer://add?url=jNQXAC9IVRw" -store rt-a -smokeTest YES
YTPlayer.app/Contents/MacOS/YTPlayer -url "https://youtu.be/M7lc1UVf-VE" -player music -musicSource "http://127.0.0.1:8765/tone8.m4a?dur=8" -store rt-a -smokeTest YES
```

The first run ends with `store saved queue=1 played=1 history=2`; the second starts with `store loaded queue=1 played=1 history=2 dropped=0`, logs one `load` and ends with `store saved queue=1 played=1 history=3`. `-smokeTitle <text>` (smoke runs only) gives the first video a title, so a run checks the label's placement in every player.

Two runs check playlists the same way (again with a new name for each check). The first fills a playlist through a link, the second queues it:

```sh
YTPlayer.app/Contents/MacOS/YTPlayer -url "https://youtu.be/aqz-KE-bpKQ" -player music -musicSource "http://127.0.0.1:8765/tone8.m4a?dur=8" -openURL "aiytplayer://add?playlist=Smoke&url=jNQXAC9IVRw" -store pl-a -smokeTest YES
YTPlayer.app/Contents/MacOS/YTPlayer -url "https://youtu.be/aqz-KE-bpKQ" -player music -musicSource "http://127.0.0.1:8765/tone8.m4a?dur=8" -openURL "aiytplayer://add?playlist=Smoke" -store pl-a -smokeTest YES
```

The first run logs `playlists none`, `playlist create count=1`, `link add playlist added=1 skipped=0 dropped=0` and `playlists saved count=1 rows=1`, and ends in `smoke ok`. The second logs `playlists loaded count=1 rows=1 dropped=0`, `playlist queue added=1 skipped=0 full=0` and `link add playlist queued=1`, then `smoke waits for the queue`, `queue play id=jNQXAC9IVRw reason=ended` and `smoke ok`.

## Package pin

YouTubeKit is pinned by commit (the 0.4.12 tag) in `project.yml`, and so is Sparkle (the 2.11.0 tag). `scripts/check-packages.sh` fails if either resolved checkout is any other commit. `scripts/build-app.sh` and CI run it. Sparkle is a binary package: the pinned commit's `Package.swift` fixes the checksum of the binary, and the package manager refuses a download that does not match it.

## CI

[`.github/workflows/ci.yml`](../.github/workflows/ci.yml) runs on pushes to `main` and on pull requests. On a hosted macOS runner with Xcode 27.2 it installs XcodeGen (a pinned release zip checked against its SHA-256 in `scripts/install-xcodegen.sh`), generates the project, runs the unit tests and packages the app with `scripts/release.sh package` (which runs `scripts/build-app.sh`), passes the zip through the artifact upload and download actions, and re-signs it with `sign --adhoc`. Packaging uses a throwaway EdDSA key made in the run (32 random bytes in files under `RUNNER_TEMP`, never printed, no keychain), so pull requests pass whether or not `project.yml` holds the real public key. After the re-sign, CI installs Sparkle's tools from the pinned tarball (`scripts/install-sparkle-tools.sh`, checked against a SHA-256) and runs `release.sh appcast --adhoc` on every pull request: once with a second throwaway key, which must be refused at the signature check, and once with the right one, which prints the signed `dist/appcast.xml`. `release.yml` runs only for version tags (see Releasing).

## Releasing

A release is a version tag on `main`; only repository admins can create `v*` tags (ruleset below). Do the one-time setup first. Raise `MARKETING_VERSION` in `project.yml` in a pull request, merge it, then:

```sh
git switch main && git pull --ff-only
git tag -a v1.2 -m "AI YouTube Player 1.2" && git push origin v1.2
```

[`release.yml`](../.github/workflows/release.yml) reads the repository variable `RELEASE_SIGNING` (unset or `adhoc`: ad hoc; `developer-id`: Developer ID; anything else stops the run) and checks that the tag is `vX.Y` or `vX.Y.Z`, is on `main` and equals `MARKETING_VERSION`. A job without secrets first refuses to go on unless the `release` environment is protected (in both modes: a job that names a missing environment creates it unprotected; whether that job's token can read the environment settings has not been tried, and if it cannot, the first tag stops there and the check needs adjusting). It then runs the unit tests and `scripts/release.sh package` (ad hoc Release build with the public key committed in `project.yml`, package pin, feed address and key checked, `CURRENT_PROJECT_VERSION` = commit count, zip). Until the owner has committed the real public key (One-time setup), `package` refuses and no release is made. Then one of two jobs runs on a fresh machine, both in the `release` environment, so both wait for the owner's approval and both hold the update key.

**Ad hoc (the default while there is no Developer ID).** The job waits for the owner's approval of the `release` environment. It downloads the zip, runs `scripts/release.sh sign --adhoc` (re-sign ad hoc with hardened runtime and the same entitlements, check, zip, SHA-256), installs Sparkle's pinned tools (`scripts/install-sparkle-tools.sh`) and runs `scripts/release.sh appcast --adhoc` with the `SPARKLE_ED_PRIVATE_KEY` secret on standard input (the secret is in that one step's environment only; it is never an argument, a file or a log line). `appcast` signs the zip, checks the signature against the public key inside the app, and writes `dist/appcast.xml` signed too. Then `scripts/release.sh draft --adhoc` prints the SHA-256 in the log and puts the zip, its `.sha256` and `appcast.xml` on a **draft** release titled "AI YouTube Player 1.2 (not notarised)", with notes on how to open the app. `draft` refuses without `appcast.xml`, and refuses one whose `length` is not the zip's size or a `.sha256` that does not match it, so the files it uploads are the ones that were measured and signed; a later `package` or `sign` removes `appcast.xml`. Before the approval only the `build` job has run, with read-only permissions and no secret. The job relies on the `v*` tag ruleset and immutable releases (One-time setup) and does not check them.

**Developer ID (opt-in).** When the `release` environment and the secrets below exist: `gh variable set RELEASE_SIGNING --body developer-id` (turn it off with `gh variable delete RELEASE_SIGNING`). After the owner approves the environment, the job imports the certificate into a temporary keychain, runs `scripts/release.sh sign --developer-id` (re-sign with a secure timestamp, Sparkle's code first and then the app, inside-out and never `--deep`; notarise; staple; zip; SHA-256; **this signing of the nested code has never run and is untested**, because it needs a certificate), deletes the keychain, installs the Sparkle tools, runs `scripts/release.sh appcast --developer-id` with the update key (so the EdDSA signature covers the notarised, stapled zip) and runs `scripts/release.sh draft --developer-id` (draft titled "AI YouTube Player 1.2"). A missing secret fails the job; it never falls back to ad hoc. When you switch, also reword "Install the app" in the README and record the change in an ADR; see Switching to Developer ID.

The package is kept for 30 days in both modes: approve within that time, otherwise tag a new version.

In both modes, read the whole diff since the previous tag (`git diff <previous tag>..<new tag>`; for the first release, everything on `main`), workflows included, before approving: the tagged code runs in the `release` environment, and anyone who can run a workflow there can read the update key.

Then check the draft (Checking a draft, below) and publish it so that it becomes the latest release, which is what the feed address serves:

```sh
gh release edit v1.2 --draft=false --latest
curl -fsSL https://github.com/MateuszPaulski/ai-youtube-player/releases/latest/download/appcast.xml | cmp - appcast.xml   # in the folder of the downloaded draft; allow a minute for GitHub's caches
```

Publishing in the web UI is fine too, with "Set as the latest release" ticked. If an older version's release is ever published after a newer one and GitHub marks it latest, the feed offers nothing new (Sparkle never installs a lower build).

Re-running all jobs rebuilds and signs that rebuild; re-running only the failed second job signs the artifact of the latest attempt of `build`. Either way the draft's zip, `.sha256` and `appcast.xml` are replaced together. A run that fails partway through the upload can leave a mixed draft; the check below (`length`, `.sha256`) catches it and a re-run fixes it. A draft made in the other mode is refused (its title differs): delete it with `gh release delete v1.2` and re-run. A published release is never changed: tag a new version.

### If a tag run fails

While nothing is published, the tag can go: `gh release delete v1.2` (if a draft exists), `git push origin --delete v1.2`, `git tag -d v1.2`; fix it in a pull request and tag again from the new `main`. Do not re-run the old run once the tag exists again: it uses the old commit and would replace the new draft's files. The tag ruleset lets admins delete `v*` tags, and immutable releases lock a tag only once its release is published. The tag name of a published release can never be used again, even after the release is deleted.

### One-time setup

The `release` environment, the tag ruleset, the `main` ruleset and immutable releases matter in both modes; create them before the first tag, and the environment before any `gh secret set`: a workflow that names a missing environment creates it unprotected, and the `build` job refuses to run without a protected one. Ad hoc releases did not need the environment before the updater. Run the commands in a clone of the repository (`gh` fills in `{owner}` and `{repo}`).

The `release` environment, with yourself as the required reviewer and only `v*` tags allowed to deploy:

```sh
id=$(gh api user --jq .id)
gh api -X PUT 'repos/{owner}/{repo}/environments/release' --input - <<EOF
{"prevent_self_review": false, "reviewers": [{"type": "User", "id": $id}],
 "deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}}
EOF
gh api -X POST 'repos/{owner}/{repo}/environments/release/deployment-branch-policies' -f name='v*' -f type=tag
```

Or in the web UI: Settings, Environments, New environment `release`, Required reviewers: yourself (leave "Prevent self-review" off), Deployment branches and tags: Selected, Add rule, Ref type Tag, `v*`.

A ruleset that keeps `v*` tags to repository admins, a ruleset that keeps `main` from being force-pushed or deleted (the build number and the "tag is on `main`" check rely on that), and immutable releases, so a published release and its tag can no longer change:

```sh
gh api -X POST 'repos/{owner}/{repo}/rulesets' --input - <<'EOF'
{"name":"release tags","target":"tag","enforcement":"active",
 "conditions":{"ref_name":{"include":["refs/tags/v*"],"exclude":[]}},
 "rules":[{"type":"creation"},{"type":"update"},{"type":"deletion"},{"type":"non_fast_forward"}],
 "bypass_actors":[{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"always"}]}
EOF
gh api -X POST 'repos/{owner}/{repo}/rulesets' --input - <<'EOF'
{"name":"main","target":"branch","enforcement":"active",
 "conditions":{"ref_name":{"include":["~DEFAULT_BRANCH"],"exclude":[]}},
 "rules":[{"type":"deletion"},{"type":"non_fast_forward"}]}
EOF
gh api -X PUT 'repos/{owner}/{repo}/immutable-releases'
```

The `main` ruleset has no bypass, so it holds for the owner too; switch it off in the repository settings if that is ever needed. To check the setup, run both commands; each must print `true` (the `build` job runs the same checks):

```sh
gh api 'repos/{owner}/{repo}/environments/release' --jq '(.protection_rules | any(.type == "required_reviewers")) and (.deployment_branch_policy.custom_branch_policies == true)'
gh api 'repos/{owner}/{repo}/environments/release/deployment-branch-policies' --jq '(.branch_policies | length > 0) and (.total_count == (.branch_policies | length)) and (.branch_policies | all(.type == "tag" and .name == "v*"))'
```

### Secrets

Set them after the setup above, in the `release` environment only (never repository secrets). The first is needed for every release, the others only when `RELEASE_SIGNING` is `developer-id`:

| Secret | When | What |
| --- | --- | --- |
| `SPARKLE_ED_PRIVATE_KEY` | always | the update key (below), exported with `generate_keys -x` |
| `DEVELOPER_ID_P12_BASE64` | Developer ID | Developer ID Application certificate and key, `.p12`, base64 |
| `DEVELOPER_ID_P12_PASSWORD` | Developer ID | its export password |
| `APPLE_TEAM_ID` | Developer ID | the team the certificate must belong to |
| `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID` | Developer ID | App Store Connect team API key id and issuer id |
| `NOTARY_KEY_P8_BASE64` | Developer ID | that key's `.p8`, base64 |

`SPARKLE_ED_PRIVATE_KEY` is set as described under The update key. The others:

```sh
base64 -i DeveloperID.p12 | gh secret set DEVELOPER_ID_P12_BASE64 --env release
gh secret set DEVELOPER_ID_P12_PASSWORD --env release
gh secret set APPLE_TEAM_ID --env release
gh secret set NOTARY_KEY_ID --env release
gh secret set NOTARY_ISSUER_ID --env release
base64 -i AuthKey_XXXXXXXXXX.p8 | gh secret set NOTARY_KEY_P8_BASE64 --env release
```

The four bare commands prompt for the value. Never pass a value with `--body`: it would land in your shell history. Then delete the loose `.p12` and `.p8` files from disk.

Rotate by creating the new certificate or key and setting the secret again (`base64 -i new.p12 | gh secret set DEVELOPER_ID_P12_BASE64 --env release`). Then revoke the old App Store Connect API key. Leave the old certificate to expire and revoke it only if its key leaked, because revoking it can stop copies that are already distributed from opening. Pull requests and pushes never see these secrets: they live only in the `release` environment, which admits only `v*` tags and needs the owner's approval before a job reads them.

### The update key

Every copy of the app checks an update against the EdDSA public key built into it (`YTP_ED_PUBLIC_KEY` in `project.yml`); the private half signs each release in CI. Only the owner can set it up, once, after the environment above exists:

1. Run `generate_keys` on your Mac (it is in `build/SourcePackages/artifacts/sparkle/Sparkle/bin/` after a build). It creates the key in the login keychain and prints the public key; `generate_keys -p` prints it again.
2. Put the public key in `project.yml` as `YTP_ED_PUBLIC_KEY` and commit it in a pull request. It is public. Until then a tag build refuses at `package`, and pull-request CI is unaffected, because it packages with a throwaway key of its own.
3. Export the private key and put it in the environment, then keep the file offline:

   ```sh
   build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys -x sparkle-ed25519.key
   gh secret set SPARKLE_ED_PRIVATE_KEY --env release < sparkle-ed25519.key
   ```

   Never pass the key with `--body`: it would land in your shell history. Store the file as the offline backup (password manager or encrypted disk) and delete the loose copy. The key may stay in the login keychain: it lets you check a draft by hand. It never goes into the repository, a repository secret, a pull-request run, a log, a chat or an agent session.

A secret that is missing, malformed or not the key for `YTP_ED_PUBLIC_KEY` fails the signing step, before anything is uploaded; the run never makes a release without an `appcast.xml`.

**Lost:** no installed copy can ever update itself again; users download by hand. Keep the backup. **Leaked:** anyone who has it and can also serve the feed address can run code on every installed copy, and there is no rotation: treat it as permanent. (An update signed with the old key may carry a new public key, so while you still hold the old key you might move copies to a new one. That is untested, not a documented Sparkle method, and `appcast` would refuse such a release.) Anyone who can run a workflow in the `release` environment can read the key: an admin who pushes a `v*` tag with a changed workflow, once a reviewer approves. That is why the tag ruleset and the required reviewer matter, and why the diff is read before approving.

### Who can release

The key lives in the `release` environment, so whoever releases never handles it. A colleague can make releases once you make them a repository admin (to push `v*` tags under the ruleset) and a required reviewer of `release`. Nothing in the app or the scripts changes. It widens the circle that can ship a signed update to every installed copy, so their account security (two-factor authentication) matters as much as yours.

### Switching to Developer ID

Add the Developer ID secrets in the `release` environment (Secrets, above) and run `gh variable set RELEASE_SIGNING --body developer-id`. The environment and the update key are already there, and the key stays the same; nothing changes in the app. Installed ad hoc copies accept the first Developer ID build, because its archive verifies with the same EdDSA key and Sparkle does not compare the old and new signers. That one install is not an atomic swap, and macOS may ask once about the new signature. A later change of team is the same kind of hand-over. Afterwards the helpers have a Team ID, so Sparkle's peer checks switch on and `disable-library-validation` can be dropped, in a later version rather than the switching one. Whose certificate may be used is its holder's decision, recorded in an ADR at switch time. All of this is untested until a certificate exists, as is `sign --developer-id`'s nested signing.

### Checking a draft

Before publishing, in an empty folder (`gh release download v1.2` works on drafts for you):

- The draft holds exactly three files: `YTPlayer-1.2.zip`, `YTPlayer-1.2.zip.sha256` and `appcast.xml`.
- `shasum -a 256 -c YTPlayer-1.2.zip.sha256` passes, and the zip's digest equals the line in the run log.
- In `appcast.xml`, `sparkle:shortVersionString` is `1.2`, the enclosure `url` is `https://github.com/MateuszPaulski/ai-youtube-player/releases/download/v1.2/YTPlayer-1.2.zip`, and `length` is the zip's size (`stat -f %z YTPlayer-1.2.zip`).
- The steps of Checking a download, below.

The EdDSA signature covers the exact zip, so a zip swapped in the draft afterwards is refused by every installed copy; the digest check stays because a swapped zip would still reach first-time downloaders, and once published it could never be replaced. To check the signatures yourself against the public key (once `generate_keys -p` shows the key in your keychain equals `YTP_ED_PUBLIC_KEY`): `sign_update --verify YTPlayer-1.2.zip <the enclosure's sparkle:edSignature>` and `sign_update --verify appcast.xml`. Without the keychain, `xcrun swift scripts/ed25519.swift verify <YTP_ED_PUBLIC_KEY> <that signature> YTPlayer-1.2.zip` checks the zip.

### Checking a download

Ad hoc draft, in the same folder:

```sh
shasum -a 256 YTPlayer-1.2.zip     # equals the line in the run log, not only the .sha256 next to it
ditto -x -k YTPlayer-1.2.zip .
codesign --verify --deep --strict --verbose=2 YTPlayer.app
codesign -dv --verbose=4 YTPlayer.app   # Identifier=pl.com.c1.ytplayer, Signature=adhoc, flags include runtime
for f in Sparkle Autoupdate Updater.app/Contents/MacOS/Updater XPCServices/Downloader.xpc/Contents/MacOS/Downloader XPCServices/Installer.xpc/Contents/MacOS/Installer; do
  codesign -dv --verbose=4 "YTPlayer.app/Contents/Frameworks/Sparkle.framework/Versions/B/$f" 2>&1 | grep -E 'Signature=|CodeDirectory'   # Signature=adhoc, flags include runtime, for all five
done
plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.0 raw YTPlayer.app/Contents/Info.plist   # aiytplayer
plutil -extract CFBundleShortVersionString raw YTPlayer.app/Contents/Info.plist                 # 1.2
spctl -a -vv -t exec YTPlayer.app      # rejected when Gatekeeper assessments are on (the default)
```

To see what a user sees, download the zip through a browser into another macOS user account (so the built copy's queue and links stay out of it) and follow "Install the app" in the README. After publishing, `gh release verify v1.2` checks the release attestation (untried here).

Developer ID: `spctl -a -vv -t exec YTPlayer.app` (accepted, `source=Notarized Developer ID`), `codesign -dv --verbose=4 YTPlayer.app` (`Identifier=pl.com.c1.ytplayer`, the expected `TeamIdentifier`), `xcrun stapler validate YTPlayer.app`.

### Packaging without a certificate

In a separate worktree, with the test-build overrides:

```sh
key=$(head -c 32 /dev/urandom | base64)
pub=$(printf '%s\n' "$key" | xcrun swift scripts/ed25519.swift public-key)
scripts/release.sh package YTP_URL_SCHEME=aiytplayer-dbg PRODUCT_BUNDLE_IDENTIFIER=pl.com.c1.ytplayer.dbg YTP_FEED_URL= "YTP_ED_PUBLIC_KEY=$pub"
scripts/release.sh sign --adhoc
```

`package` refuses an empty public key and a built app whose feed or key is not the one asked for; `YTP_FEED_URL=` keeps a test copy from updating itself to a release. The key is a throwaway made here; never run Sparkle's `generate_keys` for a test copy, because it writes to the login keychain (it is for the owner's real key only, see The update key). `release.sh appcast` needs the plain build, so it is exercised by CI, not on a test copy.

## Contributing

Issues and pull requests are welcome. Before opening a pull request, run the unit tests and build the app as described above, with the override line if the build is a test copy; CI runs the same two steps on the plain configuration. When the skill text changes, raise `version` in `plugin/.claude-plugin/plugin.json`, otherwise installed copies do not update. Record a hard-to-reverse decision as an ADR in `docs/adr/` and add it to the index in [ADR.md](../ADR.md).
