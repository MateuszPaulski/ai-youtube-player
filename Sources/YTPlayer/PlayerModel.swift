import AppKit
import Observation

@MainActor @Observable
final class PlayerModel {
    enum Phase: Equatable {
        case input(error: String?)
        case playing(Play)
    }

    /// `-smokeTest YES` runs invisibly and muted; read before the model exists so the app delegate can act on it.
    nonisolated static var smokeTestRequested: Bool {
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        return (arguments["smokeTest"] as? String).map { NSString(string: $0).boolValue } ?? false
    }

    /// Every start reaches `.playing` here (a typed or copied link, a pushed link, a queue row, a History row, Next, an auto-advance, a restored video); `didSet` clears the offer for that video.
    var phase: Phase = .input(error: nil) {
        didSet {
            if case .playing(let play) = phase, play.request.id == clipboardOffer?.id { dismissOffer(reason: "playing") }
        }
    }
    var clipboardOffer: VideoRequest?
    private(set) var queue = PlayQueue() { didSet { if queue != oldValue { listsChanged() } } }
    private(set) var history = PlayHistory() { didSet { if history != oldValue { listsChanged() } } }
    private(set) var playlists = Playlists() { didSet { if playlists != oldValue { playlistsChanged() } } }
    /// Nil when playlists work.
    private(set) var playlistsOff: PlaylistsOff?
    /// The name an unreadable playlists file was kept under at this launch.
    private(set) var keptPlaylistsFile: String?
    /// True from a playlists write that failed until one that works.
    private(set) var playlistsSaveFailed = false
    /// The playlist open in the panel.
    var openPlaylist: Playlist.ID? {
        didSet { if openPlaylist != oldValue { rowsChanged(adding: openPlaylist.flatMap { playlists[$0] }?.rows.map(\.id) ?? []) } }
    }
    /// One line under the URL field.
    private(set) var notice: String?
    /// The on-screen video's title from its History row: nil until looked up, nil again after History is cleared. Never logged.
    var nowPlayingTitle: VideoTitle? {
        guard case .playing(let play) = phase else { return nil }
        return history.title(for: play.request.id)
    }
    /// The queue row the video on screen came from; nil for a direct start or with nothing on screen.
    var currentItem: QueueItem.ID? { if case .playing(let play) = phase { play.item } else { nil } }
    var playingRequest: VideoRequest? { if case .playing(let play) = phase { play.request } else { nil } }
    /// Read only while `.playing`. `play` closes it, so no stale `true` survives a trip through `.input`; Play all with a notice opens it again.
    var panelOpen = false { didSet { if !panelOpen { notice = nil } } }
    /// True while Sparkle shows an update or alert window; the player window stops floating over it.
    var sparkleWindowShown = false
    let smokeTest: Bool
    private let argumentPlayer: String?
    @ObservationIgnored weak var window: NSWindow?
    let clipboard = ClipboardWatcher()
    @ObservationIgnored private var offerTimeout: Task<Void, Never>?
    @ObservationIgnored private var plays = 0
    @ObservationIgnored private var lastPlayLink: ContinuousClock.Instant?
    @ObservationIgnored private var lookup: (id: String, task: Task<Void, Never>)?
    @ObservationIgnored private var nextLookupAt = ContinuousClock.now
    @ObservationIgnored private var lookupsStopped = false
    @ObservationIgnored private var store: ListStore?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var unsaved = false
    @ObservationIgnored private var playlistStore: PlaylistStore?
    @ObservationIgnored private var playlistsUnsaved = false
    /// Nil in a smoke run.
    @ObservationIgnored private var resumeStore: ResumeStore?
    /// Closing the window tears the player down before the app terminates, but the kept state keeps its values.
    @ObservationIgnored private var loadedPlayer: (play: Play, state: PlaybackState)?
    @ObservationIgnored private var endedPlay: Play?
    private static let lookupGap = Duration.milliseconds(750)

