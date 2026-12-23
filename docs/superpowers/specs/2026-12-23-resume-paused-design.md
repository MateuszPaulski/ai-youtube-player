# Come back to the video that was on screen, paused — design

Date: 2026-12-23
Status: behaviour approved by the owner in chat on 2026-12-23; this text awaits review

## Intent and why

An update quits and relaunches the app, and the video that was playing is gone. The owner asked to get back to it, and then chose: "load the same file within the same time but not playing, paused".

## Approved behaviour

After any restart (a normal quit, or an update that relaunches the app) the app comes back to the video that was on screen, at the same position, always paused. Nothing plays by itself.

- Kept on quit: the video, its position, volume and mute, and its place in the queue.
- On launch that video opens at the same spot, paused. Pressing play continues, and the queue carries on from there (auto-advance, Next).
- The start screen appears instead when no video was open at quit, or when the last one had finished.
- If a link opens the app and asks it to play something, that plays instead.

Told to the owner and accepted: each launch with a saved video contacts YouTube before play is pressed; after a crash or a force-quit the start screen is fine; 1.3 saves nothing, so the update from 1.3 still opens the start screen.

## Approaches

| Approach | Verdict |
| --- | --- |
| Save on every quit, come back paused | **Chosen.** One rule for quit and update, and no surprise sound |
| Play by itself after an update only (Sparkle's `updaterWillRelaunchApplication` and an expiry) | Rejected by the owner |
| Play by itself after every quit | Rejected by the owner |
| Reopen the top History row | Rejected by the owner: a History row has no position |

## The trial (2026-12-23)

A throwaway WKWebView program loaded the app's own page, with the same player parameters and stylesheet, in a transparent window. A probe on the `<video>` element inside the embed recorded what really played. Playback was muted twice (`mute:1` and WebKit's page mute). One extra run, never played, had no `mute:1`, to cover the ordinary unmuted case. Videos: `aqz-KE-bpKQ` (635 s) at 0 and 120, `M7lc1UVf-VE` (1,344 s) at 500 and 5,000, and two live streams.

| Way of loading | Result |
| --- | --- |
| `autoplay:0`, `start:N`, no `playVideo()` | **Chosen.** State 5 (cued) at `ready`, which came within 1.6 s. No media is loaded and no `play` event fires, so there is nothing to hear |
| `cueVideoById` in `onReady` | The same picture and numbers, one more step |
| Muted play, pause at the first PLAYING, unmute | Shows the real frame at N, but it really plays for a moment. An ad would come in that moment, and the mute has to be undone |

With the chosen way:

- **Picture:** YouTube's thumbnail with its red play button, not black and not the frame at N. None of the overlays that ADR-0010 hides was showing.
- **Numbers while cued:** `getCurrentTime()` is N and `getDuration()` is right (0 for a live stream). `ready` arrives, so the load watchdog stops. No state event fires, so the app must set `isPaused` itself.
- **Play:** `playVideo()` and a click on the video, in the middle and near a corner, all started at N. For 0.1 to 0.2 s in between (longer for a live stream) the page reports time 0, which must not reach the slider.
- **`seekTo` while cued starts playback.** `cueVideoById({videoId, startSeconds})` moves the spot and stays silent, also three times within 0.2 s, and play then starts there.
- **Volume** set while cued sticks.
- **N past the end** plays from 0.
- **Live:** the position is the time since the broadcast began. A spot inside the rewindable window is found again, and one beyond it plays live. At the live edge the time is up to 1 s past the duration.
- **A video that can't be played** reports error 150 while cued, without play being pressed.

`AVPlaybackDriver`, unchanged, was run with `isPaused` set before `load`, on Apple's HLS test stream at 0 and 100. `ready` came, the time and duration were right, the layer had a picture, a seek stayed paused, and play started at the spot.

`NSRunningApplication.terminate()`, which Sparkle's installer calls, reached `applicationWillTerminate` in a small AppKit app. `kill -TERM` did not.

**The design below, as a throwaway prototype in the real app** (scratch worktree, test identity, saved point muted, window transparent, events posted only to its own process):

- All three players came up paused at 120.5 s with the right duration, volume and mute, `ready` arrived and PLAYING never did. Two restarts without playing kept 120.5. `lists.json` did not change.
- The space key started each player at the spot, also when pressed before the embed had loaded. The slider never showed 0. Two arrow presses before play moved the embed to 130.5, still paused.
- Embed to native and back, before play, stayed paused at 120.5.
- Closing the window saved the same point as a quit event.
- A play link sent to the running app replaced the video and kept its volume and mute; the next launch came back to that video at 7.9 s.
- An add link that opened the app with `open -g` was queued, and the restored point was saved again at quit. No player loaded in the 7 s it ran: the log has neither a `load` line nor the `clipboard watch=` line that the window's content writes, so the window apparently did not appear. Whether 1.3 does the same was not checked.

**Not verified:** a click that goes through `PlayerInputMonitor` (posted clicks had no effect in that inactive window, on a playing video either); how the paused native and music players look with YouTube's own streams; the unmuted app; a play link that opens the app, and whether the window then appears by itself; no network; a real Install and Relaunch; pre-roll ads. The plan's last task checks these in the app, except ads, which cannot be forced.

