# Playlists — design

Date: 2026-12-21
Status: approved by the owner on 2026-12-22

Choices the owner made in conversation are stated as decided. Everything else is marked:

- **Decided (owner, 2026-12-22):** a choice proposed in the draft and confirmed by the owner when approving it. All of these are listed again at the end.
- **Builder's call:** a choice that is safe to leave to whoever builds it, within the rules given.

## Intent and why

The owner asked to "combine queue with a playlist functionality … create some kind of playlists — for example hiphop oldschools, dj sets etc and then inside each put youtube videos. I should be able to push playlist into queue. also the cli api should be able to create playlists/modify them and also push to queue." Later the owner added "we should be also able to export/import playlist/playlists" and "the player shouldn't allow to add duplicates".

Today the app has one queue and a History. Neither keeps a named set of videos to come back to. The queue empties as you clear it, and History only records what was started. Playlists give the owner lasting, named lists that are filled by hand or by an agent, and sent to the queue in one step.

## What exists today

- **Queue** (`PlayQueue`): at most 100 rows. Played rows stay, dimmed. When the queue is full, adding a row first drops the oldest played row that is not on screen; with no such row, the add fails. `next` takes the first unplayed row below the current one, then from the top. A video started directly (not from a row) has no current row, so `next` counts from the top.
- **History** (`PlayHistory`): every started video, newest first, one row per video, at most 100.
- **Saved data** (`SavedLists`, `ListStore`, ADR-0006): one file, `lists.json`, in the app's container, `{"version":1,"queue":[…],"history":[…]}`. It is written whole and atomically, at most once a second and on quit. The file is input: every row is checked as a pasted link is checked, titles are cleaned, and the file is capped at 4 MiB. An unreadable file, or one with another version, is ignored and overwritten at the next change. An older build that finds a newer version starts empty and overwrites the file.
- **Links** (`LinkCommand`, ADR-0005): `aiytplayer://add?url=…&url=…` queues videos and `…://play?url=…` plays the first one and queues the rest. Links are untrusted, because any app, or a web page after the browser asks, can open them. Limits: 8 KiB per address, 20 videos per link, and repeated ids count once. Unknown parameters are ignored. `PlayPacing` turns a `play` within 5 s of the last honoured one into `add`. "Allow Links from Other Apps" turns every link off. Links are one-way and nothing is read back.
- **Titles** (`TitleLookup`): one oEmbed request at a time, at least 0.75 s apart, History rows first, then the queue. Lookups stop for the rest of the run after a 429. Pending titles are not saved, so they are looked up again at the next launch.
- **Panel** (`QueueView`): a URL field, then Queue and History side by side from 460 pt wide, or a segmented picker below that. The lists area shows only when the queue or History has rows.
- **Menus** (`YTPlayerApp`): File has Open URL…. Edit has Watch Clipboard and Allow Links from Other Apps. The menu-bar icon repeats these options.
- **Sandbox:** `app-sandbox`, `network.client`, and the two entitlements that Sparkle needs. There is no file-access entitlement.
- **Logs** hold counts, reasons and video ids, and never titles or paths.

## Goals, non-goals, anti-goals

Goals:

- In the app, the owner can create, rename and delete named playlists of YouTube videos, remove and reorder rows, and send a playlist to the queue (Queue all) or play it (Play all).
- Agents and scripts can create a playlist, add videos to it, queue it and play it through `aiytplayer://` links, with the same safety as today's links.
- One playlist, or all of them, can be exported to a plain text file and imported into another copy of the app.
- A playlist never holds the same video twice.

Non-goals:

- Agents reading playlists back. Dropped by the owner for now (Decision 1).
- `.m3u` or other players' formats.
- Importing a youtube.com playlist link, which would mean scraping YouTube's playlist pages.
- Syncing between Macs, folders of playlists, smart playlists, shuffle and repeat.
- Titles in the export file.
- Any change to today's `add` and `play` links with only `url`, or to single adds to the queue (repeats stay allowed there).

Anti-goals:

- A link that can destroy data: remove, rename, reorder, delete or overwrite a playlist, or replace its contents.
- Silently losing a playlist through a bad or unreadable file, a downgrade to an older build, or an import.
- Playlist names, titles or file paths in the log.
- A new process, a listening socket or a new network entitlement.
- A change to `lists.json`'s format or version.

