# ADR-0004 — Music player: audio-only stream through the slow extraction path, as a trial

Date: 2026-12-15
Status: proposed

## Context

ADR-0003 added a native player that plays the HLS manifest, and states that the app "asks only for the HLS manifest" and "sends only what the library sends". The owner now wants a third player, used only for music, that shows live spectrum bars instead of a picture. Reading the audio takes the audio-only stream, which is not in the manifest, and AVPlayer can tap decoded audio only for a progressive file, never for HLS. That contradicts both statements, and records are never rewritten, so this one supersedes them for the music player only.

## Decision

A third player, `MusicBackend`, next to `embed` and `native`, behind the same `PlayerBackend` protocol and the same control bar, keys and window.

- The source is the audio-only AAC stream (itag 140), read through YouTubeKit's `streams` with local extraction only, never the remote mode. That path solves YouTube's JavaScript signature in the library's interpreter, so it needs no `allow-jit` entitlement; the entitlements stay `app-sandbox` and `network.client`. No fork of the library and no direct requests of our own to YouTube's player endpoints.
- AVPlayer reads the file through a resource loader (`RangeLoader`). On the real stream, and on a local fragmented test file without an index, AVPlayer reads the whole file, in order, before it is ready, and reads parts again while playing. Read one range at a time that took 12 seconds for 10.3 MB. The loader therefore downloads the whole track into memory once: as soon as the first reply gives the size it requests the file in aligned 1 MiB ranges, three at a time, lowest first, and answers AVPlayer's reads from memory, fetching a chunk a read is waiting for at once if it is not already on its way. Every chunk is requested once. Memory use is about the size of the audio file; up to 128 MiB (about 2 hours) is held, and only a longer file drops the least recently used chunk. Nothing is written to disk. A redirect is followed, a partial-content reply is required, and any other reply fails the start with its status; the loader never falls back to a slower request. A refused range (403) reaches the user as "YouTube refused the stream; try again." AVPlayer made no open-ended read in any run. An earlier measurement against another client's stream address found open-ended reads served at about the bitrate; that was not measured for this path.
- An audio tap on the player item (`AudioTap`) copies the decoded samples into a ring buffer; the view runs a 2048-point FFT on the newest samples once per frame and draws 28 log-spaced bars. The tap sits before the volume stage, so the bars keep moving while the player is muted.
- AVPlayer reported 1269.2 s for a track whose stream address says 634.6 s, and 426.1 s for 213.1 s (measured on two real streams), so the player uses the `dur` value of the stream address as the duration and ends the track from it.
- `-player music` selects it. In a smoke run only, `-musicSource <http://127.0.0.1:…>` plays a loopback file served by `scripts/range-server.py` instead of reading YouTube, and never falls back to reading YouTube; this lets the loader, tap and bars be tested offline.
- The window stays 16:9 and the bars fill it above the control bar. A free-aspect strip would need a layout case in shared code and was left out.

## Consequences

- Same as ADR-0003: this works against YouTube's Terms of Service and can break whenever YouTube changes its internals.
- Measured on real starts: reading the stream list took 5.3 seconds for a 10.3 MB track and 7.8 seconds for a monetised video (including the wait until its address was usable), then 1.1 to 2.9 seconds until AVPlayer was ready while the file downloaded (10 requests for the 10.3 MB track, 4 for a 3.4 MB track, the slowest 0.5 to 1.1 seconds). That is about 7 to 9 seconds to playing; before the download was parallel it was about 18 seconds. The load timeout is 60 seconds, so that an hour-long mix (about 58 MB) can finish downloading. A faster source later replaces only the audio branch of `StreamExtractor.extract`; the loader, tap and view stay.
- Stream addresses expire after about six hours, so playing again after a very long pause ends in an error and the URL field.
- The whole track is held in memory (up to 128 MiB) and none is written to disk: the loader's session is ephemeral. A very long track makes the start slower in proportion to its size.
- Every start of, or switch to, the music player reads the stream list again, which is a request to YouTube each time.
- Removing it means deleting `MusicBackend`, `SpectrumView`, `AudioTap`, `RangeLoader`, `Spectrum`, `ByteRange`, their tests and `scripts/range-server.py`; the `music` case and its factory arm; the two test sources in `project.yml`; the `audioOnly` branch of `StreamExtractor`; `StreamURL.duration`, `PlaybackRules.reachedEnd` and `AVPlaybackDriver.knownDuration`; and the README lines. The driver's `load(_ item:)` can stay.
