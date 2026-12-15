# ADR-0004 — Music player: audio-only stream through the slow extraction path, as a trial

Date: 2026-12-15
Status: proposed

## Context

ADR-0003 added a native player that plays the HLS manifest, and states that the app "asks only for the HLS manifest" and "sends only what the library sends". The owner now wants a third player, used only for music, that shows live spectrum bars instead of a picture. Reading the audio takes the audio-only stream, which is not in the manifest, and AVPlayer can tap decoded audio only for a progressive file, never for HLS. That contradicts both statements, and records are never rewritten, so this one supersedes them for the music player only.

## Decision

A third player, `MusicBackend`, next to `embed` and `native`, behind the same `PlayerBackend` protocol and the same control bar, keys and window.

- The source is the audio-only AAC stream (itag 140), read through YouTubeKit's `streams` with local extraction only, never the remote mode. That path solves YouTube's JavaScript signature in the library's interpreter, so it needs no `allow-jit` entitlement; the entitlements stay `app-sandbox` and `network.client`. No fork of the library and no direct requests of our own to YouTube's player endpoints.
- AVPlayer reads the file through a resource loader (`RangeLoader`). Left alone AVPlayer reads a progressive file as many small ranges (about 70 before ready on a local test file, none open-ended). An earlier measurement against another client's stream address found open-ended reads served at about the bitrate; that was not measured for this path. The loader instead reads ahead in aligned 1 MiB chunks, each a bounded range request, and answers AVPlayer's reads from them. It keeps up to 4 chunks (4 MiB) in memory and nothing on disk, and a chunk already held costs no request. It follows a redirect, requires a partial-content reply and fails the start with the status when it gets anything else; it never falls back to a slower request. A refused range (403) reaches the user as "YouTube refused the stream; try again."
- An audio tap on the player item (`AudioTap`) copies the decoded samples into a ring buffer; the view runs a 2048-point FFT on the newest samples once per frame and draws 28 log-spaced bars. The tap sits before the volume stage, so the bars keep moving while the player is muted.
- AVPlayer reported 1269.2 s for a track whose stream address says 634.6 s (measured on the real stream), so the player uses the `dur` value of the stream address as the duration and ends the track from it.
- `-player music` selects it. In a smoke run only, `-musicSource <http://127.0.0.1:…>` plays a loopback file served by `scripts/range-server.py` instead of reading YouTube, and never falls back to reading YouTube; this lets the loader, tap and bars be tested offline.
- The window stays 16:9 and the bars fill it above the control bar. A free-aspect strip would need a layout case in shared code and was left out.

## Consequences

- Same as ADR-0003: this works against YouTube's Terms of Service and can break whenever YouTube changes its internals.
- Measured on one real start (a 10.3 MB file): 5.7 seconds to read the stream list, then 12 seconds until AVPlayer was ready, about 18 seconds to playing. AVPlayer read the whole file before it was ready (11 requests of 1 MiB, one chunk twice, the slowest 2.8 seconds), unlike a local test file, where 2 requests were enough. A video whose stream address becomes usable only after a wait was not measured. The load timeout is 25 seconds, so the margin is thin. A faster source later replaces only the audio branch of `StreamExtractor.extract`; the loader, tap and view stay.
- Stream addresses expire after about six hours, so playing again after a very long pause ends in an error and the URL field.
- At most 4 MiB of audio is held in memory and none is written to disk: the loader's session is ephemeral.
- Every start of, or switch to, the music player reads the stream list again, which is a request to YouTube each time.
- Removing it means deleting `MusicBackend`, `SpectrumView`, `AudioTap`, `RangeLoader`, `Spectrum`, `ByteRange`, their tests and `scripts/range-server.py`; the `music` case and its factory arm; the two test sources in `project.yml`; the `audioOnly` branch of `StreamExtractor`; `StreamURL.duration`, `PlaybackRules.reachedEnd` and `AVPlaybackDriver.knownDuration`; and the README lines. The driver's `load(_ item:)` can stay.
