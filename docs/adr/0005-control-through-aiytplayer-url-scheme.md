# ADR-0005 — Control from scripts and AI agents through an aiytplayer:// URL scheme

Date: 2026-12-16
Status: proposed

## Context

The owner wants AI agents (and scripts) to push videos they found with their own search into the running app, for example "queue five videos about sourdough baking". The app has no way to receive anything from another process. Anything added must not need a second binary or a listening socket.

## Decision

The app declares the URL scheme `aiytplayer` (`CFBundleURLTypes`, in a partial `Sources/YTPlayer/Info.plist` that Xcode merges with the generated one). Any program that can run `open` can use it:

- `aiytplayer://add?url=…&url=…` adds every valid video to the end of the queue and never starts playback.
- `aiytplayer://play?url=…&url=…` plays the first valid video now, as if its link had been typed, and adds the rest to the end of the queue.
- Each `url` is a bare video id or any link `YouTubeURL.parse` accepts, percent-encoded when it carries a start time. Only the exact name `url` counts.
- Limits: a link over 8 KiB is ignored whole; at most 20 videos are taken from one link (repeated ids count once, extras are dropped); the queue's own limit of 100 applies on top.
- Unknown actions, paths and parameters are ignored, so parameters can be added later without breaking old callers. The scheme must be `aiytplayer` or `aiytplayer-dbg`, because `open -a <app> <any URL>` reaches the app with schemes it does not declare.
- The channel is one-way: nothing is read back and nothing confirms success.
- The links arrive in `AppDelegate.application(_:open:)`; the delegate owns the model. The handler does no window or activation work. A link that holds no valid video is ignored and logged without its text.
- Smoke runs ignore links from other apps. Their `-openURL` argument runs the same parser and model path, so the smoke checks cover the command path.
- A build that is not the owner's must declare `aiytplayer-dbg` (`scripts/build-app.sh YTP_URL_SCHEME=aiytplayer-dbg PRODUCT_BUNDLE_IDENTIFIER=local.yt-player.YTPlayer.dbg`), because LaunchServices picks one handler per scheme and every built bundle that declares it is a candidate.
- Both actions are allowed, with no switch. "Add only" would not be a mitigation: an added video also plays, from a caller-chosen link, once the current one ends.

Title lookups for pushed items are the queue's own: one at a time, at least 0.75 s apart, none for a video whose title is already in the queue, none after YouTube answers 429 or 403 until the app is restarted, never retried.

Rejected:

- An MCP server: a second binary over the same inter-process channel.
- A local HTTP server: a listening socket and the `network.server` entitlement.
- AppleScript: an `NSAppleEventsUsageDescription` prompt for every caller, and more surface.

## Consequences

- The scheme and the parameter names are a public contract that agents and the bundled skill depend on. Renaming them breaks callers, hence this record.
- Any app on the Mac, and any web page after the browser's own confirmation, can queue or play YouTube videos; nothing can read the queue. The worst case is unwanted playback, or a queue filled to 100 whose titles are looked up slowly. If an off switch is wanted, the fallback is a menu toggle "Allow Links from Other Apps", on by default.
- LaunchServices picks one handler per scheme, so a throwaway or test build that kept the plain scheme could take links meant for the installed app.
- The app comes forward only if the caller lets it (`open -g` keeps it in the background); a link opened without `-g` or clicked in a browser lets LaunchServices bring it forward.
- That AppKit delivers the links to `application(_:open:)` under SwiftUI's delegate adaptor, and that nothing raises the window, are checked by hand. If the delegate is never called, the fallback is `.onOpenURL` on `ContentView` with `.handlesExternalEvents(matching: [])` on the scene.
- Removing it means deleting `LinkCommand`, `Info.plist` and its settings, `application(_:open:)`, the skill and the README section.
