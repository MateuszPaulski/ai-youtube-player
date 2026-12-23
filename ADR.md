# Architecture decisions

Hard-to-reverse decisions, one record per file in `docs/adr/`.

| ADR | Date | Status | Decision |
| --- | --- | --- | --- |
| [ADR-0001](docs/adr/0001-youtube-embed-in-wkwebview.md) | 2026-12-15 | accepted | Play video through the official YouTube embed in WKWebView |
| [ADR-0002](docs/adr/0002-own-controls-behind-player-backend.md) | 2026-12-15 | accepted | Own control bar over the embed, behind a PlayerBackend protocol |
| [ADR-0003](docs/adr/0003-native-playback-via-stream-extraction.md) | 2026-12-15 | proposed | Native playback through stream extraction, as a trial next to the embed |
| [ADR-0004](docs/adr/0004-music-player-audio-only-stream.md) | 2026-12-15 | proposed | Music player: audio-only stream through the slow extraction path, as a trial |
| [ADR-0005](docs/adr/0005-control-through-aiytplayer-url-scheme.md) | 2026-12-16 | proposed | Control from scripts and AI agents through an aiytplayer:// URL scheme |
| [ADR-0006](docs/adr/0006-queue-and-history-kept-in-a-json-file.md) | 2026-12-16 | proposed | Queue and History are kept in a JSON file in the app's container |
| [ADR-0007](docs/adr/0007-developer-id-releases-from-ci.md) | 2026-12-17 | proposed | Releases signed with the owner's Developer ID and notarised in CI on a version tag |
| [ADR-0008](docs/adr/0008-ad-hoc-releases-until-developer-id.md) | 2026-12-17 | proposed | Releases are signed ad hoc until a Developer ID exists |
| [ADR-0010](docs/adr/0010-hide-embed-chrome.md) | 2026-12-17 | proposed | Hide the embed's bottom row and title bar with a stylesheet, and draw the title ourselves |
| [ADR-0011](docs/adr/0011-music-player-keeps-headers-bounds-audio.md) | 2026-12-17 | proposed | Music player: box headers kept and audio bounded in memory, the network read during playback |
| [ADR-0012](docs/adr/0012-updates-through-sparkle-signed-in-ci.md) | 2026-12-18 | proposed | Updates through Sparkle, signed in CI |
| [ADR-0013](docs/adr/0013-playlists-kept-in-the-app-filled-by-add-only-links.md) | 2026-12-22 | proposed | Playlists kept in the app, filled by add-only links |
| [ADR-0014](docs/adr/0014-come-back-to-the-video-on-screen-paused.md) | 2026-12-23 | proposed | Come back to the video on screen, paused |
