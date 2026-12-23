# ADR-0014 — Come back to the video on screen, paused

Date: 2026-12-23
Status: proposed

## Context

An update quits and relaunches the app, and the video on screen was gone afterwards, as after any quit: only the queue and History were kept (ADR-0006). The owner asked to get back to it and chose: "load the same file within the same time but not playing, paused".

## Decision

- After a normal quit, an update's relaunch included, the next launch opens the video that was on screen, at the same position and paused. Nothing plays by itself. A video that had finished or failed is not reopened.
- Rejected by the owner: playing by itself after an update only; playing by itself after every quit; reopening the top History row, which has no position.
- One file, `resume.json`, beside `lists.json`, shaped `{"version":1,"id","start","position","volume","muted","row"}`. It is written on quit only, and read and deleted at the next launch, so nothing goes stale, a crash leads to the start screen, and a video that crashed the app cannot do it at every launch. The file is input, checked as a saved row is; one that cannot be used is not used, is deleted like any other, and costs the queue and History nothing.
- Not a field in `lists.json`: that file is decoded whole, so a wrong type in the new field would cost the queue and History unless it got its own lenient decoding; the field would need its own rules for when it is removed and for the skipped write when the lists have not changed; and an older build would drop it at its next write.
- Embed: `autoplay:0` with `start`, and no `playVideo()`. The picture is YouTube's thumbnail with its red play button, not the frame at the saved time. Until the video first reports PLAYING, the app's position stands and the page's time is ignored. Until then, while play is not asked for (before the first press, or after a pause), a seek cues the video again with `cueVideoById`, because `seekTo` starts playback, and a click on the video is the app's too (ADR-0002), so it starts the video as the button and the space key do.
- Rejected for the embed: muted play, pause at the first PLAYING, unmute. It shows the real frame, but the video really plays for a moment, an ad would come in that moment, and the mute has to be undone.
- Native and music players: they are marked paused before they load, and `AVPlaybackDriver` then does not start them.

## Consequences

- A launch with a saved video contacts YouTube, and in the native and music players Google's stream servers, before play is pressed.
- The position is lost on a crash, a force-quit or `kill -TERM`, and when the restored video fails to load (offline, removed, blocked), because the file is already deleted by then.
- The video's id, position, volume, mute and queue row are on disk from a quit to the next launch (readable by your user account and by backups). Clear History does not remove the video on screen, so it is saved like any other.
- A video started by a link (ADR-0005) is kept like any other: it reopens paused at every launch after a normal quit until another video is played or it finishes or fails, and each such launch contacts YouTube for it.
- 1.3 saves nothing, so the update from 1.3 still opens the start screen. Going back to 1.3 leaves a saved point unread; update again and that old point opens once, paused.
- Removing it means deleting `ResumePoint.swift`, `Play.resume`, `PlayQueue.item(at:for:)`, `PlayerStart.paused` and what the three players do with it, the resume code in `PlayerModel` and `PlayerSession`, their tests and doc text, and calling `saveNow` on quit again; a file left in a container stays unless deleted.
