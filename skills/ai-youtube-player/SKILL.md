---
name: ai-youtube-player
description: Queue or play YouTube videos in the YT Player app on this Mac. Use when the user asks to queue, add or play videos about a topic in YT Player (e.g. "queue some videos about sourdough in YT Player"), or hands over YouTube links to play there.
---

# AI YouTube Player

The app does no searching. You find the videos with your own tools and push the links with one shell command.

## Find
- Use your own web search. Default to 5 videos unless the user gives a number.
- Keep only single-video links: `youtube.com/watch?v=…`, `youtu.be/…`, `youtube.com/shorts/…`. Skip channels, playlists and search pages.
- Make sure each result is a video page, not a list or channel.

## Push (one call, in the order to watch)
- Add to the queue (the default): `open -g 'aiytplayer://add?url=aqz-KE-bpKQ&url=jNQXAC9IVRw'`
- Play now, and queue the rest, only when the user asked to start watching now: `open -g 'aiytplayer://play?url=…&url=…'`
- Each `url` is a bare 11-character video id (no encoding needed) or a full link percent-encoded, e.g. `python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1],safe=""))' 'https://youtu.be/ID?t=90'`. Keep a start time only via a full link.
- Single-quote the whole address, or the shell treats `&` as a command separator.
- `-g` keeps the app in the background; if YT Player is not running, `open` starts it.

## Limits
- 20 videos per call (extras are dropped; a repeated video counts once), 100 in the queue, 8 KiB per address (a longer one is ignored whole). Values that are not YouTube video links are skipped silently.
- One-way: the app sends no reply, so `open` cannot tell you whether a value was skipped, and nothing reads the queue back.
- `add` never starts playback by itself. While a video plays, the queue continues on its own when it ends. With nothing on screen the user clicks a row; after a video has already ended they press Next. Use `play` if the user wants to watch now.
- If `open` reports that no application can open the URL, YT Player is not installed on this Mac.

## Report back
List the titles and links you queued, in order, and say whether you used add or play.
