# Ideas

Ideas for the app that are not decided or planned yet. Any idea may be added, and an entry costs a few lines. Ideas that were tried and ruled out stay, so they are not tried twice. Hard-to-reverse decisions still go to [ADR.md](ADR.md).

Status: `new` (a thought), `measured` (there are numbers), `planned` and `done` (with a link to the pull request or ADR), `dropped` (with the reason).

| Idea | Area | Added | Status | Summary |
| --- | --- | --- | --- | --- |
| [IDEA-0001](#idea-0001--fetch-only-the-fragment-headers) | Music player | 2026-12-17 | measured | Fetch only the fragment headers with small range requests instead of the whole track |
| [IDEA-0002](#idea-0002--give-avplayer-a-flat-view-of-the-track) | Music player | 2026-12-17 | measured | Present a flat, padded file built from the index alone, so AVPlayer has no fragments to walk; prototyped as a live loader offline |
| [IDEA-0003](#idea-0003--start-playing-before-all-headers-are-fetched) | Music player | 2026-12-17 | dropped | Show AVPlayer only the first fragments and add the rest later; AVPlayer never picks them up |
| [IDEA-0004](#idea-0004--play-the-music-stream-without-avplayer) | Music player | 2026-12-17 | new | Feed audio frames to a lower-level renderer, so playback starts after the first fragment |
| [IDEA-0005](#idea-0005--find-why-the-music-players-memory-is-about-twice-the-track) | Music player | 2026-12-17 | planned | Memory was about 2.1 times the downloaded track; `heap` on the 3-hour capture showed each kept chunk held twice; fix in [pull request #21](https://github.com/MateuszPaulski/ai-youtube-player/pull/21) |
| [IDEA-0006](#idea-0006--play-the-music-stream-through-an-hls-playlist) | Music player | 2026-12-17 | dropped | A byte-range HLS playlist starts at once but gives the audio tap no samples |
| [IDEA-0007](#idea-0007--let-avplayer-fetch-the-music-stream-itself) | Music player | 2026-12-17 | dropped | AVPlayer given the address reads the whole file in one request before it is ready |
| [IDEA-0008](#idea-0008--raise-the-music-players-size-cap) | Music player | 2026-12-17 | dropped | Raising the 128 MiB cap keeps the whole file in memory: about 2.1 times the file as measured, before the double copy found in IDEA-0005 |
| [IDEA-0009](#idea-0009--playlists) | Queue | 2026-12-17 | planned | Save the queue as a playlist file and load a playlist file into the queue; planned as named playlists with export and import in [ADR-0013](docs/adr/0013-playlists-kept-in-the-app-filled-by-add-only-links.md) |
| [IDEA-0010](#idea-0010--reorder-the-queue-by-dragging) | Queue | 2026-12-17 | new | A drag handle on each queue row to move it up or down |
| [IDEA-0011](#idea-0011--retry-a-chunks-first-fetch-that-fails-after-the-player-is-ready) | Music player | 2026-12-17 | new | Retry, then fail the player, when a chunk's first fetch fails after AVPlayer is ready |
| [IDEA-0012](#idea-0012--find-the-129-mb-of-graphics-memory-at-window-start-and-first-render) | App | 2026-12-17 | new | About 129 MB of graphics memory for about a second accounts for most of the process's peak |

## Adding an idea

- Take the next number.
- Add a row to the table (newest last), where the IDEA number links to the section, and a section headed `## IDEA-NNNN — Title`. The section opens with a line `Area: … · Added: YYYY-MM-DD · Status: …`.
- A quick idea needs only **Why** and **Idea**; fill in **Known**, **Open** and **Next step** when there is something to say.
- Never renumber or delete an entry: change its status, in the table row and in the section's line. For `dropped`, end with a **Dropped because:** paragraph.

## Background for the music player ideas

The numbers below were measured on 2026-12-17 on macOS 27.0.1 with two real audio-only streams (10 minutes, 10.3 MB; 3 hours, 176.5 MB), each captured once and replayed from a loopback server. Memory at scale was measured with generated tones of 3 and 6 hours (167 and 334 MiB). The file is `ftyp`, `moov`, one index box (`sidx`) with one entry per fragment, then fragments of about 160 KB and about 10 s each: a 1.8 KB header (`moof`) followed by the audio (`mdat`). Before AVPlayer reports ready it reads the header of every fragment in file order and no audio; after that it reads audio a few hundred KB ahead of the playhead. A real 3-hour track downloads in 26 s at about 7 MB/s. The stream address is valid for about 6 hours. The measurement harness is not in the repository. This supersedes what docs/development.md and ADR-0004 say: that the real streams have no index, and that AVPlayer reads the whole file before it is ready. Both will be corrected with [pull request #21](https://github.com/MateuszPaulski/ai-youtube-player/pull/21), the loader change that removes the 2-hour limit, which also records the decision as ADR-0011.

## IDEA-0001 — Fetch only the fragment headers

Area: Music player · Added: 2026-12-17 · Status: measured

**Why:** AVPlayer wants every fragment header first, so the music player starts only after the whole track has been downloaded: about 9 s per hour of track at 7 MB/s.

**Idea:** Read the index from the first request, then fetch just the headers with small range requests (4 KB each, 8 at a time), answer AVPlayer's header reads from them, and fetch audio only when it is played.

**Known:** Offline, the 3-hour file was ready 0.85 s after start with 1,094 requests and 4.5 MB fetched. Playback, seeks and the spectrum worked, and the memory footprint was 22 to 26 MiB. With the test server limited to 300 KB/s per request it was ready after 6.0 s. No header was larger than 4 KB.

**Open:** The loopback server adds no delay per request, so the 0.85 s says nothing about YouTube. The loader sends about 6 small requests per minute of track in one burst (about 1,100 for 3 hours). Whether YouTube answers that with a refusal or a bot check is untested.

**Next step:** One real run on a 3-hour video with this mode in a throwaway build, measuring the time to ready and the status codes.

## IDEA-0002 — Give AVPlayer a flat view of the track

Area: Music player · Added: 2026-12-17 · Status: measured

**Why:** The slow start of IDEA-0001. Also, AVPlayer reports twice the real duration for these files; the app works around that with the `dur` value of the stream address.

**Idea:** The loader presents a non-fragmented file that it builds from the index alone: a small `moov` that declares every audio frame as 1,536 bytes, and audio in which each real frame is padded with zeros to that size. AVPlayer then has no fragments to walk. When AVPlayer reads a range, the loader fetches the fragment the range falls in and pads its frames.

**Known:** Tested first at file level. Padded files of the 10-minute and the 3-hour track were both ready in 0.41 to 0.49 s with 58 small reads, all inside the first 0.8 MB. AVPlayer reported 634.58 s and 10,905.13 s (true: 634.62 s and 10,905.18 s). Decoded with Apple's decoder, the padded file matched an unpadded control sample for sample once the padded file's missing start was allowed for (see below): 55,969,664 samples compared, 0 differed. With ffmpeg's decoder the two were identical without any shift. The largest real frame was 614 bytes (average 372). Playback, seeks and the spectrum worked. AVPlayer reads about 198 KB of the padded file at a time, which is about 3 s of audio.

A live loader was prototyped offline (loopback, the two captured streams). It builds the flat file from the first 1 MiB alone, makes one HTTP request before AVPlayer is ready, and is ready 104 ms (10-minute track) and 142 ms (3-hour track) after that first reply. What it serves is byte-identical to the padded file made offline, and the decoded audio is identical sample for sample to the unpadded control (the 10-minute track in full; three 5-minute windows of the 3-hour track: start, middle, end), with Apple's decoder and with ffmpeg's, for both ways of padding (zero bytes after the frame; AAC fill elements before it, which the format allows). The 3-hour track with a 16 MiB budget took 32 requests in 288 s, all aligned 1 MiB ranges, at most 2 at once; the process levelled off at 48 to 50 MiB; five seeks (forward, back, 15 s before the end) each completed in 0.36 to 0.38 s at 3 MB/s; it played to its end event. A simulated 12-hour index (the 3-hour track's fragments four times over: 2.89 GB virtual file, 7,950-byte header) was ready as fast and played to the end. With 32-bit offsets the limit is about 18 hours. The 2,112 samples are not the flat view's: AVPlayer's duration for today's fragmented file is short by the same 2,112 samples, and the control differed only because it carries an edit list. Files that do not fit (index missing or hierarchical) are recognised from the first 1 MiB and played by the plain loader.

**Open:** The padded view is about 4 times the size of the real file (it is never stored, but offsets must be mapped). The bound of 1,536 bytes per frame is taken from the AAC-LC format and was not exceeded here, but a larger frame would have to be handled. Other audio formats were not looked at. A fragment that fails its check in mid-track makes AVPlayer play silence to the end with no error (seen with two doctored files), so the loader must report it itself and restart on the plain view at the same position; this is not built. The read-ahead window as built gave no head start after a seek; with no window a read held 30 s gave about 19 s of silence, so it needs fetching ahead of the read position on more than one connection. It was never run against YouTube: sparse 1 MiB requests over hours, and the share of real streams that pass the check, are untested. The prototype's sources are in a temporary directory only, not in the repository.

**Next step:** Build it into the app on top of the long-track loader ([pull request #21](https://github.com/MateuszPaulski/ai-youtube-player/pull/21)), with the plain loader as the fallback.

## IDEA-0003 — Start playing before all headers are fetched

Area: Music player · Added: 2026-12-17 · Status: dropped

**Why:** The slow start of IDEA-0001.

**Idea:** Show AVPlayer only the first few minutes of fragments (the rest of the file disguised as one empty box), start playback, then fetch the remaining headers in the background and let AVPlayer discover them.

**Known:** With 30 fragments shown, the 3-hour file was ready in 0.48 s with 31 requests. Playback past the hidden boundary (about 300 s) went on without any error or stall, but as silence. After every fragment had been made visible, AVPlayer never read the tail again: no new reads, no duration change, and a seek to 5,400 s played silence. The same held with `AVFragmentedAsset` and an `AVFragmentedAssetMinder` at a 1 s interval: the minder never re-read through the resource loader. The reported duration was also wrong (11,204.67 s for a 10,905.18 s track).

**Dropped because:** AVPlayer builds its picture of the file once and offers no way through a resource loader to extend it. IDEA-0002 reaches the same goal.

## IDEA-0004 — Play the music stream without AVPlayer

Area: Music player · Added: 2026-12-17 · Status: new

**Why:** Every limit above comes from how AVPlayer indexes a fragmented file.

**Idea:** Read the index, fetch fragments as they are needed, and hand the audio frames to a lower-level system API (for example `AVSampleBufferAudioRenderer`), decoding a copy for the spectrum. Playback would start after the first fragment for a track of any length.

**Open:** Not measured. It would replace the music player's playback driver, audio tap, and seek and end-of-track handling.

## IDEA-0005 — Find why the music player's memory is about twice the track

Area: Music player · Added: 2026-12-17 · Status: planned

**Why:** With the whole track cached, the process footprint was about 2.1 times the downloaded bytes: 363 MiB for the 167 MiB tone, 711 MiB for the 334 MiB tone.

**Idea:** Find what holds the second copy and remove it.

**Known:** After the cached chunks were dropped the footprint fell to about 55 MiB, so the extra is tied to the cache, not to AVPlayer. The cause was found with `heap`: each kept chunk was held twice, as the pieces the network layer delivered (143.1 MB) next to a flattened copy (137.7 MB), for 128 kept chunks of the 3-hour capture. Copying each reply into a buffer of its own left 2.4 MB of pieces, and the process went from about 312 MB to about 172 MB before ready (peak 468 MB to 324 MB).

**Open:** The whole-track case (a track within the budget, as in **Why**) was not measured again after the copy.

**Next step:** Merge [pull request #21](https://github.com/MateuszPaulski/ai-youtube-player/pull/21).

## IDEA-0006 — Play the music stream through an HLS playlist

Area: Music player · Added: 2026-12-17 · Status: dropped

**Why:** The slow start of IDEA-0001; AVPlayer starts an HLS stream at once and reads it in pieces.

**Idea:** Build a byte-range playlist from the index and let AVPlayer fetch the fragments itself.

**Known:** AVPlayer played both a segmented and a single-file byte-range playlist, ready in 0.64 s with the right duration, and used bounded range requests for the single file. The audio tap that feeds the spectrum received no callbacks in 25 s, whether it was attached through the asset's track or through the item's track.

**Dropped because:** There is no spectrum, which is the point of the music player. This confirms ADR-0004: AVPlayer taps decoded audio only from a progressive file, never from HLS.

## IDEA-0007 — Let AVPlayer fetch the music stream itself

Area: Music player · Added: 2026-12-17 · Status: dropped

**Why:** To avoid keeping the track in memory.

**Idea:** Hand AVPlayer the address directly, or keep the loader but tell AVPlayer the file is not available on demand (`isEntireLengthAvailableOnDemand = false`).

**Known:** Given the address directly (no loader), AVPlayer read the whole 3-hour file itself in one open-ended request before it was ready. From a test server that served 3 MB/s per request, that took 63 s, against 21 s through the loader, which fetches three ranges at a time. Memory stayed at about 18 MiB and the spectrum worked. With the loader kept and `isEntireLengthAvailableOnDemand = false`, AVPlayer also read the whole file through open-ended reads before it was ready, and the loader still held the whole track (about 400 MiB footprint). Changing the content type the loader reports made no difference.

**Open:** The rate at which YouTube serves one open-ended read on this path was not measured. ADR-0004 records an earlier measurement on another client's stream address: about the bitrate. At that rate the start would wait about as long as the track lasts.

**Dropped because:** The start waits for one sequential read of the whole track. That is slower than the loader even on a fast server, and possibly far slower on YouTube. The variant with the loader saves no memory either.

## IDEA-0008 — Raise the music player's size cap

Area: Music player · Added: 2026-12-17 · Status: dropped

**Why:** The 128 MiB cap refuses tracks over about 2 hours.

**Idea:** Raise the cap and make the load timeout restart as long as data arrives.

**Known:** A real 3-hour track played with the cap lifted, ready after 26 s. The memory footprint was about 2.1 times the file (about 365 MiB for 3 hours, about 710 MiB for 6), partly a second copy of each chunk that IDEA-0005 found and [pull request #21](https://github.com/MateuszPaulski/ai-youtube-player/pull/21) removes; the whole track would still be held.

**Dropped because:** The memory cost. Keeping only the fragment headers and a bounded amount of audio removes the limit without that cost. [Pull request #21](https://github.com/MateuszPaulski/ai-youtube-player/pull/21) raises the limit to about 18 hours (1 GiB) by keeping the headers and a bounded amount of audio.

## IDEA-0009 — Playlists

Area: Queue · Added: 2026-12-17 · Status: planned ([ADR-0013](docs/adr/0013-playlists-kept-in-the-app-filled-by-add-only-links.md))

**Why:** The app keeps one queue, and it survives quitting and reopening. But nothing saves a queue apart from the current one: Clear empties it, and History lists videos only one by one. A queue that was put together is lost once it is cleared.

**Idea:** Save the current queue as a playlist file on disk, and open a playlist file to load it into the queue.

## IDEA-0010 — Reorder the queue by dragging

Area: Queue · Added: 2026-12-17 · Status: new

**Why:** The order of the queue can only be set by the order in which videos are added; a row can be played out of turn by clicking it, or removed, but not moved.

**Idea:** A drag handle before each row's title to move rows up and down.

## IDEA-0011 — Retry a chunk's first fetch that fails after the player is ready

Area: Music player · Added: 2026-12-17 · Status: new

**Why:** AVPlayer reports nothing when a read fails after it is ready (measured: it plays on in silence to the end, with no error), and the long-track loader retries and reports only a re-fetch of a dropped chunk.

**Idea:** Treat a first fetch made after ready the same way: retry, then fail the player with the usual message.

**Known:** It can happen when the file's last chunk holds only audio and was still in flight at ready, or for a non-fragmented file. It was the same before [pull request #21](https://github.com/MateuszPaulski/ai-youtube-player/pull/21).

**Open:** The loader does not know when AVPlayer is ready. Whether to tell it, or to treat every fetch made after the background download has handed out its last range as retryable.

**Next step:** An offline run that fails the last chunk's first fetch, to confirm the silence.

## IDEA-0012 — Find the 129 MB of graphics memory at window start and first render

Area: App · Added: 2026-12-17 · Status: new

**Why:** `footprint` showed about 129 MB of "Owned physical footprint (unmapped) (graphics)" for about a second twice in every music smoke run measured: 1.2 to 2.1 s after launch, and from the moment the player is ready until about 1 s later. It accounts for most of the process's peak (324 MB for a 3-hour track whose steady level is about 172 MB).

**Idea:** Find what allocates it (the window's first frame, the spectrum view's first draw) and whether it can be avoided or made smaller.

**Known:** It is not the loader's memory; it is released by itself.

**Open:** Whether it also happens with the embed and native players, and outside smoke runs.

**Next step:** Sample `footprint` during a start of each player.
