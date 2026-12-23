# ADR-0003 — Native playback through stream extraction, as a trial next to the embed

Date: 2026-12-15
Status: proposed

## Context

The owner wants a bare player with no web view. ADR-0001 rejected extracting stream URLs because it breaks YouTube's terms of service and breaks whenever YouTube changes its internals. That is still true. This record reopens the question as a trial: a second player next to the embed, switchable at any time, so both can be tried and one deleted later. ADR-0002 made players swappable behind `PlayerBackend`.

## Decision

A native player, `NativeVideoBackend`, plays the video in an `AVPlayer` inside an AppKit view.

- The stream address comes from YouTubeKit 0.4.12, pinned by commit (the 0.4.12 tag) in `project.yml` and checked again in `scripts/check-packages.sh` (run by the build script and CI). `StreamExtractor.swift` is the only file that imports it.
- Extraction is local only. The library's remote mode, which sends video ids to a third-party server, is never used.
- The app asks only for the HLS manifest (`livestreams`). That skips about four seconds of JavaScript signature solving that the full stream list needs, and AVPlayer plays the manifest as it is. Only when a video has no manifest does the extractor read the full stream list and take the muxed 360p stream (itag 18), and it logs that the slow path ran.
- No `allow-jit` entitlement; the entitlements stay `app-sandbox` and `network.client`.
- The embed stays the default. `-player embed|native` and a Player menu choose between them; an unknown value means the embed.

## Consequences

- This works against YouTube's Terms of Service. It can break whenever YouTube changes its internals, and the library may need an update, or may stop working, before it is fixed.
- No ads and no YouTube overlays. Quality adapts to the window and the connection (H.264/AAC); the largest picture seen in testing was 854x480, in a small window.
- Start takes about 3 seconds as measured: about 1.5 seconds to read the stream address (fetching the watch page is the floor), then 1 to 1.5 seconds until the first frame.
- Only one of the YouTube client profiles the library uses returns the HLS manifest. If that changes, the adapter drops to 360p until the library catches up.
- Stream URLs are tied to the requesting IP address and expire after about six hours.
- YouTube bot-checks requests that look non-standard, so the app sends only what the library sends. Every start, and every switch to native, reads the stream address again; the stream address is never cached.
- Some videos (age-restricted, private, members-only) will not play natively; the app shows an error and returns to the URL field.
- The YouTubeKit licence and the licences of the JavaScript it bundles ship in `THIRD_PARTY_NOTICES.md`.
- If the trial ends in favour of the embed, deleting the native player means removing the native backend, driver and extractor files with the pure helpers and tests that only they use, the `native` case with its factory arm, the Player picker and `-player`, `ownsContentClick`, the package entry, the pin check and the notices file.

**Correction (2026-12-23).** The embed uses `ownsContentClick` too ([ADR-0002](0002-own-controls-behind-player-backend.md)), so removing the native player no longer means removing it.
