# yt-player

Minimal macOS app: paste a YouTube URL, watch the video in a bare player window that can stay on top of other windows.

While a video plays the window has no title bar, only the video. Drag the window from anywhere on the video: press, move a few points and the window follows, while a plain click still reaches YouTube. The bottom 56 pt (YouTube's control bar) is left alone so its seek bar and volume slider keep working. Double-click is YouTube's (full screen), and so are clicks with Ctrl, Opt, Cmd or Shift held. Dragging inside the video itself (for example panning a 360° video) moves the window instead. Resize from the edges (the window keeps 16:9).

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

The menu-bar icon (a play-rectangle symbol) offers Open URL… (brings the window to the front, ready for typing), Always on Top (the same setting as in the Window menu) and Quit YT Player.

## Launch arguments

`YTPlayer.app/Contents/MacOS/YTPlayer -url "https://youtu.be/dQw4w9WgXcQ"` starts playing straight away. `-alwaysOnTop YES|NO` overrides the stored preference for that run (the menu toggle has no effect during such a run). `-watchClipboard YES|NO` does the same for Watch Clipboard.

`YTPlayer.app/Contents/MacOS/YTPlayer -url <url> -smokeTest YES` is the test launch: it runs invisibly (transparent window, no Dock or menu-bar icon), muted, without ever taking focus and without touching the clipboard, logs a window dump and `smoke ok` on PLAYING and exits 0 (exit 0 always comes with `smoke ok`); any failure, including the app becoming active or terminating early, exits 2.

Videos with embedding disabled by their owner cannot play; see [ADR-0001](docs/adr/0001-youtube-embed-in-wkwebview.md).
