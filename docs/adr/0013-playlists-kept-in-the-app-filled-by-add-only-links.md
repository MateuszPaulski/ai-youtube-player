# ADR-0013 — Playlists kept in the app, filled by add-only links

Date: 2026-12-22
Status: proposed

## Context

The owner asked for named playlists that are filled by hand or by an agent and sent to the queue in one step, and for export and import. A playlist never holds the same video twice. The owner first wanted agents to read playlists back, and then chose to keep the links one-way (ADR-0005). The queue and History are in `lists.json`, version 1 (ADR-0006).

## Decision

- Playlists are kept in their own file, `playlists.json`, beside `lists.json` in the container, with its own version 1. `lists.json` does not change. Its version 2 was rejected: every shipped build refuses a version 2 file and overwrites it at its first change, so going back to an older app would wipe the queue, History and every playlist.
- A bad file is not overwritten, which differs from ADR-0006. A file that is not JSON of the expected shape, is over 16 MiB or breaks a limit (more than 50 playlists, a playlist over 100 videos, two names that match, a name with nothing visible) is renamed to `playlists-unreadable-<UTC date and time>.json`, and the app starts with no playlists and says so. A file with a higher version, one that cannot be read and one that cannot be renamed stay where they are, and playlists are off for that run. The queue's file is overwritten so that Clear leaves no second copy; a hand-built list is worth keeping a copy of.
- Links gain one parameter, `playlist`, in three forms:
  - `aiytplayer://add?playlist=N&url=…` adds the videos to playlist N and creates it if it is missing. Nothing is queued or played.
  - `aiytplayer://add?playlist=N` queues all of N.
  - `aiytplayer://play?playlist=N` plays N: the first video starts and the rest are queued. It shares the 5 s pacing of `play?url=…`, and within it queues instead.
- A link that is unclear is ignored whole and changes nothing: `playlist` given twice, a name that cleans to nothing, `url` values with no valid video, `play` with both `playlist` and `url`, queueing or playing a playlist that does not exist, playing an empty one, creating a 51st, or playlists off. It never falls back to a plain `add` or `play`.
- Links can only add, to a playlist or to the queue. No link removes, renames, reorders or deletes a playlist or changes a row in one; those are done in the app. No link reads playlists back. As with any add, queueing a playlist can push the oldest played rows out of a full queue.
- One link can queue up to 100 videos through a playlist, past ADR-0005's 20 per link. The playlist was filled 20 videos per link at most, or by the owner, and a lower cap would make the link queue only part of it. The queue's own limit of 100 still applies, and a video already waiting unplayed is skipped (except the first one of a `play`).
- At most 50 playlists of 100 videos. Without a limit a web page could create playlists without end, and the limit keeps the worst-case file testable.
- A name, whether typed, in a link or in an imported file, is cleaned as a title is and cut to 50 characters and 2,048 bytes of UTF-8. A single character can hold any number of combining scalars, hence the byte cap. Cleaning and cutting repeat until nothing changes, because a cut can leave something that a second cleaning would change, and a saved name must read back unchanged. Two names are one playlist when they are equal after case folding, with characters that show nothing (joiners, variation selectors, fillers, the Braille blank, the object replacement character) left out of the comparison but not out of the name, so that an agent, which cannot read names, still reaches the playlist. Accents count, and look-alike letters (a Cyrillic “а”, a fullwidth “Ｊ”) still make a separate playlist.
- Export and import use a plain text file of names and YouTube links, through the Open and Save panels only. An import only creates playlists. For this the app takes a new entitlement, `com.apple.security.files.user-selected.read-write`, which reaches only the files picked in a panel.

Rejected:

- Playlist files in a folder the user picks, edited by agents: without read access they bring nothing, and they cost a security-scoped bookmark, file watching and conflicting edits.
- AppleScript: a permission prompt for every caller, and more surface.
- A local HTTP server: a listening socket and the `network.server` entitlement.
- Agents reading the app's container: macOS may guard another app's container with a prompt, and the file format would become a public contract.

## Consequences

- The `playlist` parameter is a public contract, like the rest of ADR-0005. Reading playlists back would need a new channel and a new record.
- While links are allowed, any app or web page can create playlists up to the limit of 50, add videos to a playlist whose name it guesses, queue a whole playlist (not paced) and play one (paced). At the limit, no new playlist can be made until the owner deletes one, and each delete asks. A web page or a sandboxed app learns nothing from a link it sends, but a process outside the sandbox on an admin account can read the app’s log lines, and from them tell whether a guessed name exists, how many videos it has and whether a given video is in it; the lines stay because they show agents and tests what a link did. The remedy is the menu switch "Allow Links from Other Apps" and deleting the junk.
- An app before 1.3 ignores `playlist`: `add?playlist=N&url=…` puts the videos in the queue, `play?playlist=N&url=…`, which this version refuses, plays them, and `add?playlist=N` and `play?playlist=N` are ignored. An older app never opens `playlists.json`, so the file survives going back.
- A copy of an unreadable file stays in the container until someone removes it by hand.
- Removing it means deleting `Playlists`, `SavedPlaylists`, `PlaylistStore`, `PlaylistText`, `PlaylistFiles`, `PlaylistMenus`, `PlaylistPrompts`, `PlaylistsColumn`, the playlist code in `PlayerModel`, `LinkCommand`, `PlayQueue` (`addAll`), `QueueView` and the menus, the entitlement, their tests, `project.yml` entries and doc text. `AppFiles` stays, because `ListStore` uses it. Existing files stay in containers unless deleted, and `add?playlist=N&url=…` links then queue, as in an older app.
