# ADR-0010 — Hide the embed's bottom row and title bar with a stylesheet injected into the embed frame, and draw the title ourselves

Date: 2026-12-17
Status: proposed

## Context

ADR-0002 draws the app's own control bar over the bottom of the embed and says YouTube's branding, overlays and ads stay. With `controls: 0` YouTube still draws a row along the bottom edge: a "More videos" button (which opens a shelf of related videos), a "Watch on YouTube" logo link and a share button. They sit under the app's control bar and collide with it. At the top it draws a title bar (video title, channel name, channel avatar), a second copy of what the app's own title label already shows in the native and music players. No player parameter turns any of this off: `rel: 0` is already set and `modestbranding` no longer does anything.

## Decision

A `WKUserScript` runs in the embed's cross-origin frame (`forMainFrameOnly: false`) in an isolated client content world, `WKContentWorld.defaultClient`, so it shares no globals with YouTube's page script. It acts only when `location.hostname` is `www.youtube.com` and the path starts with `/embed/`; in the app's own page it does nothing. It adds one `<style>` with `display: none !important` for:

- `.fullscreen-watch-next-entrypoint-wrapper`, the "More videos" button;
- `.watch-on-youtube-button-wrapper`, the "Watch on YouTube" logo link;
- `.fullscreen-controls`, the related-videos shelf that button opens;
- `.action-menu-engagement-buttons-wrapper`, the share button's own wrapper (it holds nothing else);
- `.ytmVideoInfoHost`, the `embedded-player-video-details` element at the top: title, channel name and channel avatar, nothing else.

The `player` script-message handler is registered in the page world, so the script's client world has no handle to it; messages that YouTube's own script in the iframe could post to it are still dropped, because `userContentController(_:didReceive:)` ignores every message that does not come from the main frame.

The app's own title label, which the native and music players already drew, is now drawn for the embed too, so `PlayerKind.showsTitle` is gone. Its text comes from the History row that the oEmbed lookup fills, the same for every player; nothing about it depends on the embed.

The selectors were read from the live embed DOM (the current "modern" player with `ytm*` and `ytSpec*` classes), not taken from older player builds.

Deliberately left visible: ads and their Skip button, consent and sign-in dialogs, error messages, the video, the big centre play button, and the end screen elements. The containers around the hidden parts (`.fullscreen-action-menu`, `.quick-actions-wrapper`, `.ytwPlayerTopControlsTitleWrapper`) stay, empty. None of these is targeted; ads, consent and error states were not observed in testing. The shelf's own items are shaped like end-screen items, so if YouTube shows that shelf at the end of a video it is hidden too. Nothing is removed, no click or request is intercepted: only CSS.

## Consequences

- This amends ADR-0002's sentence that YouTube's overlays stay.
- It goes further against YouTube's Required Minimum Functionality than ADR-0002 did: ADR-0002 only covered the player with our own bar, this alters the player's own UI. The owner accepts that for a personal tool.
- The selectors are tied to YouTube's current markup. When YouTube renames them they stop matching without any error, and the overlays and YouTube's title bar reappear (next to the app's label, so the title shows twice); the fix is to read the live DOM again and update the five selectors. Nothing in the smoke run detects this.
- The selectors name the buttons and the title component, not the containers around them, so something else YouTube puts in those containers is not hidden.
- The embed's title is the one looked up from oEmbed, so until that lookup answers (or if it never does) the embed shows no title at all, where it used to show YouTube's.
- Removing it means deleting `hideBottomOverlays` and its `addUserScript` call in `EmbedBackend`, and restoring `showsTitle`.
