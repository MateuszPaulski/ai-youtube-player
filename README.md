# yt-player

Minimal macOS app: paste a YouTube URL, watch the video in a bare player window that can stay on top of other windows.

While a video plays the window has no title bar, only the video and our own control bar. YouTube's own control bar is hidden; ours has play/pause, a seek slider with elapsed and total time, and mute with a volume slider. It shows while the video is paused or has ended and whenever the pointer moves over the window, and hides after about 2.5 seconds without movement; while a video is loading or buffering it follows the pointer too, so an ad or consent prompt is not covered. Keys: Space plays or pauses, Left and Right seek 5 seconds, Up and Down change the volume by 10 %. They work anywhere in the window except while typing in the URL field, and not with Cmd, Ctrl or Opt held. Holding Space does not toggle repeatedly. YouTube's own keyboard shortcuts (f, m, k, j, l, digits) are off; these keys replace them.

Drag the window from anywhere on the video: press, move a few points and the window follows, while a plain click still reaches YouTube (so an ad's Skip button and a consent dialog stay clickable once the control bar has hidden). Double-click and clicks with Ctrl, Opt, Cmd or Shift held are YouTube's too. Dragging inside the video itself (for example panning a 360° video) moves the window instead. Resize from the edges (the window keeps 16:9). The last button on our bar switches the window to full screen and back.

## Player: embed, native or music

The Player menu (Window menu and menu-bar icon) switches between three ways of playing; the embed is the default and the choice is remembered. Switching while a video plays restarts it in the other player at about the same position, volume and mute.

- YouTube Embed: YouTube's own player in a web view, with its ads and overlays.
- Native (AVPlayer): no web view. The app asks YouTube for the video's stream address from your machine and plays it in AVPlayer, so there are no ads and no YouTube overlays, and the quality adapts. It starts in about 3 seconds (about 1.5 s to read the stream address, then 1 to 1.5 s until the first frame), works against YouTube's Terms of Service, can break whenever YouTube changes its internals, and will not play some videos (age-restricted, private, members-only). It keeps YouTube's player script, and whatever else YouTube marks cacheable, in the app's sandboxed cache (up to 128 MB). It is a trial; see [ADR-0003](docs/adr/0003-native-playback-via-stream-extraction.md).
- Music (spectrum): audio only, with 28 live spectrum bars instead of a picture. It reads the video's audio-only stream, so it starts in about 7 to 9 seconds as measured (5 to 8 s reading the full stream list, then 1 to 3 s while the app downloads the whole track into memory, about the size of the audio file; a track over 128 MiB, about 2 hours, is refused), and it works against YouTube's Terms of Service like the native player. The bars follow the track and keep moving while muted. It is a trial; see [ADR-0004](docs/adr/0004-music-player-audio-only-stream.md).

The same control bar and keys work in all three. A click on the native video or the bars toggles play/pause; in the embed it reaches YouTube's page.

## Clipboard

Watch Clipboard (Edit menu and menu-bar icon, on by default, remembered between launches) notices a YouTube video link you copy while the app is running and shows "Play copied video?" with Play and Dismiss at the top of the window. Only links copied after launch count, and nothing plays until you press Play; Esc, Dismiss or 8 seconds close the banner. Switching the toggle off stops all clipboard checks. If macOS asks whether YT Player may paste from other apps, choose Allow in System Settings > Privacy & Security > Paste from Other Apps, or turn Watch Clipboard off. On macOS before 15.4 the app has to read copied text to check whether it is a YouTube link (nothing but a YouTube video id is kept, and nothing is sent anywhere); content that password managers mark as concealed is never read.

## Build and run

Needs Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
scripts/build-app.sh   # prints the path of the built YTPlayer.app
open build/Build/Products/Release/YTPlayer.app
```

Tests: `xcodebuild -project YTPlayer.xcodeproj -scheme YTPlayerTests -destination 'platform=macOS,arch=arm64' -derivedDataPath build test`

## Shortcuts

| Shortcut | Action |
| --- | --- |
| Cmd+L | Back to the URL field |
| Opt+Cmd+T | Toggle Always on Top (remembered between launches) |
| Cmd+W / Cmd+Q | Close / quit |

The menu-bar icon (a play-rectangle symbol) offers Open URL… (brings the window to the front, ready for typing), Always on Top and Player (the same settings as in the Window menu), Watch Clipboard and Quit YT Player.

## Launch arguments

`YTPlayer.app/Contents/MacOS/YTPlayer -url "https://youtu.be/dQw4w9WgXcQ"` starts playing straight away. `-alwaysOnTop YES|NO` overrides the stored preference for that run (the menu toggle has no effect during such a run). `-watchClipboard YES|NO` does the same for Watch Clipboard. `-player embed|native|music` does the same for the Player menu (an unknown value plays in the embed; in a smoke run it fails).

`YTPlayer.app/Contents/MacOS/YTPlayer -url <url> -smokeTest YES` is the test launch: it runs invisibly (transparent window, no Dock or menu-bar icon), muted, without ever taking focus and without touching the clipboard. On PLAYING it logs what it checked and `smoke ok` and exits 0; any failure, including the app becoming active or terminating early, exits 2, and a run never outlives 30 s. The lines, in order:

```
clipboard watch=off
load id=… start=… player=embed
ready
state=…
state=PLAYING
embed controls=0 iframe=true
window titled=… alpha=0.0 policy=prohibited muted=true everActive=false …
drag monitor=installed hitContent=true hitControls=false
teardown ok
smoke ok
```

`teardown ok` comes after the player has been torn down as it is when you switch players, followed by a 300 ms wait for cancellations and callbacks to land; a crash there fails the run. `embed controls=0 iframe=true` is read back from the embedded player's own address, so a build that failed to hide YouTube's bar fails the run. `hitContent` says a click at the centre of the video would reach the player, `hitControls` that a click on the control bar (forced visible in a smoke run) would not; the run fails if either is wrong.

With `-player native` the run loads the video's stream instead of the embed and, besides the lines above, logs:

```
load id=… start=… player=native
extract took=…s source=hls
state=BUFFERING
ready
state=PLAYING
native source=hls size=…x… duration=…
```

in place of the `embed controls=0 iframe=true` line. It waits up to 3 s for the picture to have a size and fails unless the video is playing. The player is silent (volume 0) and a run never activates the app, as in the embed. In a smoke run the player comes from `-player` alone (the embed without it), never from the menu's stored choice. A native run reads one video's page and stream address from YouTube, so keep such runs few; YouTube may bot-check an address that asks too often. `-player bogus` exits 2 at once.

With `-player music` the run reads the audio-only stream instead and logs, in place of the `embed controls` line:

```
load id=… start=… player=music
extract took=…s source=itag140
state=BUFFERING
music ready after=…s fetched=…/…MB chunks=… slowest=…s first=206 redirected=… open=…
ready
state=PLAYING
music source=itag140 duration=… avDuration=… clock=1.00x rate=44100 taps=… peak=… bar=… bars=28 tallest=… time=…
```

It fails unless audio samples reached the tap (`taps`, `peak`), the bars were drawn above their 2 pt baseline (`tallest`, in points, from one frame of the same render step the display link runs), the player is playing and its clock runs at about real time. `chunks` in the `music ready` line counts the HTTP requests, each a 1 MiB range of the file (the whole track is downloaded: three chunks at a time in the background, plus any chunk the player is waiting for), and `open` the reads AVPlayer made to the end of the file; `avDuration` is what AVPlayer reports, `duration` what the app uses. Like a native run, it reads from YouTube, so keep such runs few.

`-musicSource http://127.0.0.1:<port>/<file>?dur=<seconds>` (smoke runs only; the host must be `127.0.0.1` or `localhost`) plays a local file instead and never reads YouTube. It prints `extract skipped: -musicSource` and `source=local`, and anything else fails the run at once. `-url` is still needed but is not fetched. The server answers Range requests, which `python3 -m http.server` does not. This file has an index, so AVPlayer is ready after two reads; the real streams have none and AVPlayer reads them whole first, which `-movflags +frag_keyframe+empty_moov+default_base_moof -frag_duration 5000000` (in place of `+dash+global_sidx`) reproduces:

```sh
ffmpeg -f lavfi -i "sine=frequency=1100:sample_rate=44100:duration=600" -c:a aac -b:a 128k -movflags +dash+global_sidx tone.m4a
python3 -I scripts/range-server.py --file tone.m4a --port 8765   # also: --redirect-first, --redirect-to URL, --status-after N CODE, --bounded-rate, --open-rate
```

Videos with embedding disabled by their owner cannot play in the embed; see [ADR-0001](docs/adr/0001-youtube-embed-in-wkwebview.md).

## Third-party software

The native player uses [YouTubeKit](https://github.com/alexeichhorn/YouTubeKit) (MIT) and the JavaScript it bundles; their licences are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md), which is also inside the app bundle. The package is pinned by commit (the 0.4.12 tag) in `project.yml` and checked again in `scripts/check-packages.sh`.
