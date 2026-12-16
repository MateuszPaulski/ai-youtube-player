# AI YouTube Player

[![CI](https://github.com/MateuszPaulski/ai-youtube-player/actions/workflows/ci.yml/badge.svg)](https://github.com/MateuszPaulski/ai-youtube-player/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

A small macOS app that plays YouTube videos in a bare window, with a queue that AI agents and scripts can fill. Paste a link and you get only the video, without the watch page around it. The app is called "YT Player" on your Mac; this repository is called AI YouTube Player.

## Features

- Bare window with no title bar, optionally always on top, with its own control bar that hides when you are not using it.
- Paste a YouTube link or a video id to play it.
- Queue with Play, Add to Queue, Next and Clear; the next video starts when one ends.
- Three players you can switch between: YouTube's embed (the default), a native player, and a music player with a live spectrum.
- Clipboard offer: copy a YouTube link and the app offers to play it or queue it.
- Menu-bar icon with the same options as the menus.
- Control from AI agents and scripts through `aiytplayer://` links; a ready-made agent skill is included.
- Links from other apps can be switched off with "Allow Links from Other Apps" in the menu.

## Install the app

You need a Mac with Apple silicon on macOS 14 or later, Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). The first build needs network access to fetch one package.

```sh
scripts/build-app.sh   # prints the path of the built YTPlayer.app
open build/Build/Products/Release/YTPlayer.app
```

There is no notarised download. The app is signed ad hoc and is meant to be built and run on your own Mac.

## Install the agent skill

The app does no searching. Your agent finds the videos with its own tools and hands their ids to the app; the skill ([`SKILL.md`](plugin/skills/ai-youtube-player/SKILL.md)) tells it how. The app must be built and running separately. In Claude Code:

```
/plugin marketplace add MateuszPaulski/ai-youtube-player
/plugin install ai-youtube-player@ai-youtube-player
```

Or by hand: `mkdir -p ~/.claude/skills && cp -R plugin/skills/ai-youtube-player ~/.claude/skills/`.

Then ask: "queue five videos about sourdough in YT Player". The agent searches with its own tools, takes the video ids, runs one `open -g` command and reports what it sent. You can also call the skill as `/ai-youtube-player:ai-youtube-player`.

Scripts and other agents can run the commands directly (single-quote the address):

```sh
open -g 'aiytplayer://add?url=ID1&url=ID2'    # add to the queue
open -g 'aiytplayer://play?url=ID1&url=ID2'   # play the first, queue the rest
```

## More

The native and music players depend on stream extraction, which YouTube can break or refuse at any time; the embed is the default and the dependable one. Decisions and details are in [ADR.md](ADR.md) and `docs/adr/`; a test build must not claim the real `aiytplayer` scheme, see [ADR-0005](docs/adr/0005-control-through-aiytplayer-url-scheme.md).

MIT. See [LICENSE](LICENSE); third-party licences are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). This project is not affiliated with, endorsed by or sponsored by YouTube or Google.