    /// Read from the argument domain only, so a stored default can't change a normal launch: `-url <string> -smokeTest YES`. `-openURL <aiytplayer://…>` (smoke runs only) runs a link through the same parser and model path as one from another app, so the run can check the advance. `-smokeTitle <text>` (smoke runs only) gives the first video a title, since smoke runs look none up and the label could not be checked otherwise. `-store <name>` (smoke runs only) reads and writes `smoke-<name>.json` and `smoke-<name>-playlists.json` in place of no files; a normal launch uses `lists.json`, `playlists.json` and `resume.json`.
    /// Tests pass `fileURL`, so they never touch the app's own folder.
    init(fileURL: (String) -> URL? = AppFiles.url(fileName:)) {
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        smokeTest = Self.smokeTestRequested
        argumentPlayer = arguments["player"] as? String
        clipboard.playingID = { [weak self] in
            guard let self, case .playing(let play) = phase else { return nil }
            return play.request.id
        }
        clipboard.onOffer = { [weak self] in self?.offer($0) }
        if smokeTest, let argumentPlayer, PlayerKind.parse(argumentPlayer) == nil {
            fail("-player must be one of: \(PlayerKind.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        var chosen: ListStore?
        var playlistsFile: String?
        var resumed: ResumePoint?
        if !smokeTest {
            chosen = fileURL("lists.json").map(ListStore.init(url:))
            playlistsFile = "playlists.json"
            resumeStore = fileURL("resume.json").map(ResumeStore.init(url:))
            // Taken even when `-url` wins, so the point is used up.
            resumed = resumeStore?.take()
        } else if let name = arguments["store"] as? String {
            if name.range(of: "^[A-Za-z0-9-]{1,32}$", options: .regularExpression) == nil { fail("-store must be 1 to 32 letters, digits or dashes.") }
            chosen = fileURL("smoke-\(name).json").map(ListStore.init(url:))
            playlistsFile = "smoke-\(name)-playlists.json"
        }
        if let chosen {
            let restored = chosen.load()
            queue = restored.queue
            history = restored.history
            store = chosen
        } else {
            Log.event("store off")
        }
        openPlaylists(fileName: playlistsFile, fileURL: fileURL)
        if let url = arguments["url"] as? String, let request = YouTubeURL.parse(url) {
            start(request)
            if smokeTest, let text = arguments["smokeTitle"] as? String, let title = TitleLookup.clean(text, limit: TitleLookup.maxTitle) {
                resolve(request.id, as: .found(VideoTitle(title: title, author: nil)))
            }
        } else if smokeTest {
            fail("-smokeTest needs a valid -url.")
        } else if let resumed {
            restore(resumed)
        }
        if smokeTest, let value = arguments["openURL"] as? String {
            let honoured = URL(string: value).map { open($0) } ?? false
            if !honoured { fail("-openURL needs an add or play link with a YouTube video, or one that this run's playlists can honour.") }
        }
        // A title that only a playlist knows is copied to the restored rows here, so it costs no request.
        rowsChanged(adding: history.items.map(\.id) + queue.items.map(\.request.id))
    }

    /// Not through `start`: History and the lists stay as they were.
    private func restore(_ point: ResumePoint) {
        plays += 1
        let item = queue.item(at: point.row, for: point.request.id)
        phase = .playing(Play(request: point.request, serial: plays, item: item, resume: point))
        Log.event("resume id=\(point.request.id) row=\(item == nil ? "no" : "yes")")
    }

    /// Called once per launch. A nil name is a smoke run without `-store`.
    private func openPlaylists(fileName: String?, fileURL: (String) -> URL?) {
        guard let fileName else {
            Log.event("playlists off")
            playlistsOff = .smoke
            return
        }
        guard let url = fileURL(fileName) else {
            playlistsOff = .unreadable
            return
        }
        switch PlaylistStore.open(url) {
        case .ready(let opened, let restored, let keptAs):
            playlists = restored
            playlistStore = opened
            keptPlaylistsFile = keptAs
        case .off(let reason):
            playlistsOff = reason
        }
    }

    private func listsChanged() {
        guard store != nil else { return }
        unsaved = true
        scheduleSave()
    }

    private func playlistsChanged() {
        guard playlistStore != nil else { return }
        playlistsUnsaved = true
        scheduleSave()
    }

    /// At most one write a second: the first change schedules it, later ones ride along. A failed write is not rescheduled; the next change or quitting tries again.
    private func scheduleSave() {
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Writes unsaved changes at once; called on quit, after a Clear, when a link creates a playlist and before a smoke run exits.
    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        if let store, unsaved { unsaved = !store.save(queue: queue, history: history) }
        if let playlistStore, playlistsUnsaved {
            playlistsUnsaved = !playlistStore.save(playlists)
            playlistsSaveFailed = playlistsUnsaved
        }
    }

    func playerLoaded(_ play: Play, state: PlaybackState) {
        loadedPlayer = (play, state)
        // A player switch restarts a finished video, and its new state has no duration yet, which reads as the end.
        endedPlay = nil
    }

    /// A finished video that plays again is no longer finished, even near its end or with no known length.
    func playerPlaying() { endedPlay = nil }

    /// Also saves the video on screen for the next launch, unless it has finished.
    func saveForQuit() {
        saveNow()
        guard let resumeStore, case .playing(let play) = phase else { return }
        let row = queue.items.firstIndex { $0.id == play.item }
        if let loadedPlayer, loadedPlayer.play == play {
            let state = loadedPlayer.state
            guard endedPlay != play || !AutoAdvance.atEnd(time: state.currentTime, duration: state.duration) else { return }
            let position = PlaybackRules.resumeTime(currentTime: state.currentTime, duration: state.duration, fallback: Double(play.request.start))
            resumeStore.save(ResumePoint(request: play.request, position: position, volume: state.volume, muted: state.isMuted, row: row))
        } else if var point = play.resume {
            point.row = row
            resumeStore.save(point)
        }
    }

    /// A smoke run plays what `-player` says (the embed without it), never the choice stored by the menu.
    func playerKind(stored: String) -> PlayerKind { PlayerKind.resolve(smokeTest ? argumentPlayer : stored) }

    /// Shows the URL field, with the window in front and ready for typing even if another app was active: over the video while one plays, otherwise in the window.
    func showURLField() {
        if case .playing = phase { panelOpen = true } else { phase = .input(error: nil) }
        NSApp.activate()
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    func setClipboardWatching(_ on: Bool) {
        clipboard.setEnabled(on && !smokeTest)
        if !on { dismissOffer(reason: "off") }
    }

    private func offer(_ request: VideoRequest) {
        guard request != clipboardOffer else { return }
        Log.event("clipboard offer")
        let wasShowing = clipboardOffer != nil
        clipboardOffer = request
        offerTimeout?.cancel()
        offerTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            self?.dismissOffer(reason: "timeout")
        }
        // Raises the window without activating the app, so typing elsewhere is not interrupted.
        if !wasShowing, let window, !window.isMiniaturized { window.orderFrontRegardless() }
    }

    func acceptOffer() {
        guard let request = clipboardOffer else { return }
        Log.event("clipboard play id=\(request.id)")
        clearOffer()
        play(request)
    }

    func queueOffer() {
        guard let request = clipboardOffer else { return }
        Log.event("clipboard queue id=\(request.id)")
        guard enqueue(request) else { return }
        clearOffer()
    }

    func play(_ request: VideoRequest, item: QueueItem.ID? = nil) {
        panelOpen = false
        start(request, item: item)
    }

    /// False only when the queue is full and no played row can be dropped. Never starts playback.
    @discardableResult
    func enqueue(_ request: VideoRequest) -> Bool {
        guard let added = queue.add(request, keeping: currentItem) else {
            Log.event("queue full id=\(request.id)")
            return false
        }
        if let dropped = added.dropped { Log.event("queue drop id=\(dropped.request.id)") }
        Log.event("queue add id=\(request.id) count=\(queue.items.count)")
        rowsChanged(adding: [request.id])
        return true
    }

    /// False when the link is not honoured; the log says why.
    @discardableResult
    func open(_ url: URL) -> Bool {
        switch LinkCommand.parse(url) {
        case .success(let command): return open(command) == nil
        case .failure(let refusal):
            Log.event(refusal.logLine)
            return false
        }
    }

    /// `play` starts the first video and queues the rest; `add` only queues. A `play` too soon after the last one counts as `add`. Logs counts, never the link. Nil when honoured.
    @discardableResult
    func open(_ command: LinkCommand) -> LinkCommand.Refusal? {
        if let name = command.playlist { return open(command, playlist: name) }
        let now = ContinuousClock.now
        let action = PlayPacing.action(for: command.action, now: now, lastPlay: lastPlayLink)
        var requests = command.requests[...]
        if action == .play, let first = requests.popFirst() {
            lastPlayLink = now
            play(first)
        }
        var queued = 0
        for request in requests where enqueue(request) { queued += 1 }
        Log.event("link \(action == .play ? "play" : "add") queued=\(queued) dropped=\(command.dropped + requests.count - queued)\(action != command.action ? " paced" : "")")
        return nil
    }

    /// With videos, `add` fills the named playlist and creates it if missing; without, the playlist is queued or played.
    private func open(_ command: LinkCommand, playlist name: PlaylistName) -> LinkCommand.Refusal? {
        if let refusal = playlistsOff == nil ? command.refusal(in: playlists) : .playlistsOff {
            Log.event(refusal.logLine)
            return refusal
        }
        let existing = playlists.named(name)
        if !command.requests.isEmpty {
            // `refusal(in:)` has already ruled out creating past the limit.
            guard let id = existing?.id ?? playlists.create(name) else {
                Log.event(LinkCommand.Refusal.playlistLimit.logLine)
                return .playlistLimit
            }
            if existing == nil { Log.event("playlist create count=\(playlists.items.count)") }
            let result = playlists.add(command.requests, to: id)
            Log.event("link add playlist added=\(result.added) skipped=\(result.skipped) dropped=\(command.dropped + result.full)")
            rowsChanged(adding: command.requests.map(\.id))
            if existing == nil { saveNow() }
        } else if let existing {
            let now = ContinuousClock.now
            let action = PlayPacing.action(for: command.action, now: now, lastPlay: lastPlayLink)
            if action == .play { lastPlayLink = now }
            let queued = send(existing, play: action == .play).ids.count
            Log.event("link \(action == .play ? "play" : "add") playlist queued=\(queued)\(action != command.action ? " paced" : "")")
        }
        return nil
    }

    /// Queues the videos not already waiting. `play` starts the first from its new row, or with no row when the queue has no room.
    private func send(_ playlist: Playlist, play: Bool) -> BulkAdd {
        let requests = playlist.rows.map(\.request)
        let added = queue.addAll(requests, keeping: currentItem, firstAlways: play)
        for dropped in added.dropped { Log.event("queue drop id=\(dropped.request.id)") }
        Log.event("playlist \(play ? "play" : "queue") added=\(added.ids.count) skipped=\(added.skipped) full=\(added.full)")
        rowsChanged(adding: queue.items.filter { added.ids.contains($0.id) }.map(\.request.id))
        if play, let first = requests.first {
            if let id = added.ids.first {
                playItem(queue.items.first { $0.id == id }, reason: "playlist")
            } else {
                self.play(first)
            }
        }
        return added
    }

    func queuePlaylist(_ id: Playlist.ID) { sendFromPanel(id, play: false) }

    func playPlaylist(_ id: Playlist.ID) { sendFromPanel(id, play: true) }

    private func sendFromPanel(_ id: Playlist.ID, play: Bool) {
        notice = nil
        guard let playlist = playlists[id] else { return }
        guard !playlist.rows.isEmpty else {
            notice = "This playlist is empty."
            return
        }
        notice = send(playlist, play: play).notice
        // Starting a video closes the panel, which would hide the notice.
        if play, notice != nil { panelOpen = true }
    }

    func clearNotice() { notice = nil }

    func dismissKeptPlaylistsFile() { keptPlaylistsFile = nil }

    /// With playlists off there are none, so the other edits find no id.
    @discardableResult
    func createPlaylist(_ name: PlaylistName, adding request: VideoRequest? = nil) -> Playlist.ID? {
        guard playlistsOff == nil, let id = playlists.create(name) else { return nil }
        Log.event("playlist create count=\(playlists.items.count)")
        if let request { addToPlaylist(request, id) }
        saveNow()
        return id
    }

    func addToPlaylist(_ request: VideoRequest, _ id: Playlist.ID) {
        guard playlists[id] != nil else { return }
        let result = playlists.add([request], to: id)
        Log.event("playlist add added=\(result.added) skipped=\(result.skipped) full=\(result.full)")
        rowsChanged(adding: [request.id])
    }

    func importPlaylists(_ parsed: PlaylistText.Parsed) -> ImportReport {
        guard playlistsOff == nil else { return ImportReport() }
        var edited = playlists
        let report = edited.importing(parsed)
        let newRows = Set(edited.items.filter { playlists[$0.id] == nil }.flatMap { $0.rows.map(\.id) })
        playlists = edited
        rowsChanged(adding: Array(newRows))
        saveNow()
        Log.event("import playlists=\(report.playlists) rows=\(report.rows) renamed=\(report.renamed) lines-skipped=\(report.linesSkipped) rows-skipped=\(report.rowsSkipped) over-limit=\(report.overLimit)")
        return report
    }

    func importDetails(_ report: ImportReport) -> String {
        playlistsSaveFailed && report.playlists > 0 ? "\(report.details)\nThey could not be saved yet." : report.details
    }

    /// False when another playlist has the name, or the id is gone.
    @discardableResult
    func renamePlaylist(_ id: Playlist.ID, to name: PlaylistName) -> Bool {
        guard playlists[id]?.name != name else { return true }
        guard playlists.rename(id, to: name) else { return false }
        Log.event("playlist rename")
        saveNow()
        return true
    }

    func deletePlaylist(_ id: Playlist.ID) {
        guard let deleted = playlists.delete(id) else { return }
        Log.event("playlist delete rows=\(deleted.rows.count)")
        if openPlaylist == id { openPlaylist = nil }
        dropUnneededLookup()
        saveNow()
    }

    func removeFromPlaylist(_ videoID: String, _ id: Playlist.ID) {
        guard playlists.removeRow(videoID, from: id) else { return }
        Log.event("playlist remove")
        dropUnneededLookup()
    }

    func movePlaylistRow(_ videoID: String, in id: Playlist.ID, toOffset: Int) {
        if playlists.moveRow(videoID, in: id, toOffset: toOffset) { Log.event("playlist move") }
    }

    func playQueued(_ id: QueueItem.ID) { playItem(queue.items.first { $0.id == id }, reason: "row") }

    func playNext() { playItem(queue.next(after: currentItem), reason: "next") }

    func playPrevious() { playItem(queue.previous(before: currentItem), reason: "previous") }

    func removeQueued(_ id: QueueItem.ID) {
        if queue.remove(id) != nil { dropUnneededLookup() }
    }

    /// Never touches the video on screen.
    func clearQueue() {
        let count = queue.items.count
        guard count > 0 else { return }
        queue.removeAll()
        Log.event("queue clear count=\(count)")
        dropUnneededLookup()
        saveNow()
    }

    /// Never touches the video on screen or the queue.
    func clearHistory() {
        let count = history.items.count
        guard count > 0 else { return }
        history.removeAll()
        Log.event("history clear count=\(count)")
        dropUnneededLookup()
        saveNow()
    }

    /// Called by the session on ENDED; the panel is left alone, so a list being edited stays open while the next item starts behind it.
    func playerEnded(_ play: Play, time: Double, duration: Double) {
        endedPlay = play
        guard case .playing(let current) = phase else { return }
        let next = queue.next(after: current.item)
        guard AutoAdvance.shouldAdvance(ended: play, current: current, hasNext: next != nil, time: time, duration: duration),
              let next else { return }
        Log.event("queue play id=\(next.request.id) reason=ended")
        start(next.request, item: next.id)
    }

    private func playItem(_ item: QueueItem?, reason: String) {
        guard let item else { return }
        Log.event("queue play id=\(item.request.id) reason=\(reason)")
        play(item.request, item: item.id)
    }

    private func start(_ request: VideoRequest, item: QueueItem.ID? = nil) {
        plays += 1
        if let item { queue.markPlayed(item) }
        phase = .playing(Play(request: request, serial: plays, item: item))
        history.record(request)
        Log.event("history add id=\(request.id) count=\(history.items.count)")
        rowsChanged(adding: [request.id])
    }

    /// After rows of `ids` were added and others may have gone: copies known titles, then lets the worker drop or start a lookup.
    private func rowsChanged(adding ids: [String]) {
        for id in ids {
            if let title = knownTitle(id) { resolve(id, as: .found(title)) }
        }
        dropUnneededLookup()
        lookUpNextTitle()
    }

    private func knownTitle(_ id: String) -> VideoTitle? { history.title(for: id) ?? queue.title(for: id) ?? playlists.title(for: id) }

    private func resolve(_ id: String, as title: TitleState) {
        queue.resolve(id, as: title)
        history.resolve(id, as: title)
        playlists.resolve(id, as: title)
    }

    /// One lookup at a time, `lookupGap` apart, and none for a video whose title is already known; History rows come first, top-down, so the video on screen is asked about first, then the queue, then the open playlist. Smoke runs make none, and nothing is asked again once YouTube has refused.
    private func lookUpNextTitle() {
        guard !smokeTest, !lookupsStopped, lookup == nil,
              let id = history.nextLookup?.id ?? queue.nextLookup?.request.id ?? playlists.nextLookup(in: openPlaylist)?.id else { return }
        lookup = (id, Task { [weak self] in
            guard let due = self?.nextLookupAt else { return }
            try? await Task.sleep(until: due, clock: .continuous)
            guard !Task.isCancelled else { return }
            guard self?.lookupsStopped == false else {
                self?.lookup = nil
                return
            }
            self?.nextLookupAt = .now + Self.lookupGap
            let result = await TitleLookup.fetch(id: id)
            self?.nextLookupAt = .now + Self.lookupGap
            guard let self else { return }
            if case .refused = result, !lookupsStopped {
                lookupsStopped = true
                Log.event("title lookups stopped: status 429")
            }
            guard !Task.isCancelled else { return }
            switch result {
            case .found(let title):
                resolve(id, as: .found(title))
            case .failed:
                resolve(id, as: .failed)
            case .unavailable:
                resolve(id, as: .unavailable)
            case .refused:
                resolve(id, as: .failed)
            }
            lookup = nil
            lookUpNextTitle()
        })
    }

    /// Cancels the lookup in flight once no row in History, the queue or the open playlist still waits for that video, then moves on.
    private func dropUnneededLookup() {
        guard let id = lookup?.id, !queue.needsTitle(id), !history.needsTitle(id), !playlists.needsTitle(id, in: openPlaylist) else { return }
        lookup?.task.cancel()
        lookup = nil
        lookUpNextTitle()
    }

    func dismissOffer(reason: String) {
        guard clipboardOffer != nil else { return }
        Log.event("clipboard dismiss reason=\(reason)")
        clearOffer()
    }

    private func clearOffer() {
        offerTimeout?.cancel()
        offerTimeout = nil
        clipboardOffer = nil
    }

    func fail(_ message: String) {
        Log.event("failed: \(message)")
        notice = nil
        phase = .input(error: message)
        if smokeTest { exit(2) }
    }
}
