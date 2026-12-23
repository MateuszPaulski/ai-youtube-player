# ADR-0006 — Queue and History are kept in a JSON file in the app's container

Date: 2026-12-16
Status: proposed

## Context

The owner asked to keep the queue and History between restarts. Both were in memory only. The app is sandboxed with `app-sandbox` and `network.client` only.

## Decision

- One file, `<Application Support>/<bundle id>/lists.json` in the container, shaped `{ "version": 1, "queue": [...], "history": [...] }`, written whole and atomically, at most once a second after a change and on quit. No new entitlement.
- Kept: per row the video id, start time, played mark (queue) and a found title and channel. Pending and failed titles are not kept and are looked up again, paced as before, at the next launch. Row ids are reassigned.
- The file is input: rows are checked as a pasted link is (id, start), titles are cleaned as a looked-up title is and one over a reply's size counts as no title, at most 100 rows per list, History duplicates collapsed. An unreadable, other-version or over-4-MiB file is ignored, logged without content, and overwritten at the next change. The size cap is above what the app can write: a row holds one oEmbed reply (at most 16,384 bytes) plus escapes, so 200 rows stay under 3.4 MB.
- Nothing starts at launch; no row is current.
- Smoke runs use no file unless `-store <name>` names a separate one.
- Rejected: UserDefaults (preferences, and the argument domain overrides it); a database (one small list).

## Consequences

- What you watched is now on disk until you clear it: the file sits in the container (readable by your user account and by backups). Clear removes it from the file, not from backups or freed disk blocks.
- Rows pushed by `aiytplayer://` links (ADR-0005) now survive a restart; Clear is the remedy.
- Restored rows without titles cost one paced request each per launch, stopped by a 429 for that launch; a video YouTube gave a definite no for (status 400, 401, 404 or 410, or an unusable reply) is stored as `untitled` and not asked again, so ids of videos that do not exist cost one request in all.
- A crash or force-quit loses at most the last second of changes.
- An older build that finds a newer file version starts empty and overwrites it at its first change.
- Removing it means deleting `SavedLists`, `ListStore`, the store code in `PlayerModel`, the `saveNow` calls, `-store`, their tests and doc text; existing files stay in containers unless deleted.

**Correction (2026-12-22).** Playlists are kept beside this file in `playlists.json`, with their own version, size cap and bad-file rule: a file that cannot be used is kept, not overwritten ([ADR-0013](0013-playlists-kept-in-the-app-filled-by-add-only-links.md)). The app now has `com.apple.security.files.user-selected.read-write`, to export and import playlists, so "No new entitlement" no longer holds. `lists.json` is unchanged.

**Correction (2026-12-23).** The video that was on screen at quit now opens at the next launch, paused, and the queue row it came from is current again, so "Nothing starts at launch; no row is current" no longer holds. Nothing plays by itself. The video and its position are kept in a file of their own, `resume.json`, and `lists.json` is unchanged ([ADR-0014](0014-come-back-to-the-video-on-screen-paused.md)).