## Constraints

- macOS 14 or later, Swift 6 and SwiftUI. The app is sandboxed.
- Links are untrusted and one-way. Every new parameter must fail closed: when in doubt, the link is ignored whole.
- The existing link contract (ADR-0005) is public, because the bundled skill and agents use it. Old app copies ignore unknown parameters.
- Users already have `lists.json` at version 1. Its readers in shipped builds refuse any other version and then overwrite the file.
- A saved file is input. Its size cap must be above anything the app can write, and a test must build that worst case, as `SavedListsTests` does today.
- Title lookups are paced and can be cut off by YouTube for the rest of the run.
- Logs hold counts and reasons only.

## Decisions made in conversation

1. **Agents cannot read playlists.**
   - The owner first wanted agents to read playlists back, and then chose to "keep push only version, without read for now". Agents send one-way `aiytplayer://` links and never read playlists.
   - Approaches considered, and why they were not chosen:
     - **Plain-text playlist files in a folder the user picks.** Agents would read and edit the files, and the app would watch them. This was the pick while read access was wanted. Without read access it brings nothing, and it costs a security-scoped bookmark, file watching and handling of conflicting edits.
     - **An AppleScript dictionary.** Every caller gets a permission prompt, and it adds surface. ADR-0005 rejected it for links.
     - **A local HTTP API on 127.0.0.1.** It needs a listening socket and the `network.server` entitlement. ADR-0005 rejected it.
     - **Agents reading the app's container file.** It reaches into another app's container, which macOS may guard with a prompt. It would also make the internal file format a public contract.
   - So playlists live inside the app. Read access may come later; "Left open for read access" says what this design keeps open.
2. **Storage.** Playlists are kept in the app's own saved data, checked as the queue file is checked. Reason: with no read access, a file outside the app brings nothing (Decision 1). See "Saved data" for the file.
3. **In the app:**
   - a Playlists list next to Queue and History;
   - create, rename and delete playlists;
   - remove and reorder rows in a playlist;
   - **Queue all** appends the playlist's videos to the end of the queue;
   - **Play all** starts the first video and queues the rest;
   - "Add to Playlist ▸" on queue rows, on History rows and on whatever is playing.

   Reason: the owner's request, "I should be able to push playlist into queue".
4. **Links can only add.** While "Allow Links from Other Apps" is on, any app or web page can fire them. No link can remove, rename, reorder or delete anything. Those actions are in the app only, by the owner.
   - `aiytplayer://add?playlist=<name>&url=ID1&url=ID2` adds the videos to that playlist, and creates the playlist if it is missing. Nothing plays.
   - `aiytplayer://add?playlist=<name>` with no `url` queues the whole playlist.
   - `aiytplayer://play?playlist=<name>` plays it: the first video starts and the rest are queued.
   - `add` and `play` with only `url` are unchanged.
   - The agent skill and the README document the new links.
5. **Export and import**, from the File menu.
   - The file is plain text: the playlist name, then one YouTube link per line.
   - The owner can export one playlist or all of them.
   - An import never overwrites. A name that is taken gets " 2", " 3" and so on.
   - Lines that are not YouTube links are dropped.
   - The purpose is moving playlists between copies of this app, for backup or sharing.
6. **Duplicates.**
   - A playlist never holds the same video twice. The same video id is the same video, even with a different start time. Adding a video that is already there, from the app, a link or an import, keeps the existing row and skips the new one.
   - Queue all, Play all and the links that queue a playlist skip videos that are already waiting unplayed in the queue. Played rows do not count, so those videos are queued again.
   - Adding a single video to the queue, by hand or by link, keeps today's behaviour: repeats are allowed.

   Reason: the owner said "the player shouldn't allow to add duplicates". Queueing a playlist twice then adds nothing new, while a video picked on purpose can still be queued again.
