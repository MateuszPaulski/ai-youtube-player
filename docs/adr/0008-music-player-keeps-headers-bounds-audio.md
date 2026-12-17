# ADR-0008 — Music player: box headers kept and audio bounded in memory, the network read during playback

Date: 2026-12-17
Status: proposed

## Context

ADR-0004's loader keeps the whole audio file in memory and refuses a track over 128 MiB (about 2 hours); long mixes are common music. Measured on two real itag-140 streams (10 minutes, 10.3 MB; 3 hours, 176.5 MB) and offline replays of them:

- Layout: `ftyp`, `moov` (with `mvex`), one `sidx` right after `moov` with one reference per fragment (64 and 1,093), then `moof`/`mdat` pairs of about 160 KB (`moof` 1,816 bytes, about 430 AAC frames, 9.98 s). No `mfra`; 32-bit box sizes.
- Before it is ready, AVPlayer walks every fragment in file order: 8 bytes at each `moof`, 1,808 bytes at `moof`+8, 8 bytes at the next `mdat` header, and no `mdat` body until the walk is done; then five reads of about 48 KB at the first `mdat`. `loadTracks` returns only after the walk. Once ready it reads the `mdat`s in order, 32 to 48 KB at a time and a few hundred KB ahead of the playhead at most, and starts again at the target after a seek. It never asked for the rest of the file in one read.
- `isEntireLengthAvailableOnDemand = false`, another content type, or plain HTTP without the loader do not avoid the walk: AVPlayer then reads the whole file itself. HLS gives the audio tap no callbacks. So the walk stays; only what the loader keeps can change.
- The 3-hour track downloaded in 26 s at a steady 7 MB/s and was ready 0.4 s later; at 3 MB/s that is 63 s, past the 60 s load timeout.
- Its stream address was valid for 21,595 s (6 hours) from extraction, which takes 5 to 8 s.
- With the whole file in memory the process uses about 2.1 times the file (cause unknown): raising the cap would cost about 370 MB for 3 hours.
- A prototype that kept the head, every `moof` and every `mdat` header (1.96 MiB for 3 hours) plus a 16 MiB audio window, and fetched a dropped 1 MiB chunk again when read, played the 3-hour file: ready as fast as the plain loader; playback, seeks both ways and the tap worked; a seek to a dropped position cost one chunk (about 0.35 s at 3 MB/s); the process used 25 to 64 MiB.
- AVPlayer waits for a pending read without an error, a cancel or a state change. Waits of 10, 30 and 90 s were tried: a 10 s wait in mid-playback was inaudible (it is AVPlayer's read-ahead); a 30 s wait gave about 19 s of silence while the clock ran on at rate 1.0 and `timeControlStatus` stayed `playing`, so the music under the silence is skipped. At a seek target the clock stays at the target until the data arrives.
- When a loading request ends in an error after AVPlayer is ready, AVPlayer reports nothing: no item failure, no notification, the status stays `readyToPlay`. A read that ended in an error after ready was followed by silence to the end of the run, and AVPlayer never asked for that data again.

## Decision

- The download is unchanged: aligned 1 MiB ranges, lowest first, three at a time plus any chunk a read waits for. No new request pattern towards YouTube.
- A track within the budget, 128 MiB of audio (about 2 hours), is kept whole as before and never touches the network once loaded.
- A longer track is scanned as its chunks arrive (`BoxScan`): the loader walks the top-level boxes from their headers (32- and 64-bit sizes, size 0 meaning to the end of the file), over contiguous bytes only, and keeps for good every box but `mdat`, plus each `mdat` header; it does not use the `sidx`. Reads of those bytes are answered from them. Audio chunks are kept up to the budget; past it, the chunks farthest from the last read that needed audio are dropped (on a tie, the one behind it), and a read of a dropped chunk fetches it again. The chunk after the one being read is fetched ahead when it had been dropped, because AVPlayer reads only about 11 s ahead and a chunk is about a minute. Any range can be served; only efficiency assumes AVPlayer's read pattern.
- A file whose boxes cannot be read (a size that does not fit, more than 16 MiB of kept bytes, more than 65,536 separate kept runs) is kept whole, as before; over 128 MiB that is refused with "This track is too long for the music player (over about 2 hours)."
- A track over 1 GiB (about 18 hours at 128 kbit/s; YouTube's longest videos, 12 hours, are about 700 MB) is refused with "This track is too long for the music player (over about 18 hours)."
- A re-fetch of a dropped chunk outlives a blip: no HTTP reply or a 5xx reply is tried again after 1, 2 and 4 s; a 403 (expired address) re-reads the stream address through `StreamExtractor`, one at a time and at most once in 10 minutes, and tries again; the new address must name the same file size. After three failures the read gives up and the loader fails the player itself, with the usual messages, because AVPlayer would not (see Context). A chunk's first fetch, part of the download before the player is ready, fails at once as before, through AVPlayer's own failure. With `-musicSource` the fresh address is the same URL.
- The music player's load watchdog is restarted by progress (the stream address read, each chunk that arrives) and fails after 20 s without any, instead of after 60 s for the whole load. Embed and native keep their fixed timeouts; the smoke run's 30 s deadline stays.
- Smoke runs only: `-musicBudget <MiB>` (1 to 128) sets the budget, so a 10-minute file exercises dropping and re-fetching offline. `scripts/range-server.py` gains `--status-for K`, `--pad-free MIB` and `--hold N SECONDS`.

Rejected: raising the cap (about 2.1 times the file in memory); `isEntireLengthAvailableOnDemand = false`, another content type, or plain HTTP (AVPlayer reads the whole file itself); HLS (no tap); small per-fragment requests (a new request pattern towards YouTube); relying on the `sidx` (the box walk needs nothing from it and also reads unindexed files).

## Consequences

- A track over 128 MiB reads the network during playback: the chunks past its first 128 MiB are fetched again as playback reaches them, and a seek to a dropped part costs one chunk. Such playback depends on the address and the network: a pause longer than the address's life (about 6 hours) costs a re-extraction (5 to 8 s and a request to YouTube's page) at the next read, and a failure longer than the retries, or a re-extraction slower than AVPlayer's read-ahead, can stop playback.
- A re-fetch that takes longer than the look-ahead is heard as silence while the clock runs on; AVPlayer reports no stall.
- The whole file is still downloaded before playback, so the start grows with the length: about 26 s for 3 hours at 7 MB/s, about 100 s for 12 hours, and over twice that at 3 MB/s.
- Memory for a long track is at most 128 MiB of audio plus the kept headers (about 2 MiB for 3 hours, at most 16 MiB) and the chunks in flight. Nothing is written to disk.
- A connection that delivers a 1 MiB chunk in more than 20 s (under about 50 KB/s per request) now fails the start, where a short track had 60 s for its whole load.
- Removing it means deleting `BoxScan`, its tests and its line in `project.yml`; `ByteRange.evictions` and `ByteRange.memoryBudget`; `PlaybackRules.FetchRecovery` and `fetchRecovery` with their tests; `PlayerEvent.progress` and its handling in `PlayerSession`; the loader's scan, drop, look-ahead and retry code, its `onProgress`, `onRefusal` and `onGiveUp` callbacks and the `refresh` closure in `MusicBackend`; `-musicBudget`; range-server's `--status-for`, `--pad-free` and `--hold`; then setting `ByteRange.maxTotal` back to 128 MiB and the music load timeout back to 60 s.
