# ADR-0001 — Play video through the official YouTube embed in WKWebView

Date: 2026-12-15
Status: accepted

## Context

The app has to show a YouTube video, given its URL, in its own window. Two routes exist: embed YouTube's own player, or extract the raw stream URLs and play them in a native player.

## Decision

We embed YouTube's IFrame player in a `WKWebView`. The page is loaded with `loadHTMLString` and an https base URL derived from the bundle identifier (`https://local.yt-player.ytplayer/`), which YouTube receives as the Referer and origin; the same value is passed as the player's `origin` and `widget_referrer`. Player events reach Swift through a script message handler.

Rejected: extracting stream URLs (yt-dlp style) and playing them in `AVPlayer`. It gives a bare player without ads, but it breaks YouTube's terms of service and breaks whenever YouTube changes its internals.

## Consequences

- YouTube's own controls, branding and ads stay.
- Videos whose owner disabled embedding cannot play; the app reports this and returns to the URL field.
- Playback needs the network; there is no offline mode.
- The app sandbox needs the `network.client` entitlement, otherwise the web view stays blank.

**Correction (2026-12-17).** The bundle id is now `pl.com.c1.ytplayer` (ADR-0007), so the base URL, `origin` and `widget_referrer` are `https://pl.com.c1.ytplayer/`.