## Design

### Where it is kept

A separate file, `resume.json`, beside `lists.json`:

`{"version":1,"id","start","position","volume","muted","row"}`

It is written on quit only, and read and deleted at the next launch, before anything uses it. So it exists only between a quit and the next launch. Nothing goes stale, a crash leads to the start screen, and a video that crashed the app cannot do it at every launch.

Why not an optional field in `lists.json`:

- `lists.json` is decoded whole, so a wrong type in the new field would cost the queue and History unless it got its own lenient decoding.
- The entry would need its own rules for the "nothing changed, skip the write" gate and for when it is removed.
- An older build ignores an unknown field and drops it at its next write. It never opens `resume.json`. If you go back to 1.3 and later update again, that old video opens once, paused. That is acceptable.

The file is input. A file that is over 4 KiB, not JSON of this shape, of another version or with an invalid video id gives the start screen. A `start` or `position` outside 0 to 1,000,000,000 becomes 0, and a volume outside 0...1 becomes 1. The queue and History are never affected.

### Finding the queue row again

Row ids are reassigned at launch, but the order is kept. `row` is the row's index. At launch it counts only if the row at that index holds the same video, which also tells duplicates apart. Otherwise the video opens with no row, and Next counts from the top, as it does today when the current row has been removed.

### When it is captured

In `applicationWillTerminate`, which a normal quit, closing the last window and Sparkle's Install and Relaunch all reach. Saving only then is enough, because the file is written regardless of whether the lists changed.

Closing the window can tear the player down before that. The order does not matter: the model keeps a reference to the `PlaybackState` of the loaded player, and no backend's `tearDown` changes its values.

| At quit | Saved |
| --- | --- |
| Playing or paused | The current position |
| Still loading | The spot it was loading at. Every backend now sets `currentTime` on load; the embed did not |
| Restored and never played | The same position again |
| Less than 1 s from the end, not finished | The video's own start time (`PlaybackRules.resumeTime`, as a player switch does) |
| Finished: ENDED was reported, it has not played again and the time is still within 5 s of the end | Nothing |
| Live stream | The position; at the live edge the start time, which plays live |
| Failed, or nothing opened | Nothing. Only a failure leads from a video back to the start screen |
| The panel is open over the video | The video, as above; the panel is not restored |

"Finished" needs the ENDED report, because at a live edge the time alone looks like the end.

### Opening it paused

- `Play` gains `resume`, the saved point it was made from. The model makes that play without `start()`, so History is not touched, no panel opens or closes, and `lists.json` is not rewritten. The clipboard watcher only reacts to changes after launch, so it offers nothing by itself; copying the restored video offers nothing either.
- `PlayerStart` gains `paused`. The session sets it for a play with `resume` until that play first reaches PLAYING. So switching the player before play keeps it paused. Today a switch starts a paused video; that stays as it is for every other case.
- The stored Player preference picks the player, as for any video.
- Paused pins the control bar and the title, from the first moment. The play button, the space key and a click on the video start it.
- **Embed:** `autoplay:0` and no `playVideo()`. Until the first PLAYING, the app's own position counts and the page's time is ignored, and the play button shows what was asked for; a pause or end that the page reports takes that back. Until then, a seek uses `seekTo` while play is asked for and re-cues otherwise. Until then, too, a plain click on the video is the app's while play is not asked for, so it plays the same way the button does. The page has no player yet while it loads, so play pressed then is carried out at `ready`. A seek while loading is ignored.
- **Native and music:** `isPaused` is set before `load`, which the driver already honours.

### Links at launch

A play link replaces the restored video, whichever comes first, because the model has one `phase` and the session one backend. If the link comes first, the restored video never loads and the link's video starts at full volume, as today. If the restored video had already loaded, it is torn down, still silent, and its volume and mute carry over, as they do today between videos. An add link only queues. `-url` also wins over the restored video.

### Smoke runs

Unchanged. They neither read nor write `resume.json`, with or without `-store`, because a smoke run always has a `-url`.

## Errors

- The restored video fails to load (offline, removed, blocked): the start screen with today's message. Its position is then gone; the video is still in History.
- The file cannot be written: `resume save failed` in the log, and the next launch opens the start screen.
- An address the native player read hours earlier can expire while paused, as after any long pause today.

## Privacy

The file holds the id, position, volume and queue place of one video, in the app's container. Clear History does not remove a video that is on screen, so it is saved at quit like any other. A launch with a saved video contacts YouTube, or Google's stream servers, before play is pressed; the README will say so. The log gets the video id, as today, and whether the queue row was found, never the position.

## Testing

Unit tests cover the file and its checks, and the model's capture and restore, in a temporary folder without network or player. The smoke runs of all three players show that ordinary starts are unchanged. The restored start itself is checked in a real build with a test identity and a muted saved video, and a person checks the clicks, the keys and one real update.

## Records

A new ADR-0014. ADR-0006 gets a correction, because it says "Nothing starts at launch; no row is current".

## Out of scope

A setting, saving while the app runs, a resume button, positions for other videos, and restoring the open panel or playlist.
