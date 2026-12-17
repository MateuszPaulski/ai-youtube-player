# Ideas

Ideas for the app that are not decided or planned yet. Any idea may be added, and an entry costs a few lines. When an idea is taken up, its status says where it went (a pull request or an ADR); ideas that were tried and ruled out stay, so they are not tried twice. Hard-to-reverse decisions still go to [ADR.md](ADR.md).

Status: `new` (a thought), `measured` (there are numbers), `planned` (with a link), `done` (with a link), `dropped` (with the reason).

| Idea | Area | Added | Status | Summary |
| --- | --- | --- | --- | --- |
| [IDEA-0001](#idea-0001--fetch-only-the-fragment-headers) | Music player | 2026-12-17 | measured | Fetch only the fragment headers with small range requests instead of the whole track |
| [IDEA-0002](#idea-0002--give-avplayer-a-flat-view-of-the-track) | Music player | 2026-12-17 | measured | Present a flat, padded file built from the index alone, so AVPlayer has no fragments to walk |
| [IDEA-0003](#idea-0003--start-playing-before-all-headers-are-fetched) | Music player | 2026-12-17 | dropped | Show AVPlayer only the first fragments and add the rest later; AVPlayer never picks them up |
| [IDEA-0004](#idea-0004--play-the-music-stream-without-avplayer) | Music player | 2026-12-17 | new | Feed audio frames to a lower-level renderer, so playback starts after the first fragment |
| [IDEA-0005](#idea-0005--find-why-the-music-players-memory-is-about-twice-the-track) | Music player | 2026-12-17 | measured | Memory is about 2.1 times the downloaded track; find the second copy |
| [IDEA-0006](#idea-0006--play-the-music-stream-through-an-hls-playlist) | Music player | 2026-12-17 | dropped | A byte-range HLS playlist starts at once but gives the audio tap no samples |
| [IDEA-0007](#idea-0007--let-avplayer-fetch-the-music-stream-itself) | Music player | 2026-12-17 | dropped | AVPlayer given the address reads the whole file before it is ready, and slower |
| [IDEA-0008](#idea-0008--raise-the-music-players-size-cap) | Music player | 2026-12-17 | dropped | Raising the 128 MiB cap costs about 2.1 times the file in memory |
| [IDEA-0009](#idea-0009--playlists) | Queue | 2026-12-17 | new | Save the queue as a playlist file and load a playlist file into the queue |
| [IDEA-0010](#idea-0010--reorder-the-queue-by-dragging) | Queue | 2026-12-17 | new | A drag handle on each queue row to move it up or down |

## Adding an idea

Take the next number. Add a row to the table (newest last) and a section below it with the same heading text as the link. A quick idea needs only **Why** and **Idea**; fill in **Known**, **Open** and **Next step** when there is something to say. Never renumber or delete an entry: change its status instead, and for `dropped` end with a **Dropped because:** paragraph.

### Background for the music player ideas

The numbers below were measured on 2026-12-17 on macOS 27.0.1 with two real audio-only streams (10 minutes, 10.3 MB; 3 hours, 176.5 MB), each captured once and replayed from a loopback server. The file is `ftyp`, `moov`, one index box (`sidx`) with one entry per fragment, then fragments of about 160 KB and about 10 s each: a 1.8 KB header, `moof`, and the audio, `mdat`. Before AVPlayer reports ready it reads the header of every fragment in file order and no audio; after that it reads audio a few hundred KB ahead of the playhead. A real 3-hour track downloads in 26 s at about 7 MB/s. The stream address is valid for about 6 hours. The measurement harness is not in the repository.

## IDEA-0001 — Fetch only the fragment headers

Area: Music player · Added: 2026-12-17 · Status: measured

**Why:** The music player starts only after the whole track has been downloaded once, which takes about 9 s per hour of track at 7 MB/s, because AVPlayer wants every fragment header first.

**Idea:** Read the index from the first request, then fetch just the headers with small range requests (4 KB each, 8 at a time), answer AVPlayer's walk from them, and fetch audio only when it is played.

**Known:** Offline, the 3-hour file was ready 0.85 s after start with 1,094 requests and 4.5 MB fetched. Playback, seeks and the spectrum worked, and the memory footprint was 22 to 26 MiB. On a 300 KB/s link it was ready after 6.0 s. No header was larger than 4 KB.

**Open:** The loopback server adds no delay per request, so the 0.85 s says nothing about YouTube. About 6 small requests per minute of track arrive in one burst (about 1,100 for 3 hours); whether YouTube answers that with a refusal or a bot check is untested.

**Next step:** One real run on a 3-hour video with this mode in a throwaway build, measuring the time to ready and the status codes.

## IDEA-0002 — Give AVPlayer a flat view of the track

Area: Music player · Added: 2026-12-17 · Status: measured

**Why:** The slow start of IDEA-0001, and AVPlayer reports twice the real duration for these files (the app works around that with the `dur` value of the stream address).

**Idea:** The loader presents a non-fragmented file that it builds from the index alone: a small `moov` that declares every audio frame as 1,536 bytes, and audio in which each real frame is padded with zeros to that size. There is then nothing for AVPlayer to walk. When AVPlayer reads a range, the loader fetches the fragment the range falls in and pads its frames.

**Known:** Tested at file level, not yet as a live loader. Padded files made from both real streams were ready in 0.41 to 0.49 s with 58 small reads, all inside the first 0.8 MB, for the 10-minute and the 3-hour track alike. AVPlayer reported 634.58 s and 10,905.13 s (true: 634.62 s and 10,905.18 s). Decoded with Apple's decoder, the padded file and an unpadded control were identical sample for sample (55,969,664 samples compared, 0 differ), and the same with ffmpeg's decoder. The largest real frame was 614 bytes (average 372). Playback, seeks and the spectrum worked. AVPlayer reads about 198 KB of the padded file at a time, which is about 3 s of audio.

**Open:** The padded view is about 4 times the size of the real file (it is never stored, but offsets must be mapped). Apple's decoder dropped the first 2,112 frames of audio (0.048 s) of the padded file, which the control kept. The bound of 1,536 bytes per frame is taken from the AAC-LC format and was not exceeded here, but a larger frame would have to be handled. The mapping needs each fragment's header, so the first read of a fragment costs one request of about 160 KB. Other audio formats were not looked at.

**Next step:** Build the mapping into the measurement harness's loader and replay the 3-hour file through it.

## IDEA-0003 — Start playing before all headers are fetched

Area: Music player · Added: 2026-12-17 · Status: dropped

**Why:** The slow start of IDEA-0001.

**Idea:** Show AVPlayer only the first few minutes of fragments (the rest of the file disguised as one empty box), start, fetch the remaining headers in the background and let AVPlayer discover them.

**Known:** With 30 fragments shown, the 3-hour file was ready in 0.48 s with 31 requests. Playback past the hidden boundary (about 300 s) went on without any error or stall, but as silence. After every fragment had been made visible, AVPlayer never read the tail again: no new reads, no duration change, and a seek to 5,400 s played silence. The same held with `AVFragmentedAsset` and an `AVFragmentedAssetMinder` at a 1 s interval, which never re-read through the resource loader. The reported duration was also wrong (11,204.67 s for a 10,905.18 s track).

**Dropped because:** AVPlayer builds its picture of the file once and offers no way through a resource loader to extend it. IDEA-0002 reaches the same goal.

## IDEA-0004 — Play the music stream without AVPlayer

Area: Music player · Added: 2026-12-17 · Status: new

**Why:** Every limit above comes from how AVPlayer indexes a fragmented file.

**Idea:** Read the index, fetch fragments as they are needed, and hand the audio frames to a lower-level system API (for example `AVSampleBufferAudioRenderer`), decoding a copy for the spectrum. Playback would start after the first fragment for a track of any length.

**Open:** Not measured. It replaces the playback driver, the audio tap and the seek and end-of-track handling of the music player.

## IDEA-0005 — Find why the music player's memory is about twice the track

Area: Music player · Added: 2026-12-17 · Status: measured

**Why:** With the whole track cached, the process footprint was about 2.1 times the downloaded bytes: 363 MiB for a 167 MiB file, 711 MiB for a 334 MiB file.

**Idea:** Find what holds the second copy and remove it.

**Known:** After the cached chunks were dropped the footprint fell to about 55 MiB, so the extra is tied to the cache, not to AVPlayer.

**Open:** The cause. One guess, not checked: the `Data` that `URLSession` returns for each chunk keeps more capacity than its length.

**Next step:** Measure the allocation size of one cached chunk.

## IDEA-0006 — Play the music stream through an HLS playlist

Area: Music player · Added: 2026-12-17 · Status: dropped

**Why:** The slow start of IDEA-0001; AVPlayer starts an HLS stream at once and reads it in pieces.

**Idea:** Build a byte-range playlist from the index and let AVPlayer fetch the fragments itself.

**Known:** AVPlayer played both a segmented and a single-file byte-range playlist, ready in 0.64 s with the right duration, and used bounded range requests for the single file. The audio tap that feeds the spectrum received no callbacks in 25 s, whether it was attached through the asset's track or through the item's track.

**Dropped because:** There is no spectrum, which is the point of the music player. This confirms what ADR-0004 states.

## IDEA-0007 — Let AVPlayer fetch the music stream itself

Area: Music player · Added: 2026-12-17 · Status: dropped

**Why:** To avoid keeping the track in memory.

**Idea:** Hand AVPlayer the address directly, or keep the loader but tell AVPlayer the file is not available on demand (`isEntireLengthAvailableOnDemand = false`).

**Known:** In both cases AVPlayer read the whole file itself before it was ready (the 3-hour file in one open-ended request, 63 s at 3 MB/s). ADR-0004 notes that YouTube served open-ended requests at about the bitrate in an earlier measurement. Changing the content type the loader reports made no difference.

**Dropped because:** It is slower than the loader and gains nothing.

## IDEA-0008 — Raise the music player's size cap

Area: Music player · Added: 2026-12-17 · Status: dropped

**Why:** The 128 MiB cap refuses tracks over about 2 hours.

**Idea:** Raise the cap and make the load timeout follow the download.

**Known:** A real 3-hour track played with the cap lifted, ready after 26 s. The memory footprint is about 2.1 times the file (see IDEA-0005): about 365 MiB for 3 hours, about 710 MiB for 6.

**Dropped because:** The memory cost. Keeping only the fragment headers and a bounded amount of audio removes the limit without it (in progress on the `music-long-tracks` branch).

## IDEA-0009 — Playlists

Area: Queue · Added: 2026-12-17 · Status: new

**Why:** The app keeps one queue, and it survives quitting and reopening, but nothing keeps a queue apart from the current one: Clear empties it, and History lists the videos only one by one, so a queue that was put together is lost once it is cleared.

**Idea:** Save the current queue as a playlist file on disk, and open a playlist file to load it into the queue.

## IDEA-0010 — Reorder the queue by dragging

Area: Queue · Added: 2026-12-17 · Status: new

**Why:** The order of the queue can only be set by the order in which videos are added; a row can be played out of turn by clicking it, or removed, but not moved.

**Idea:** A drag handle before each row's title to move rows up and down.
