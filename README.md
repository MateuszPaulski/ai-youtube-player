# AI YouTube Player

[![CI](https://github.com/MateuszPaulski/ai-youtube-player/actions/workflows/ci.yml/badge.svg)](https://github.com/MateuszPaulski/ai-youtube-player/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

A small macOS app that plays YouTube videos in a bare window, with a queue that AI agents and scripts can fill: ask your agent for five videos about a topic and they line up in the queue, ready to play one after another. Paste a link and you get only the video, without the watch page around it. The window has no title bar, can stay on top of other windows, and has its own control bar that hides when you are not using it. The app is called "YT Player" on your Mac; this repository is called AI YouTube Player.

It is written in SwiftUI and AppKit. It has three players that you can switch between at any time: YouTube's official embed, a native player, and an audio-only player that draws a live spectrum.

## Features

- Paste a YouTube URL (or a bare video id) and play only the video.
- Control from scripts and AI agents: `open -g 'aiytplayer://add?url=…'` adds videos to the queue, `…play?…` starts one now. A ready-made agent skill is included. See [Control from scripts and AI agents](#control-from-scripts-and-ai-agents).
- Always on top, if you want it. The setting is remembered.
- Drag the window from anywhere on the video. In the embed a plain click still reaches the page, so an ad's Skip button or a consent dialog stays clickable once the control bar has hidden.
- Resizable window that keeps a 16:9 shape, with no title bar while a video plays.
- Own control bar: play/pause, seek slider with elapsed and total time, mute and volume, full screen. It hides after about 2.5 seconds without pointer movement.
- Keyboard control: Space, arrow keys. See [Usage](#usage).
- Menu-bar icon (a play-rectangle symbol) with the same options as the menus.
- Clipboard watch: when you copy a YouTube link, the app offers to play it or add it to the queue. It can be switched off.
- Queue: add links from the URL view (Cmd+Return) or the clipboard offer; when a video ends the next one starts, and Next in the control bar skips ahead. Titles come from YouTube's oEmbed endpoint. The queue lives in memory until you quit.
- Start time from the link (`t=` or `start=`) is honoured.
- Three players, switched from a menu; the position, volume and mute carry over. See [The three players](#the-three-players).

## The three players

| | YouTube Embed (default) | Native (AVPlayer) | Music (spectrum) |
| --- | --- | --- | --- |
| How it works | YouTube's own player in a web view, with YouTube's controls turned off and ours on top. | Reads the video's HLS manifest address locally and plays it in an `AVPlayer`. No web view. Only when a video has no manifest does it read the full stream list and play the muxed 360p stream. | Reads the audio-only stream, downloads the whole track into memory and plays it in an `AVPlayer`. Draws 28 live spectrum bars instead of a picture. |
| Ads and overlays | YouTube's ads, branding and overlays stay. | None. | No picture; no embed page. |
| Start time | Not measured. | About 3 s as measured: about 1.5 s to read the stream address, then 1 to 1.5 s to the first frame. | About 7 to 9 s as measured: 5 to 8 s to read the stream list, then 1 to 3 s to download the track. |
| Limits | A video whose owner disabled embedding cannot play. If the player is not ready within 15 s, the start fails. | Videos that are unavailable, age-restricted, private, members-only or blocked in your region do not play, and some live streams do not either. Quality adapts; the largest picture seen in testing was 854x480, in a small window. If the player is not ready within 20 s, the start fails. | The same availability limits as Native. Holds the whole track in memory and refuses a track over 128 MiB (about 2 hours). Reads the stream list again on every start. If the player is not ready within 60 s, the start fails; a long track on a slow connection can hit this even under 128 MiB. |
| Depends on | YouTube's embed. | Stream extraction, which can break when YouTube changes. | Stream extraction, which can break when YouTube changes. |
| Records | [ADR-0001](docs/adr/0001-youtube-embed-in-wkwebview.md), [ADR-0002](docs/adr/0002-own-controls-behind-player-backend.md) | [ADR-0003](docs/adr/0003-native-playback-via-stream-extraction.md) | [ADR-0004](docs/adr/0004-music-player-audio-only-stream.md) |

The native and music players are trials (ADR-0003 and ADR-0004 have the status "proposed"). Either may be removed later.

Switch players with **Player** in the Window menu or in the menu-bar icon's menu. The choice is remembered. Switching while a video plays restarts it in the other player at about the same position, with the same volume and mute; a video within a second of its end restarts from the link's start time instead, and the position does not carry over if the old player had not finished loading (volume and mute still do). When a start fails, whether by the time limits in the table or for another reason, the app shows the error and returns to the URL view; the queue is kept and nothing in it starts; the time-limit message is "Player failed to load (check network)." The same control bar and keys work in all three players.

In the native and music players a click on the video toggles play/pause. In the embed the click goes to YouTube's page.

## Control from scripts and AI agents

Any program that can run a shell command can push videos into the app. The app does no searching: the agent finds the videos with its own tools and hands over their links.

```sh
# add to the end of the queue; nothing starts playing
open -g 'aiytplayer://add?url=aqz-KE-bpKQ&url=jNQXAC9IVRw'
# play the first one now and add the rest to the queue
open -g 'aiytplayer://play?url=aqz-KE-bpKQ&url=jNQXAC9IVRw'
```

- Each `url` is a bare 11-character video id. For a start time, use `url=https%3A%2F%2Fyoutu.be%2FID%3Ft%3DSECONDS`, with SECONDS as digits. The app also takes any link the URL field accepts, percent-encoded, but scripts should send only ids.
- Single-quote the whole address, or the shell treats `&` as a command separator.
- `-g` keeps the app in the background. If the app is not running, `open` starts it. Checked by hand on macOS 27 on 2026-12-16 (macOS 14 to 26 were not run): `open -g` into a running app and into a cold start, for both `add` and `play`, reached the app and the front app never changed.

**Example.** You tell your agent: "queue five videos about sourdough baking in YT Player". The agent searches the web with its own tools, keeps five single-video links, takes the video id from each, and runs one `open -g 'aiytplayer://add?url=…&url=…'` with the ids in the order to watch. It then lists the titles it queued. YT Player shows the videos in its queue, with their titles filling in as they are looked up. The command and the queue's behaviour were checked by hand on macOS 27 on 2026-12-16; the agent's web search and the skill were not tried end to end.

**Install the skill.** [`plugin/skills/ai-youtube-player/SKILL.md`](plugin/skills/ai-youtube-player/SKILL.md) tells an agent how to do this. The plugin contains only that skill (instructions), no code. The app itself must be built and installed or running separately.

- Claude Code, from this repository's plugin marketplace: `/plugin marketplace add MateuszPaulski/ai-youtube-player`, then `/plugin install ai-youtube-player@ai-youtube-player`. In a shell: `claude plugin marketplace add MateuszPaulski/ai-youtube-player` and `claude plugin install ai-youtube-player@ai-youtube-player`. Claude then uses it for requests like "queue five videos about sourdough in YT Player", and you can call it as `/ai-youtube-player:ai-youtube-player`.
- Update: `claude plugin marketplace update ai-youtube-player`, then `claude plugin update ai-youtube-player@ai-youtube-player`. Remove: `claude plugin uninstall ai-youtube-player@ai-youtube-player`.
- By hand instead: `mkdir -p ~/.claude/skills && cp -R plugin/skills/ai-youtube-player ~/.claude/skills/`.
- Other agents: any agent that can run a shell command can use the two `open -g` commands above. Give it the skill text as instructions.

**Behaviour and limits.**

- A link takes at most 20 videos (the rest are dropped, and a repeated video counts once per link; the queue itself allows repeats). The queue holds 100, and an address over 8 KiB is ignored whole. A full queue refuses every add, from a link or from the app itself, until rows are removed or the app is quit; the queue is not kept across launches.
- Values that are not YouTube video links are skipped; a link with no valid video, an unknown action, or anything but a bare `add` or `play` address (a path, user info, a port, a fragment) is ignored. Nothing is read back and nothing confirms success, so `open` cannot tell you what the app skipped.
- `add` never starts playback, also when the app was idle. While a video plays, the queue continues when it ends; with nothing on screen, click a row (see [Queue](#queue)).
- `play` replaces the video being watched (it is not added to the queue) and closes the URL and queue view; volume and mute carry over from a video that was on screen. With nothing on screen it starts unmuted (the native and music players at full volume, the embed at its own level), and with `-g` or a minimised window the sound can play with no window in sight. A `play` less than 5 seconds after the previous `play` link that was honoured is treated as `add`; a paced one does not restart the 5 seconds.
- The app's own code does nothing to come forward when a link arrives. Whether it comes forward is up to the caller: `-g` keeps it in the background, while `open` without `-g`, or a link clicked in another app, lets macOS bring it forward. A foreign `https://` address handed to the app with `open -a` is logged as ignored and changes nothing (checked on macOS 27).
- **Switching links off.** The "Allow Links from Other Apps" item in the Edit menu and in the menu-bar icon's menu (on by default) makes the app ignore every link. Quitting the app does not stop links: the next one starts it again. The switch does, but with it off a link can still start the app or bring it forward. Launch arguments such as `-url` are a local user's own route and are not governed by the switch.
- Links clicked in other apps (mail, chat, a terminal) may open without any prompt, and browsers may remember the choice per site. This was not tested.
- Smoke runs ignore links from other apps.

**Privacy.** The app does no searching. Each pushed video is looked up for its title like any added link (see Titles under [Privacy and network](#privacy-and-network): paced, one at a time, skipped for a video already titled in the queue, and stopped after YouTube refuses). Playing uses the current player, and the native and music players read stream addresses. While links are allowed, any app on your Mac can add or play videos, and a web page can too if your browser lets it open the link. Nothing can read the queue.

## Requirements

- A Mac. The built app has a deployment target of macOS 14.0 (`project.yml`). `scripts/build-app.sh` and CI build for Apple silicon only (`arch=arm64`).
- Xcode 27 (CI uses Xcode 27.2). The project uses Swift 6.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`.
- Network access for the first build, so that Xcode can fetch the one package dependency, [YouTubeKit](https://github.com/alexeichhorn/YouTubeKit).
- `git`, which `scripts/check-packages.sh` uses to verify the package.

`scripts/build-app.sh` does four things: it generates `YTPlayer.xcodeproj` from `project.yml`, resolves the package, checks that YouTubeKit is at the pinned commit, and builds the Release configuration into `build/`. It then prints the URL scheme the built app claims (`aiytplayer` for a plain build).

## Build and run

```sh
scripts/build-app.sh   # prints the path of the built YTPlayer.app
open build/Build/Products/Release/YTPlayer.app
```

The app ends up at `build/Build/Products/Release/YTPlayer.app`. The Xcode project is generated and is not checked in.

The app is signed ad hoc (`CODE_SIGN_IDENTITY: "-"`, no team) and is not notarised. It is meant to be built and run on your own Mac. Hardened runtime and the sandbox are on.

## Usage

Start the app, paste a YouTube link into the field and press Return to play it, or Cmd+Return to add it to the queue. Accepted input:

- A bare 11-character video id.
- `youtube.com`, `www.youtube.com`, `m.youtube.com`, `music.youtube.com`, `youtube-nocookie.com` and `www.youtube-nocookie.com` links in these forms: `/watch?v=ID`, `/shorts/ID`, `/live/ID`, `/embed/ID`, `/v/ID`. Live streams can fail in the native and music players; see [The three players](#the-three-players).
- `youtu.be/ID`.
- The scheme may be left out; `http` and `https` are accepted.
- A start time in `t` or `start`: `90`, `90s`, `1m30s`, `1m30`, `1h2m3s`. Other query parameters, such as `list`, are ignored, and only the one video plays.

Anything else shows "Not a YouTube URL".

### Menus

| Where | Item |
| --- | --- |
| File | Open URL… (Cmd+L) shows the URL field and the queue: over the video while one plays (the video keeps playing), otherwise in the window. Brings the window to the front. |
| Edit | Watch Clipboard and Allow Links from Other Apps (both on by default, remembered). |
| Window | Always on Top (Opt+Cmd+T, off by default, remembered); Player. |
| Menu-bar icon | Open URL…, Always on Top, Player, Watch Clipboard, Allow Links from Other Apps, Quit YT Player. |

### Keyboard

| Key | Action |
| --- | --- |
| Space | Play or pause. Holding it does not toggle repeatedly. |
| Left, Right | Seek back or forward 5 seconds. |
| Up, Down | Volume up or down by 10 %. Raising the volume unmutes. |
| Return | Play the URL typed in the field. |
| Cmd+Return | Add the URL typed in the field to the queue. |
| Esc | Dismiss the clipboard offer; otherwise close the URL and queue view over the video. Works only while the YT Player window is focused. |
| Cmd+L | Show the URL field and the queue. |
| Opt+Cmd+T | Toggle Always on Top. |
| Cmd+W, Cmd+Q | Close the window, quit. Closing the window quits the app. |

The playback keys work anywhere in the window except while you type in the URL field, while the URL and queue view is open over the video, and not with Cmd, Ctrl or Opt held. YouTube's own shortcuts (f, m, k, j, l, digits) are off in the embed; these keys replace them.

### The window

- The control bar shows while a video is paused or has ended, and whenever the pointer moves over the window. While a video loads or buffers it follows the pointer too, so an ad or consent prompt is not covered.
- Press on the video and move a few points to drag the window. A plain click is passed on to the page. Double-click, and a click with Ctrl, Opt, Cmd or Shift held, also go to the page. In full screen only the native and music players handle a press themselves.
- Dragging inside the video itself (for example to pan a 360 degree video) moves the window.
- Resize from the edges; the window keeps 16:9. The last button on the control bar switches full screen on and off.
- A link clicked inside the embed opens in your default browser.
- A back button at the top left, shown with the control bar, opens the URL field and the queue over the video without stopping it.

### Queue

- **Play** starts a link now. **Add to Queue** (Cmd+Return) puts it at the end of the list below the URL field. The clipboard offer has the same two buttons.
- A click on a queued row plays it now, and it leaves the queue. The x on a row removes it.
- **Clear**, above the list, empties the queue without touching the video that is playing.
- The order is the order added. There is no reordering, the same video can be queued twice, and the queue holds 100 items at most.
- When a video ends, the first queued item starts. This never happens after a failure: the app returns to the URL view, the queue is kept and nothing in it starts (a queued item that fails to load has already left the queue). **Next** in the control bar, shown while the queue has items, starts the first item at once.
- Adding never starts playback. With nothing playing, click a row. After a video has ended, click a row or press Next.
- Volume and mute carry over from one video to the next while a video stays on screen.
- The queue is in memory only and is gone when you quit.

### Clipboard offer

With Watch Clipboard on, the app notices a YouTube video link that you copy while it is running and shows "Copied video" with Play, Add to Queue and Dismiss at the top of the window, or at the bottom while the URL and queue view is showing. If the queue is full, Add to Queue leaves the offer up. Only links copied after the watch started count, and nothing plays or is queued until you press a button. Dismiss, Esc (only while the YT Player window is focused) or 8 seconds close the offer. A bare video id, text that contains more than a link, text over 2048 bytes and the video that is already playing are not offered. The window is raised without taking focus, so typing elsewhere is not interrupted; for the same reason Esc does nothing until you click the window. Switching the watch off stops all clipboard checks.

Reading the copied text can make macOS ask whether YT Player may paste from other apps. Allow it, or turn Watch Clipboard off.

## Privacy and network

The app has no telemetry and no analytics, and it talks to no server of its own. What each player contacts:

| Player | Network |
| --- | --- |
| Embed | A web view loads YouTube's IFrame player (`https://www.youtube.com/iframe_api`) and the player's own requests. What YouTube's player does is up to YouTube, as in any page that embeds it. |
| Native | YouTubeKit reads the video's page and the HLS manifest address from your Mac, then the app plays the stream directly from YouTube. The library downloads YouTube's player script (normally once per app run, from the URL cache while it is fresh) and reads a number out of it. The script is executed, in JavaScriptCore inside the app, only on the fallback for a video with no manifest, which reads the full stream list. |
| Music | YouTubeKit reads the full stream list for the audio-only stream. It downloads YouTube's player script as above and runs it in JavaScriptCore inside the app on every start. The app then makes ranged requests (1 MiB each, about three at a time) to the audio stream's address at YouTube's media servers. |

Links pushed by other apps are covered under [Control from scripts and AI agents](#control-from-scripts-and-ai-agents).

**Titles.** Each link added to the queue sends at most one request to `https://www.youtube.com/oembed` with the video's address, for its title and channel name (none if the item leaves the queue before its turn, and none if a video already queued has its title: that title is copied). The request carries the system's default headers (User-Agent with the app name and version, Accept-Language) and no cookies. There is no cache, redirects are refused, the reply is used only up to 16 KiB (a little more may arrive before the read stops), requests go one at a time, at least 0.75 s apart, and are never retried. When YouTube answers 429 (too many requests), no more are sent until the app is restarted, and the remaining rows keep showing ids. Play sends none. A video that is private or cannot be embedded keeps showing its id.

Both extraction modes run locally. YouTubeKit's remote mode, which sends video ids to a third-party server, is never used.

The stream address is read again on every start of the native or music player and is never cached.

YouTube's player script (about 2.7 MB), and whatever else YouTube marks cacheable, is kept in the app's sandboxed URL cache (up to 128 MiB), so a later launch can reuse it while it is fresh. The embed's web view uses WebKit's default website data store, so YouTube's cookies and web cache persist in the app's sandbox container between launches.

**Clipboard.** The app polls the pasteboard's change count once a second, which reads no content. Only after the count has changed does it look at the text, and only if the text turns out to be a YouTube link is anything offered. On macOS 15.4 and later it first asks the system whether the first item looks like a web address, without reading it, and reads the text only if so. On earlier macOS versions it reads the copied text to check it. Content that password managers and similar apps mark as concealed, transient or auto-generated is never read. Only the parsed video id and start time are kept; the copied text is not stored or sent anywhere.

**Sandbox.** The app runs in the macOS App Sandbox with two entitlements: `com.apple.security.app-sandbox` and `com.apple.security.network.client`. It does not use `allow-jit`. The settings it remembers are Always on Top, Watch Clipboard, Allow Links from Other Apps and the player choice, in the app's user defaults.

The log lines described under [Development](#development) go to the unified log and standard output on your Mac. They contain video ids, including those of queued links, not clipboard text or titles.

## How it works

- `PlayerBackend` is a small protocol (state, view, load, play, pause, seek, volume, mute, teardown). `EmbedBackend`, `NativeVideoBackend` and `MusicBackend` implement it. `PlayerKind` and its factory are the only places that name a concrete backend, so a backend can be removed by deleting its files and its case. ([ADR-0002](docs/adr/0002-own-controls-behind-player-backend.md))
- `plugin/` is the Claude Code plugin (only the agent skill) and `.claude-plugin/marketplace.json` makes this repository a marketplace for it.
- `LinkCommand` parses `aiytplayer://` links; `AppDelegate.application(_:open:)` hands them to the model.
- `PlayQueue` holds the queue; `TitleLookup` fetches titles; `QueueView` is the URL field and the list, in the window or as a panel over the video.
- `PlayerSession` owns the current backend and shares the control bar, key handling, load timeout and full-screen toggle between all of them. `PlayerInputMonitor` handles keys and window dragging.
- `EmbedBackend` runs YouTube's IFrame player with its controls off in a `WKWebView` and polls its state through the IFrame API. WebKit suspends a page that is hidden or covered, which would silence its messages (the end of the video included), so the app also asks the page for its time once a second. ([ADR-0001](docs/adr/0001-youtube-embed-in-wkwebview.md))
- `StreamExtractor` is the only file that imports YouTubeKit. The native player asks for the HLS manifest only; the music player reads the full stream list for the audio-only stream. ([ADR-0003](docs/adr/0003-native-playback-via-stream-extraction.md))
- `AVPlaybackDriver` drives the `AVPlayer` of the native and music players.
- `RangeLoader` serves `AVPlayer`'s reads of the audio file from memory after downloading it in 1 MiB ranges. `AudioTap` copies the decoded samples, with their position in the track, into a ring buffer; `SpectrumView` runs a 2048-point FFT on the samples at the player's current position (the tap decodes about 0.4 s ahead of it) once per frame and draws 28 log-spaced bars. Paused, or after a seek until the tap catches up, the bars fall. The tap sits before the volume stage, so the bars keep moving while muted. ([ADR-0004](docs/adr/0004-music-player-audio-only-stream.md))

All decisions that are hard to reverse are recorded in [ADR.md](ADR.md).

## Development

A plain `scripts/build-app.sh` builds an app that claims the `aiytplayer` scheme. Build a throwaway or test copy only with `scripts/build-app.sh YTP_URL_SCHEME=aiytplayer-dbg PRODUCT_BUNDLE_IDENTIFIER=local.yt-player.YTPlayer.dbg`, and in a separate checkout or worktree: the script always writes to `build/Build/Products/Release/YTPlayer.app`, so a test build there replaces the app that answers real links. The script prints the scheme the built app claims, so a wrong build is visible.

### Tests

```sh
xcodegen generate
xcodebuild -project YTPlayer.xcodeproj -scheme YTPlayerTests -destination 'platform=macOS,arch=arm64' -derivedDataPath build test
```

The unit tests cover the pure parts: the URL parser, agent links, the queue and its auto-advance rule, title parsing, drag decisions, clipboard decisions, key commands, control-bar visibility, player kinds, playback rules, time formatting, stream-address helpers, byte ranges and the spectrum.

### Launch arguments

`YTPlayer.app/Contents/MacOS/YTPlayer -url "https://youtu.be/dQw4w9WgXcQ"` starts playing straight away.

- `-alwaysOnTop YES|NO` overrides the stored preference for that run (the menu toggle has no effect during such a run).
- `-watchClipboard YES|NO` does the same for Watch Clipboard.
- `-player embed|native|music` does the same for the Player menu. An unknown value plays in the embed; in a smoke run it fails.

### Smoke run

`YTPlayer.app/Contents/MacOS/YTPlayer -url <url> -smokeTest YES` is the hidden test launch. It runs invisibly (transparent window, no Dock or menu-bar icon), muted, without ever taking focus and without touching the clipboard. On PLAYING it logs what it checked and `smoke ok` and exits 0. Any failure, including the app becoming active or terminating early, exits 2, and a run never outlives 30 seconds. The lines, in order:

```
clipboard watch=off
load id=… start=… player=embed
ready
state=…
state=PLAYING
embed controls=0 iframe=true
window titled=… resizable=… fullSize=… buttonsHidden=… level=… frame=… alpha=0.0 policy=prohibited muted=true everActive=false
drag monitor=installed hitContent=true hitControls=false hitBack=false
teardown ok
smoke ok
```

`teardown ok` comes after the player has been torn down as it is when you switch players, followed by a 300 ms wait for cancellations and callbacks to land; a crash there fails the run. `embed controls=0 iframe=true` is read back from the embedded player's own address, so a build that failed to hide YouTube's bar fails the run. `hitContent` says a click at the centre of the video would reach the player, `hitControls` that a click on the control bar (forced visible in a smoke run) would not; `hitBack` that a click on the back button's spot would not either; the run fails if any of the three is wrong.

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
music ready after=…s fetched=…/…MB chunks=… slowest=…s first=206 redirected=… open=…
ready
state=PLAYING
music source=itag140 duration=… avDuration=… clock=1.00x rate=44100 taps=… peak=… bar=… bars=28 tallest=… time=…
```

It fails unless audio samples reached the tap (`taps`, `peak`), the bars were drawn above their 2 pt baseline (`tallest`, in points, from one frame of the same render step the display link runs), the player is playing and its clock runs at about real time. `chunks` in the `music ready` line counts the HTTP requests, each a 1 MiB range of the file (the whole track is downloaded: three chunks at a time in the background, plus any chunk the player is waiting for), and `open` the reads AVPlayer made to the end of the file. `avDuration` is what AVPlayer reports, `duration` what the app uses. Like a native run, it reads from YouTube, so keep such runs few.

</details>

### Testing the music player offline

`-musicSource http://127.0.0.1:<port>/<file>?dur=<seconds>` (smoke runs only; the host must be `127.0.0.1` or `localhost`) plays a local file instead and never reads YouTube. It prints `extract skipped: -musicSource` and `source=local`, and anything else fails the run at once. `-url` is still needed but is not fetched.

`scripts/range-server.py` serves the file on `127.0.0.1` and answers Range requests, which `python3 -m http.server` does not. Its other options are `--redirect-first`, `--redirect-to URL`, `--status-after N CODE`, `--bounded-rate` and `--open-rate`. It logs every request to stderr.

```sh
ffmpeg -f lavfi -i "sine=frequency=1100:sample_rate=44100:duration=600" -c:a aac -b:a 128k -movflags +dash+global_sidx tone.m4a
python3 -I scripts/range-server.py --file tone.m4a --port 8765
```

This file has an index, so AVPlayer is ready after two reads. The real streams have none, and AVPlayer reads them whole first; `-movflags +frag_keyframe+empty_moov+default_base_moof -frag_duration 5000000` (in place of `+dash+global_sidx`) reproduces that. `*.m4a` files are ignored by git.

`-openURL <aiytplayer://…>` (smoke runs only) runs a link through the same parser and model path as a link from another app, so a run checks the advance: an `add` link queues one item. With an 8-second tone (`duration=8` in the ffmpeg line above) served on port 8765, both videos play that one file:

```sh
YTPlayer.app/Contents/MacOS/YTPlayer -url "https://youtu.be/aqz-KE-bpKQ" -player music -musicSource "http://127.0.0.1:8765/tone8.m4a?dur=8" -openURL "aiytplayer://add?url=https%3A%2F%2Fyoutu.be%2FjNQXAC9IVRw" -smokeTest YES
```

The first start logs `smoke waits for the queue` instead of finishing, then `queue play id=… reason=ended` and a second `load`; the run ends at the first start that finds nothing queued. A link that holds no YouTube video, or names an action other than `add` or `play`, exits 2 with `failed: -openURL needs an add or play link with a YouTube video.` A run makes no title lookups.

### Package pin

YouTubeKit is pinned by commit (the 0.4.12 tag) in `project.yml`. `scripts/check-packages.sh` fails if the resolved checkout is any other commit. `scripts/build-app.sh` and CI run it.

### CI

[`.github/workflows/ci.yml`](.github/workflows/ci.yml) runs on pushes to `main` and on pull requests. On a hosted macOS runner with Xcode 27.2 it installs XcodeGen, generates the project, runs the unit tests and builds the app with `scripts/build-app.sh`.

## Limitations and disclaimer

This project is not affiliated with, endorsed by or sponsored by YouTube or Google.

- The embed player is the only one that uses YouTube's official embedded player. It keeps YouTube's ads. The app's own control bar overlaps the bottom of the player while it is visible. YouTube's Required Minimum Functionality says nothing may be drawn in front of an embedded player, including its controls. This is a known deviation from that requirement, recorded in [ADR-0002](docs/adr/0002-own-controls-behind-player-backend.md).
- The native and music players fetch streams directly instead of using the embed. This works against YouTube's Terms of Service. It can break whenever YouTube changes its internals, and the library may need an update, or may stop working, before it is fixed ([ADR-0003](docs/adr/0003-native-playback-via-stream-extraction.md), [ADR-0004](docs/adr/0004-music-player-audio-only-stream.md)). You are responsible for how you use them.
- YouTube bot-checks requests that look non-standard. Stream addresses are tied to the requesting IP address and expire after about six hours.
- The music player makes its own requests for the audio file, with the system's default User-Agent, not the library's.
- Playback needs the network. There is no offline mode.
- The app has no download feature and writes no media files itself. The music player keeps the track in memory, and its download session is ephemeral. The URL cache and the embed's website data described under [Privacy and network](#privacy-and-network) do exist on disk.

## Contributing

Issues and pull requests are welcome. Before opening a pull request, run the unit tests and build the app as described under [Development](#development), with the override line if the build is a test copy; CI runs the same two steps on the plain configuration. When the skill text changes, raise `version` in `plugin/.claude-plugin/plugin.json`, otherwise installed copies do not update. Record a hard-to-reverse decision as an ADR in `docs/adr/` and add it to the index in [ADR.md](ADR.md).

## Licence

MIT. See [LICENSE](LICENSE).

The app uses [YouTubeKit](https://github.com/alexeichhorn/YouTubeKit) (MIT) and the JavaScript it bundles. Their licences are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md), which is also inside the app bundle.
