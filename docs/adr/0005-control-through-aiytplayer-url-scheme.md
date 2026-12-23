# ADR-0005 — Control from scripts and AI agents through an aiytplayer:// URL scheme

Date: 2026-12-16
Status: proposed

## Context

The owner wants AI agents (and scripts) to push videos they found with their own search into the running app, for example "queue five videos about sourdough baking". The app has no way to receive anything from another process. Anything added must not need a second binary or a listening socket.

## Decision

The app declares the URL scheme `aiytplayer` (`CFBundleURLTypes`, in a partial `Sources/YTPlayer/Info.plist` that Xcode merges with the generated one). Any program that can run `open` can use it:

- `aiytplayer://add?url=…&url=…` adds every valid video to the end of the queue and never starts playback.
- `aiytplayer://play?url=…&url=…` plays the first valid video now, as if its link had been typed, and adds the rest to the end of the queue.
- Each `url` is a bare video id or any link `YouTubeURL.parse` accepts, percent-encoded when it carries a start time. Only the exact name `url` counts, compared after percent-decoding.
- Limits: a link over 8 KiB is ignored whole; at most 20 videos are taken from one link (repeated ids count once, extras are dropped); the queue's own limit of 100 applies on top.
- Unknown actions and parameters are ignored, and so is any address that is not a bare `add` or `play` (a path, user info, a port, a fragment or a percent-encoded host), so parameters can be added later without breaking old callers. The scheme must be `aiytplayer` or `aiytplayer-dbg`, because `open -a <app> <any URL>` reaches the app with schemes it does not declare.
- The channel is one-way: nothing is read back and nothing confirms success.
- The links arrive in `AppDelegate.application(_:open:)`; the delegate owns the model. The handler does no window or activation work. A link that holds no valid video is ignored and logged without its text.
- Smoke runs ignore links from other apps. Their `-openURL` argument runs the same parser and model path, so the smoke checks cover the parser and the model, not delivery.
- A build that is not the owner's must declare `aiytplayer-dbg` (`scripts/build-app.sh YTP_URL_SCHEME=aiytplayer-dbg PRODUCT_BUNDLE_IDENTIFIER=local.yt-player.YTPlayer.dbg`), because LaunchServices picks one handler per scheme and every built bundle that declares it is a candidate.
- Both actions are allowed. A menu switch "Allow Links from Other Apps" (default on) turns every link off; quitting is not an off switch, because the next link starts the app again. A `play` link less than 5 s after the previous honoured one is treated as `add`. "Add only" would be a partial mitigation: it removes interruption and playback from idle, not queue filling or a pushed video playing after the current one.

Title lookups for pushed items are the queue's own: one at a time, at least 0.75 s apart, none for a video whose title is already in the queue, none after YouTube answers 429 until the app is restarted, never retried.

Rejected:

- An MCP server: a second binary over the same inter-process channel.
- A local HTTP server: a listening socket and the `network.server` entitlement.
- AppleScript: an `NSAppleEventsUsageDescription` prompt for every caller, and more surface.

## Consequences

- The scheme and the parameter names are a public contract that agents and the bundled skill depend on. Renaming them breaks callers, hence this record.
- Any app on the Mac, and any web page after the browser's own confirmation, can queue or play YouTube videos; nothing can read the queue. The worst case is unwanted playback: a `play` link from idle or from a cold launch starts unmuted (full volume in the native and music players, the embed at its own level), it replaces the video being watched (which is lost), and each `play` link in the native or music player costs a stream extraction (`play` links are paced at 5 s; auto-advance through pushed videos is not). A queue filled to 100 is also possible; its titles are looked up slowly. The menu switch (default on) is the off switch; a confirmation banner for `play` is the next step if a drive-by is ever seen.
- LaunchServices picks one handler per scheme, so a throwaway or test build that kept the plain scheme could take links meant for the installed app.
- The app comes forward only if the caller lets it (`open -g` keeps it in the background); a link opened without `-g` or clicked in a browser lets LaunchServices bring it forward.
- Checked by hand on macOS 27 on 2026-12-16 (macOS 14 to 26 were not run): the links reach `application(_:open:)` under SwiftUI's delegate adaptor, `open -g` works into a running app and into a cold start for both `add` and `play`, the front app never changed, and a foreign `https://` address handed over with `open -a` is logged as ignored and changes nothing. Delivery, cold launch (`add` and `play`, window present) and unchanged focus were re-checked on commit 07019d1 on macOS 27 on 2026-12-16; a link clicked in another app or a browser was not.
- The `Window` scene declines external events (`.handlesExternalEvents(matching: [])`), because otherwise SwiftUI rebuilt the window's content for every URL event and the video that was playing reloaded. A link therefore never rebuilds the window.
- The skill is distributed through a marketplace manifest in this repository (`.claude-plugin/marketplace.json`, with the plugin in `plugin/`, so only that folder is installed; adding the marketplace still clones the whole repository).
- Removing it means deleting `LinkCommand`, `PlayPacing`, `Info.plist` and its settings, `application(_:open:)`, the menu switch, the `Window` modifier above, the skill and its plugin and marketplace manifests, and the README section.

**Correction (2026-12-16).** Title lookups are now shared by the queue and History (none for a video already titled in either list), every started video gets at most one lookup for its History row, and a `play` link's replaced video stays in History. A link sender can now also push rows out: a full queue drops its oldest played rows on an add, and History keeps the newest 100; and each honoured `play` link costs one title lookup.

**Correction (2026-12-17).** The bundle id is now `pl.com.c1.ytplayer` (ADR-0007); a test build uses `PRODUCT_BUNDLE_IDENTIFIER=pl.com.c1.ytplayer.dbg`.

**Correction (2026-12-22).** Links take a `playlist` parameter for named playlists kept in the app ([ADR-0013](0013-playlists-kept-in-the-app-filled-by-add-only-links.md)). Through a playlist, one link can queue up to 100 videos, past the 20 above, and such a link needs no video. A playlist link that cannot be used as sent is ignored whole, never treated as a plain `add` or `play`.

**Correction (2026-12-23).** A video started by a link is kept over a quit like any other: it reopens paused at every launch after a normal quit until another video is played or it finishes or fails, and each such launch contacts YouTube for it ([ADR-0014](0014-come-back-to-the-video-on-screen-paused.md)).