7. **Limits.** A playlist holds at most 100 videos. When a playlist is queued, the queue's 100-row limit applies, and played rows make room first, as today. Reason: it matches the queue's own limit, so a full playlist fits a queue of played rows.
8. **Release** (2026-12-22, after the builder's check). The feature ships as app version 1.3.
   - The agent skill update and the `plugin.json` version bump go in a follow-up PR after the 1.3 release, not in the feature PR. Reason: until 1.3 is out, agents could send playlist links to 1.2 copies, which would put the videos of `add?playlist=N&url=…` into the queue instead of the playlist.
   - The skill text names 1.3 as the minimum app version for playlist links.
   - `MARKETING_VERSION` follows the repository's practice: a release bumps it in its own PR (as "Version 1.2" did), not in the feature PR.

## Approaches

The owner's choice between files on disk and in-app storage is covered under Decision 1. Two approaches remained open for storage.

**A. A sibling file, `playlists.json`, with its own version 1. (Chosen; confirmed by the owner on 2026-12-22.)** `lists.json` stays exactly as it is.
- Older builds never open the new file. A downgrade leaves it in place, and the next upgrade finds it again.
- Its bad-file rule can differ from the queue's (see Saved data), which suits lists the owner built by hand.
- It gets its own size cap, larger than 4 MiB.
- Clearing the queue or History never rewrites the playlists.
- No migration is needed.

**B. Version 2 of `lists.json`, with playlists added.** Rejected. Every shipped build refuses version 2 and overwrites the file at its first change (ADR-0006). A downgrade, or an older copy built from source that shares the container, would therefore wipe the queue, History and every playlist. It would also push the one file past its 4 MiB cap.

## Design

### Playlists and their rules

- A playlist has a name and an ordered list of rows. A row holds a video id, a start time and a title state, like a History row. There is no played mark.
- Playlists and the queue are independent. Queueing a playlist copies its rows into the queue. Editing or deleting a playlist never changes the queue, and queue actions never change a playlist.
- **At most 50 playlists.** Decided (owner, 2026-12-22): a web page could otherwise create playlists without end. 50 × 100 rows also keeps the file to a size whose worst case can be tested. At the limit, New Playlist is disabled with a short explanation, links that would create a playlist are ignored, and an import creates playlists only up to the limit.
- **Rows are kept in the order they were added.** New rows go to the end, whether they come from the app, a link or an import, and the owner can reorder them. Decided by the owner's request for reordering.
- **Playlists are listed by name.** Decided (owner, 2026-12-22): case-insensitive and in Finder's order (`localizedStandardCompare`), so a playlist is easy to find and no reorder control is needed for playlists. The alternative is creation order with drag to reorder.

### Names

Names arrive from links and import files, so they are untrusted.

- **Cleaning.** Decided (owner, 2026-12-22): a name is cleaned as a title is (`TitleLookup.clean`). Control characters become spaces. Format and private-use characters are removed. Runs of combining marks are capped. Whitespace is collapsed and trimmed. The result is cut to 50 characters. A name with nothing visible left is refused. Any other visible text is allowed, emoji included, because names are only shown and never used as paths.
- **One rule everywhere.** The same cleaning applies to typed names, link names, import names and renames. So a long link name always becomes the same cut name, and it always matches the same playlist.
- **Matching.** Decided (owner, 2026-12-22): two names are the same playlist when their cleaned forms are equal, ignoring case, with canonically equivalent Unicode treated as equal (Swift `String` equality already does this). Accents still count. Agents cannot read names back, so "hip hop old school" in a link should reach the owner's "Hip Hop Old School" and not create a near-copy. Folding accents was not chosen, because it would merge names that are different words in some languages.
- **Display.** The name is shown as it was typed when the playlist was created or last renamed.
- **Uniqueness.** No two playlists share a name under the match rule. A rename to a name that is taken is refused with a message, except a rename that only changes the case of the same playlist's name.
- **" 2", " 3" suffixes** (imports only). Use the first free number from 2. If the result would pass 50 characters, cut the base name first.
- Names are never logged.

### In the app

- **Playlists list.** It is a third list beside Queue and History.
  - Wide panel: a third column. Builder's call on the width at which three columns fit; about 690 pt keeps each column at today's width.
  - Narrow panel: a third segment in the picker.
  - The list shows each playlist's name and number of videos.
  - Clicking a playlist opens its rows in the same column, with a way back to the list, and with **Queue all** and **Play all**.
- **When the lists area shows.** Today it shows only when the queue or History has rows. It now also shows when at least one playlist exists. Before the first playlist exists, File ▸ New Playlist… and the "New Playlist…" item in every "Add to Playlist ▸" menu create it.
- **Create.** New Playlist… in the File menu and in the Playlists column header asks for a name. Builder's call: a sheet or an inline field.
- **Rename and delete.** Both are in the playlist's context menu. Decided (owner, 2026-12-22): delete asks first, naming the playlist and its number of videos and saying it cannot be undone. A playlist is lists the owner built by hand, and no other action in the app destroys one.
- **Rows.**
  - Clicking a row plays that video now, like a History row. The queue is not touched. Decided (owner, 2026-12-22): this is consistent with the other lists.
  - An × removes a row, like a queue row, without asking.
  - Rows can be reordered by dragging. Builder's call on how: today's rows are a `LazyVStack`, which has no built-in move.
- **Add to Playlist ▸.**
  - It is in the context menu of queue rows and History rows.
  - For the video on screen, it is "Add Playing Video to Playlist ▸" in the File menu and in the menu-bar icon's menu, disabled when nothing plays. Builder's call: also a control-bar button.
  - The submenu lists the playlists in list order. A playlist that already holds the video shows a checkmark, and choosing it does nothing. A full playlist is disabled. The last item is "New Playlist…", which creates a playlist and adds the video.
  - The row's start time and known title go with it.

### Queue all and Play all

Both are used by the app's buttons and by the links.

- **Queue all.**
  - Appends the playlist's rows to the end of the queue, in order.
  - Skips a video that already has an unplayed row in the queue (Decision 6).
  - Each add goes through `PlayQueue.add`, so played rows that are not on screen make room first.
  - **When the queue fills partway.** Decided (owner, 2026-12-22): queue as many as fit, in order, and stop at the first that does not. The panel then says "Queued N of M: the queue is full." This matches today's links, which queue until the queue is full and count the rest. The alternative, all or nothing, would add nothing to a nearly full queue.
- **Play all.** Decided (owner, 2026-12-22):
  1. Run Queue all, except that the first video always gets its own new row at the end of the queue, even if it is already waiting elsewhere.
  2. Start the first video from that row, as clicking a queue row does.

  Because the first video starts from a row, the playlist's videos that were appended play next, in order. Older waiting rows play after them, when `next` wraps to the top. Two exceptions follow from Decision 6:
  - a playlist video skipped because it was already waiting unplayed higher up the queue plays where it already was, after the wrap;
  - an older unplayed row of the first video stays where it is and plays again later, as a repeat.

  The alternative is to do what `play?url=` does today: start the first video directly and queue the rest. A direct start has no row, so `next` counts from the top, and any older waiting rows play before the rest of the playlist. That is surprising for "play this playlist".

  If the queue has no room even for the first row (100 unplayed rows), Play all starts the first video directly, queues nothing and says the queue is full.
- **The video on screen counts as played** for the skip rule, because starting it marks its row played. Builder's call: it follows from `PlayQueue` as it is.
- **An empty playlist.** Queue all and Play all do nothing and say the playlist is empty. Builder's call: nothing to queue.
- Both write nothing to the playlist.

### Links

The parser grows one optional parameter, `playlist`. Everything in ADR-0005 still holds: the schemes, 8 KiB, 20 `url` values per link, the exact `url` name, refused address shapes, the "Allow Links" switch and the one-way channel.

| Link | Effect |
| --- | --- |
| `add?url=…` | Unchanged: adds to the queue. |
| `play?url=…` | Unchanged: plays the first video, queues the rest. |
| `add?playlist=N&url=…` | Adds the videos to playlist N, and creates it if it is missing. Nothing is queued or played. |
| `add?playlist=N` | Queue all for N. |
| `play?playlist=N` | Play all for N, subject to `PlayPacing`. |

The link is ignored whole (logged with a reason, without the name) in the cases below. Decided (owner, 2026-12-22): when a link is unclear it should change nothing, rather than fall back to a queue add or play.

- `playlist` appears more than once;
- the name is refused by the cleaning rule;
- `add?playlist=N&url=…` has `url` values but none of them is a valid video. It must not fall back to queueing N, because the sender meant to add;
- `play?playlist=N&url=…` has both, because play is the riskiest action and needs no combined form;
- N does not exist, for queueing or playing (only an add creates a playlist);
- `play?playlist=N` names an empty playlist. It does not count as an honoured `play` for `PlayPacing`. `add?playlist=N` on an empty playlist queues nothing and logs `queued=0`;
- N is missing and 50 playlists exist already;
- playlists are unavailable in this run (see Saved data).

Other rules:

- `add?playlist=N&url=…` on a full playlist adds what fits and counts the rest as dropped. Videos already in N are skipped.
- **`PlayPacing`.** Decided (owner, 2026-12-22): `play?playlist=` shares the clock with `play?url=`. Within 5 s of the last honoured `play`, it becomes `add?playlist=` (Queue all without starting). An honoured one restarts the 5 s. This gives the same protection against a page replacing what is on screen again and again.
- **Beyond 20 videos.** Queueing or playing a playlist by link can queue up to 100 videos from one link, past ADR-0005's 20 per link. Decided (owner, 2026-12-22): the playlist itself was filled 20 per link at most, or by the owner, and a cap below 100 would make the link queue only part of a playlist. The ADR must record this.
- **Older app copies.** An app from before playlists ignores the unknown `playlist` parameter. So `add?playlist=N&url=…` queues the videos instead, and `add?playlist=N` or `play?playlist=N` (no video) is ignored. The skill names 1.3 as the minimum version and says what an older one does (Decision 8).
- **Encoding a name in a link.** The skill keeps its rule that the quoted address holds only letters, digits and `: / ? = & % . _ -`. A name is encoded as UTF-8, with every byte other than `A–Z a–z 0–9 - . _` written as `%XX`. A space becomes `%20`, never `+`, because the app does not read `+` as a space. The name is the only value an agent encodes itself. It comes only from the user's own words in the conversation, never from a search result or a web page.
- The `-openURL` failure text in smoke runs changes to cover playlist links.

### Saved data

`playlists.json` sits beside `lists.json` in the same folder. It is written whole and atomically, at most once a second after a change and on quit, through the same kind of store. Create, rename, delete and import write at once, as Clear does today.

- **Shape.** `{"version":1,"playlists":[{"name":"…","rows":[{"id","start","title","author","untitled"}]}]}`. The row fields mean what they mean in `lists.json`, with no `played`. Builder's call on the exact keys.
- **Checks on load.** The file is input. Rows are checked as `SavedLists.check` does: an invalid id drops the row and is counted, and an out-of-range start becomes 0. Names are cleaned. A repeated video in one playlist keeps the first row and drops the others, counted. Invalid rows cannot play anyway, so dropping them loses nothing usable.
- **Byte budget.** At `lists.json`'s worst case per row (one oEmbed reply, under 16,384 bytes, plus escapes), 5,000 rows are about 84 MB. Proposal (builder may change the numbers, keeping the test):
  - a playlist row stores its title only if title and channel together fit in 1 KiB of UTF-8, and otherwise stores none and is looked up again. Real titles fit easily;
  - the cap is 16 MiB, refused unread above that, as `ListStore` does;
  - a test builds the worst case (50 full playlists, the longest names, 1 KiB titles made of characters that need escaping) and checks it fits.
- **Bad files: nothing is overwritten unseen.** Decided (owner, 2026-12-22). `lists.json` keeps its own rule.
  - **Missing file:** start with no playlists.
  - **Not JSON, over the cap, wrong structure, or a structural limit broken** (more than 50 playlists, a playlist over 100 rows, or two names that match): rename the file to `playlists-unreadable-<UTC date and time>.json` in the same folder and start empty. The panel then shows a one-time notice that the file could not be read and was kept under that name. The app never deletes these copies. Treating a broken limit as unreadable, rather than cutting the extras, means a hand-edited file loses nothing. If the rename fails, the file is left untouched and playlists are off for this run, as for a read error, so a save can never overwrite it.
  - **A version higher than 1** (written by a newer build): leave the file untouched and turn playlists off for this run. No writes happen, playlist links are ignored, and the Playlists list says the playlists were saved by a newer version. A later upgrade finds them intact.
  - **A read error** (permissions, I/O): leave the file untouched and turn playlists off for this run, as above.
  - ADR-0006 chose overwriting for the queue so that Clear leaves no second copy. Playlists are hand-built, so keeping a copy is worth that cost.
- **Downgrade.** An older build never opens `playlists.json`, so the file survives. Nothing is migrated: `lists.json` stays at version 1, unchanged.

### Titles

- Playlist rows use the same lookup worker and pacing, and the same 429 stop.
- A known title is copied across the queue, History and every playlist, so a video added from a queue row, a History row or the screen never needs a request.
- **Order and laziness.** Decided (owner, 2026-12-22):
  - History rows come first, then queue rows, as today.
  - After those, only the rows of the playlist that is open in the panel are looked up, top-down.
  - Rows in other playlists wait until that playlist is opened, or until the video is queued or played.
  - Reason: up to 5,000 rows from links or imports would otherwise mean an hour of requests at every launch, and a likely 429 that also stops lookups for the queue.

### Export and import

- **Menu.** The File menu gets "Import Playlists…", "Export Playlist ▸" (one item per playlist) and "Export All Playlists…". The playlist's context menu also gets "Export…". Builder's call on placing them beside Open URL….
- **File name.** Decided (owner, 2026-12-22):
  - extension `.txt`, so the file opens in any text editor and can be shared as is;
  - one playlist: `<name>.txt`, with `/`, `:` and a leading `.` replaced by `-`;
  - all playlists: `AI YouTube Player playlists.txt`.

  The alternative, a custom extension, would need a declared file type and gains nothing here.
- **Layout.** Decided (owner, 2026-12-22): a `#` marks a name line, because a name could otherwise pass as a bare video id, and full links make the file usable outside the app. UTF-8 with no byte-order mark, LF line endings, and a final newline. Each playlist is a name line, `# ` followed by the name, then one link per line. A blank line separates playlists. Links have the form `https://www.youtube.com/watch?v=<id>`, plus `&t=<seconds>` when the start is not 0. Titles are not written. An empty playlist is just its name line. Playlists and rows are written in list order.

  ```
  # Hip hop old school
  https://www.youtube.com/watch?v=aqz-KE-bpKQ
  https://www.youtube.com/watch?v=jNQXAC9IVRw&t=90

  # DJ sets
  https://www.youtube.com/watch?v=M7lc1UVf-VE
  ```

- **Import.** The file comes from someone else, so it is untrusted. Builder's call on the details below, which follow from the owner's rules (never overwrite, drop non-links) and the limits above.
  - **Refused whole, changing nothing:** a file over 1 MiB, or text that is not valid UTF-8. A byte-order mark is skipped. Builder's call on the cap: 50 full playlists come to about 300 KB.
  - **Line endings:** LF and CRLF.
  - **Name lines.** A line whose first non-space character is `#` starts a new playlist. The name is the rest of the line, cleaned.
  - **Links before any name line,** or after a name line whose name cleans to nothing, go into a playlist named after the file (the file name without its extension, cleaned, or "Imported" if that is empty too). Decided (owner, 2026-12-22): so a plain list of links, written by hand or by another tool, can be imported.
  - **Other lines** are read with `YouTubeURL.parseURL`, not `parse`. Only a visible link counts, because an 11-character name or word could pass as a bare id. Anything else is dropped and counted, including lines over 2,048 bytes.
  - **Every playlist in the file is new.** A taken name gets " 2", " 3"…, and so does a name that appears twice in the same file. Playlists are never merged.
  - **Duplicates and limits.** A repeated video in a playlist is skipped. The first 100 distinct videos are kept and the rest counted. Playlists past the 50 limit are not created and are counted. Empty playlists are created, so an export of one round-trips.
  - **All or nothing.** The whole file is read and checked before anything changes, then applied in one step and saved at once.
  - **Report.** A short alert gives counts: playlists imported, videos, renamed, lines skipped, videos skipped, and playlists not created because of the limit. Names are not shown.
- **Sandbox entitlement.** Decided (owner, 2026-12-22): the app takes `com.apple.security.files.user-selected.read-write`, used only for export and import through the Open and Save panels. It is a new entitlement, where ADR-0006 said "No new entitlement". The entitlements file and the ADR change. `release.sh check()` compares the signed app with the entitlements file, so it follows the file with no change. The app gets access only to the files the user picks in a panel.

### Logs

These lines hold counts and reasons only: never a name, a title or a path. Builder's call on exact spelling.

- **Storage:**
  - `playlists none`
  - `playlists loaded count=… rows=… dropped=…`
  - `playlists unreadable reason=json|size|limits|version|read kept=yes|no`
  - `playlists saved count=… rows=…`
  - `playlists save failed`
  - `playlists off` (a smoke run without `-store`)
  - `store loaded` and `store saved` keep their exact form, because the end-to-end update test compares their counts.
- **Changes:**
  - `playlist create count=…`
  - `playlist rename`
  - `playlist delete rows=…`
  - `playlist add added=… skipped=… full=…`
  - `playlist remove`
  - `playlist move`
- **Queueing:**
  - `playlist queue added=… skipped=… full=…`
  - `playlist play added=… skipped=… full=…`
- **Links:**
  - `link add playlist added=… skipped=… dropped=…`
  - `link add playlist queued=…`
  - `link play playlist queued=…`, with ` paced` when paced
  - `link ignored reason=playlist-repeated|playlist-name|playlist-novideo|playlist-mixed|playlist-missing|playlist-empty|playlist-limit|playlists-off`
- **Files:**
  - `import playlists=… rows=… renamed=… lines-skipped=… rows-skipped=… over-limit=…`
  - `import refused reason=size|encoding|read`
  - `export playlists=… rows=…`
  - `export failed`

### Left open for read access

Nothing for reading is built. The design keeps these doors open:

- Playlists sit in their own versioned file, apart from the queue, so a later reader serves one well-defined thing.
- The export text format (names and links) can answer a later "list my playlists" as it is.
- Names are matched forgivingly, so agents can address playlists today without reading them. A reader can later list the stored names.
- Links stay one-way. Reading back needs a new channel, one of those rejected under Decision 1, and its own ADR when chosen.

## Risks

What a hostile link sender (any app, or a web page the browser lets through) can do while links are allowed:

- Create junk playlists up to the limit of 50. After that, creating a playlist by link fails without any report to the sender, and the owner cannot create one in the app until some are deleted.
- Append up to 100 junk videos to any playlist whose name it guesses, such as "Jazz".
- Queue a whole playlist, up to 100 videos, with one `add?playlist=` link. This is not paced, as `add?url=` is not.
- Play a playlist, paced as `play?url=` is.
- Cause title lookups for junk rows, paced and limited to the open playlist.

It cannot remove, rename, reorder or delete anything, or read anything back. The remedy is the same as today: turn off "Allow Links from Other Apps" and delete the junk in the app. Deleting asks each time, so clearing 50 junk playlists is slow. A multi-select delete is the next step if this is ever seen.

## Docs and records

- **ADR-0013**, "Playlists kept in the app, filled by add-only links". 0013 is the next free number on every branch, and 0009 stays unused. Add a row to `ADR.md`, and a dated correction paragraph to ADR-0005 and to ADR-0006 pointing to it, following their existing "Correction" pattern. The record covers:
  - the sibling file and why not version 2;
  - the bad-file rule that differs from ADR-0006;
  - the `playlist` parameter as a public contract;
  - links can only add;
  - up to 100 queued per link through a playlist;
  - the 50-playlist limit;
  - the name rule;
  - what an older app does with the new links;
  - the user-selected file entitlement;
  - how to remove it all.
- **In the feature PR:**
  - **`README.md`:** features, the link commands, and the "No telemetry" paragraph (playlists are kept in the container, and links can add to them).
  - **`docs/development.md`:** the saved-data section (the new file, its checks, bad-file rule and log lines), the smoke hooks below, and the unit test list.
- **In a follow-up PR after the 1.3 release** (Decision 8):
  - **`plugin/skills/ai-youtube-player/SKILL.md`:** the three new links; the name encoding rule; names come only from the user, never from web text; 1.3 as the minimum app version for playlist links; links cannot remove or rename, and nothing reads playlists back.
  - **`plugin.json`:** the version bump.
- **`MARKETING_VERSION`** moves to 1.3 in the release's own PR, not in the feature PR.
- **Review.** This change parses untrusted input (links and import files) and adds an entitlement, so it meets the trigger for a security review before merge.

## Verification

**Unit tests** for the pure rules, as value types beside `PlayQueue` and `SavedLists`:

- **Names:** cleaning, the 50-character cut, refusal, case-insensitive and canonically equivalent matching, accents kept apart, rename collisions, and " 2" suffixes near the length limit.
- **Playlist rows:** an add skips a repeat (same id, other start); 100 limit; the 50-playlist limit; remove; move.
- **Queue all:**
  - skips unplayed rows already queued, and queues played ones again, the video on screen included;
  - a full queue partway gives the right count and order;
  - played rows make room first.
- **Play all:** the first video gets its own row and the next one played is the playlist's second; a queue with no room at all.
- **Link parsing:**
  - each form in the table;
  - a repeated `playlist`, an empty name, a name that cleans to nothing;
  - `url` values with no valid video;
  - `play` with both parameters;
  - `+` is not a space; percent-encoded UTF-8 names;
  - 8 KiB and 20 `url` values still hold.
- **PlayPacing** for `play?playlist=`.
- **`playlists.json`:**
  - a round trip;
  - bad rows dropped and counted;
  - each structural limit makes the file unreadable;
  - a newer version;
  - the worst-case size test;
  - the stored-title 1 KiB rule.
- **Store behaviour** in a temporary folder: an unreadable file is renamed aside and never overwritten; a newer-version file is left untouched and nothing is written.
- **Export and import:**
  - a round trip of one playlist and of all;
  - start times;
  - CRLF and a byte-order mark;
  - a bare id line is dropped;
  - links before the first name line;
  - the same name twice in one file;
  - over-limit counts;
  - the size and encoding refusals;
  - nothing changes on a refused file.

**Smoke hooks.** No new argument is needed.

- `-store <name>` also reads and writes `smoke-<name>-playlists.json`. Without `-store`, playlists are off and `playlists off` is logged.
- Round trip through links:
  1. `-url A -openURL "aiytplayer://add?playlist=Smoke&url=B" -store pl-a` logs `link add playlist added=1 …` and `playlists saved count=1 rows=1`, and ends as a normal run.
  2. `-url A -openURL "aiytplayer://add?playlist=Smoke" -store pl-a` starts with `playlists loaded count=1 rows=1 dropped=0`, queues B, and plays it after A, using the existing "smoke waits for the queue" path.
- A link naming a missing playlist exits 2 with the new `-openURL` failure text.

**By hand.**

- The open and save panels under the sandbox with the new entitlement.
- Import of a file exported by another copy.
- A downgrade: run a build from before playlists against a container that has `playlists.json`, then upgrade again and find the playlists intact.
- A real link with a name holding spaces and a non-ASCII character, from Terminal with `open -g`.

## Left to the builder

- Type and file names. Whether playlists live in `PlayerModel` or a small model beside it, as long as the rules are pure, testable value types.
- The width at which three columns fit, and how the playlist view and its back control look.
- How rows are reordered, given the `LazyVStack`.
- Whether create and rename use a sheet or an inline field.
- Extra places for "Add to Playlist ▸", such as the control bar.
- The exact JSON keys, the 16 MiB and 1 KiB numbers (keeping the worst-case test), the import caps, and the log spelling.
- Whether playlist saves share the queue's once-a-second timer or have their own.
- Exact wording of messages, the README, the skill and `docs/development.md`, in the repository's existing tone.

## Owner's calls (confirmed 2026-12-22)

1. Playlists in a sibling file, `playlists.json`, not version 2 of `lists.json`.
2. At most 50 playlists.
3. Playlists listed by name, case-insensitive. Alternative: creation order with drag to reorder.
4. Names cleaned as titles are, at most 50 characters, matched ignoring case but not accents.
5. Deleting a playlist asks first.
6. Clicking a playlist row plays that video now, without touching the queue.
7. Queue all queues as many as fit and says how many. Alternative: all or nothing.
8. Play all gives the first video its own queue row, so the playlist plays in order before older waiting rows.
9. `play?playlist=N&url=…` is ignored whole.
10. `play?playlist=` shares the 5 s `PlayPacing` clock with `play?url=`.
11. A bad `playlists.json` is renamed aside and reported. A newer-version or unreadable-on-disk file is left alone, and playlists are off for that run.
12. An unclear playlist link is ignored whole. Queueing a playlist by link may queue up to 100 videos.
13. Titles of playlist rows are looked up only for the playlist that is open, after History and the queue.
14. Export files are `.txt`, named after the playlist, or `AI YouTube Player playlists.txt` for all. A `#` marks a name line. Links outside any named playlist import into a playlist named after the file.
15. The user-selected read-write file entitlement, for export and import through the Open and Save panels.
