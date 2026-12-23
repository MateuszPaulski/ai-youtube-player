# AI YouTube Player

[![CI](https://github.com/MateuszPaulski/ai-youtube-player/actions/workflows/ci.yml/badge.svg)](https://github.com/MateuszPaulski/ai-youtube-player/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

A small macOS app that plays YouTube videos in a bare window, with a queue that AI agents and scripts can fill. Paste a link and you get only the video, without the watch page around it. The installed app is `YTPlayer.app`.

## Features

- Bare window with no title bar, optionally always on top, with its own control bar and previous/next buttons on the window edges that hide when you are not using them.
- Paste a YouTube link or a video id to play it.
- Queue with Play, Add to Queue, Next and Clear; the next unplayed video starts when one ends; played rows stay in the queue, dimmed, and the queue is still there after you quit and reopen the app.
- History list next to the queue with every video you started, kept between launches like the queue, and its own Clear.
- After a quit or an update, the app reopens the video that was on screen, at the same position and paused.
- Named playlists in a third list: create one, add a video with a right-click on a queue or History row or with "Add Playing Video to Playlist", drag rows by their handle to reorder them, rename or delete it. Up to 50 playlists of 100 videos each, and no video twice in one.
- Queue all adds a playlist to the queue and Play all starts it; videos already waiting in the queue are not added again, except that Play all gives the first video its own row, so that it can start.
- Export one playlist or all of them to a text file, and import such a file (File menu). An import only adds new playlists.
- Three players you can switch between: YouTube's embed (the default), a native player, and a music player with a live spectrum. Every player shows the title of what is playing.
- Clipboard offer (Watch Clipboard, on by default): copy a YouTube link and the app offers to play it or queue it.
- Menu-bar icon with the same options as the menus.
- Control from AI agents and scripts through `aiytplayer://` links, for the queue and for playlists; a ready-made agent skill for queueing and playing videos is included.
- Links from other apps can be ignored with "Allow Links from Other Apps" in the Edit menu or the menu-bar icon's menu.

## Install the app

For a Mac with Apple silicon and macOS 14 or later:

1. Download `YTPlayer-<version>.zip` from [Releases](https://github.com/MateuszPaulski/ai-youtube-player/releases) and unzip it.
2. In the Finder, drag `YTPlayer.app` to Applications before you open it the first time.
3. Open it. macOS refuses, because the app is signed ad hoc and not notarised: Apple has not checked it, and an ad hoc signature names no publisher. Close the alert without moving the app to the Trash.
4. Within the hour, open System Settings, Privacy & Security, scroll to Security, click Open Anyway and confirm with your login password. Control-click and Open no longer does this since macOS 15.

macOS then opens that copy without asking; a newer version you download may ask again.

From the first version with the updater, new versions are offered in the app (the app menu, Check for Updates…) and install in place. Keep the app in Applications or another folder you can write to. Copies of 1.1 have no updater and need one more manual download.

Or build it yourself: you need Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`); the first build needs network access to fetch two packages.

```sh
git clone https://github.com/MateuszPaulski/ai-youtube-player.git
cd ai-youtube-player
scripts/build-app.sh   # prints the path of the built YTPlayer.app
open build/Build/Products/Release/YTPlayer.app
```

Builds from source are signed ad hoc as well. A built copy and a downloaded copy share the same queue and the same `aiytplayer://` links, so keep only one of them.

## Install the agent skill

The app does no searching. Your agent finds the videos with its own tools and hands their ids to the app; the skill ([`SKILL.md`](plugin/skills/ai-youtube-player/SKILL.md)) tells it how. The app itself is installed separately (see above). In Claude Code:

```
/plugin marketplace add MateuszPaulski/ai-youtube-player
/plugin install ai-youtube-player@ai-youtube-player
```

Update later with `claude plugin marketplace update ai-youtube-player` and `claude plugin update ai-youtube-player@ai-youtube-player`; remove with `claude plugin uninstall ai-youtube-player@ai-youtube-player`.

Or by hand, from the clone: `mkdir -p ~/.claude/skills && cp -R plugin/skills/ai-youtube-player ~/.claude/skills/`.

Then ask: "queue five videos about sourdough in AI YouTube Player". The agent searches with its own tools, takes the video ids, runs one `open -g` command and reports what it sent. You can also call the skill as `/ai-youtube-player:ai-youtube-player`.

Scripts and other agents can run the commands directly (single-quote the address):

```sh
open -g 'aiytplayer://add?url=ID1&url=ID2'    # add to the queue; nothing starts playing
open -g 'aiytplayer://play?url=ID1&url=ID2'   # play the first, queue the rest
open -g 'aiytplayer://add?playlist=Hip%20hop&url=ID1&url=ID2'   # add to the playlist "Hip hop"; nothing plays
open -g 'aiytplayer://add?playlist=Hip%20hop'                   # queue all of it
open -g 'aiytplayer://play?playlist=Hip%20hop'                  # play it: the first starts, the rest are queued
```

Only an `add` with videos creates a playlist that is missing. In a name, percent-encode (as UTF-8) anything but the letters A-Z and a-z, digits, `-`, `.` and `_`: a space is `%20`, and a `+` is not read as a space. Names that differ only in case or in invisible characters are the same playlist; accents and look-alike letters make a different one. Playlist links need version 1.3 or later: an older copy puts the videos of `add?playlist=…&url=…` in the queue and ignores the other two.

## More

The native and music players fetch streams directly, which goes against YouTube's Terms of Service and can break whenever YouTube changes; you are responsible for how you use them. The embed, the default, uses YouTube's official player, keeps YouTube's ads and cannot play videos whose owners disabled embedding. It hides YouTube's title bar and the "More videos" button, "Watch on YouTube" logo and share button along the bottom, a change to YouTube's own player UI ([ADR-0010](docs/adr/0010-hide-embed-chrome.md)).

No telemetry. From the first version with the updater, the app fetches the update feed from github.com at launch when a day has passed since the last check, and once a day while it runs: one request with no parameters or identifiers beyond the app's and Sparkle's names and versions. The update itself is downloaded only when you choose to install it. The title of each queued or started video, and of the videos in a playlist you open, is looked up at `youtube.com/oembed`; the clipboard text is looked at only after the clipboard changes; while links are allowed, any app on your Mac, or a web page your browser lets open the link, can add or play videos, and can create playlists (up to 50 in all), add to them, queue them and play them. No link can read a playlist, remove or reorder its videos, or rename or delete it. The queue and History are kept in a file in the app's container until you clear them, and playlists in another one until you delete them (a playlists file the app cannot use is kept, not overwritten). When you quit, the video on screen, its position, volume, mute and queue row are kept in a third file there until the next launch, and that launch contacts YouTube (and, in the native and music players, Google's stream servers) to load the video before you press play. Building, testing and the rules for test builds are in [docs/development.md](docs/development.md); decisions are in [ADR.md](ADR.md).

MIT. See [LICENSE](LICENSE); third-party licences are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). This project is not affiliated with, endorsed by or sponsored by YouTube or Google.
