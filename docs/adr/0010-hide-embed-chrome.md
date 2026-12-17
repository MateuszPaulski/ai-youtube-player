# ADR-0010 — Hide the embed's bottom row and title bar with a stylesheet, and draw the title ourselves

Date: 2026-12-17
Status: proposed

## Context

ADR-0002 draws the app's own control bar over the bottom of the embed and says YouTube's branding, overlays and ads stay. With `controls: 0` YouTube still draws a row along the bottom edge: a "More videos" button (which opens a shelf of related videos), a "Watch on YouTube" logo link and a share button. They sit under the app's control bar and collide with it. At the top it draws a title bar (video title, channel name, channel avatar), a second copy of what the app's own title label already shows in the native and music players. No player parameter turns any of this off: `rel: 0` is already set and `modestbranding` no longer does anything.

## Decision

A `WKUserScript` is injected into every frame of the web view (`forMainFrameOnly: false`), the app's own page and any third-party frame included, in an isolated client content world, `WKContentWorld.defaultClient`, so it shares no globals with YouTube's page script. The DOM is shared, though: YouTube's script could see and remove the injected `<style>`, and the only effect would be that its UI reappears. The script acts only where `location.hostname` is `www.youtube.com` and the path starts with `/embed/`, which is the embed frame; everywhere else it reads those two properties and does nothing. In the embed frame it adds one `<style>` with `display: none !important` for:

- `.fullscreen-watch-next-entrypoint-wrapper`, the "More videos" button;
- `.watch-on-youtube-button-wrapper`, the "Watch on YouTube" logo link;
- `.ytFullscreenVideoRecommendationsHost`, the related-videos shelf that button opens (the only child of `.fullscreen-controls`, which stays, empty and below the visible area);
- `.action-menu-engagement-buttons-wrapper`, the share button's own wrapper (it holds nothing else);
- `.ytmVideoInfoHost`, the `embedded-player-video-details` element at the top: title, channel name and channel avatar, nothing else.

The `player` script-message handler is registered in the page world, so it is reachable from page script in every frame, YouTube's and any ad frame included. The content world does not protect it. The only barrier is the main-frame guard in `userContentController(_:didReceive:)`, which ignores every message that does not come from the main frame, together with the navigation policy that keeps the main frame on the app's own page.

The app's own title label, which the native and music players already drew, is now drawn for the embed too, so `PlayerKind.showsTitle` is gone. Its text comes from the History row that the oEmbed lookup fills, the same for every player; nothing about it depends on the embed.

The selectors were read from the live embed DOM (the current "modern" player with `ytm*` and `ytSpec*` classes), not taken from older player builds.

Seen and left visible (paused with hover, playing with hover, and at the end of a video): the video, the big centre play/pause button, the replay button that YouTube shows at the end of a video (a black frame with a replay icon), and the empty containers around the hidden parts (`.fullscreen-action-menu`, `.quick-actions-wrapper`, `.fullscreen-controls`, `.ytwPlayerTopControlsTitleWrapper`). The related-videos shelf is laid out below the bottom edge of the embed (it starts at the frame's height), so it was never visible in any of these states, hidden or not; opening it by script dims the video and shows a close X, with or without the stylesheet.

Not targeted, and not observed because they cannot be forced: ads and their Skip button, consent and sign-in dialogs, error messages. The stylesheet has no rule for any of them, but that is an intent, not something checked. Nothing is removed, no click or request is intercepted: only CSS.

## Consequences

- This amends ADR-0002's sentence that YouTube's overlays stay.
- It goes further against YouTube's Required Minimum Functionality than ADR-0002 did: ADR-0002 only covered the player with our own bar, this alters the player's own UI. The owner accepts that for a personal tool.
- The selectors are tied to YouTube's current markup. When YouTube renames them they stop matching without any error, and the overlays and YouTube's title bar reappear (next to the app's label, so the title shows twice); the fix is to read the live DOM again and update the five selectors. Nothing in the smoke run detects this.
- The selectors name the buttons and the title component, not the containers around them, so something else YouTube puts in those containers is not hidden.
- The embed's title is the one looked up from oEmbed, so until that lookup answers (or if it never does) the embed shows no title at all, where it used to show YouTube's.
- The title label is keyed to the video the app asked for. If the embed ever switched to another video by itself, the label would keep the old title, and YouTube's own title, which would have shown the change, is hidden. At the end of a video the embed shows only a replay button for the same video; no tile, autoplay or other way to start a different video was seen.
- Removing it means deleting `hideEmbedChrome` and its `addUserScript` call in `EmbedBackend`, and restoring `showsTitle`.
