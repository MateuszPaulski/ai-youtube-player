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

    /// Every start reaches `.playing` here (a typed or copied link, a pushed link, a queue row, a History row, Next, an auto-advance); `didSet` clears the offer for that video.
    var phase: Phase = .input(error: nil) {
        didSet {
            if case .playing(let play) = phase, play.request.id == clipboardOffer?.id { dismissOffer(reason: "playing") }
        }
    }
    var clipboardOffer: VideoRequest?
    private(set) var queue = PlayQueue() { didSet { if queue != oldValue { listsChanged() } } }
    private(set) var history = PlayHistory() { didSet { if history != oldValue { listsChanged() } } }
    /// The on-screen video's title from its History row: nil until looked up, nil again after History is cleared. Never logged.
    var nowPlayingTitle: VideoTitle? {
        guard case .playing(let play) = phase else { return nil }
        return history.title(for: play.request.id)
    }
    /// The queue row the video on screen came from; nil for a direct start or with nothing on screen.
    var currentItem: QueueItem.ID? { if case .playing(let play) = phase { play.item } else { nil } }
    /// Read only while `.playing`; every user play sets it to false, so no stale `true` survives a trip through `.input`.
    var panelOpen = false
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
    private static let lookupGap = Duration.milliseconds(750)

    /// Read from the argument domain only, so a stored default can't change a normal launch: `-url <string> -smokeTest YES`. `-openURL <aiytplayer://…>` (smoke runs only) runs a link through the same parser and model path as one from another app, so the run can check the advance. `-smokeTitle <text>` (smoke runs only) gives the first video a title, since smoke runs look none up and the label could not be checked otherwise. `-store <name>` (smoke runs only) reads and writes `smoke-<name>.json` in place of no file; a normal launch uses `lists.json`.
    init() {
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
        if !smokeTest {
            chosen = ListStore(fileName: "lists.json")
        } else if let name = arguments["store"] as? String {
            if name.range(of: "^[A-Za-z0-9-]{1,32}$", options: .regularExpression) == nil { fail("-store must be 1 to 32 letters, digits or dashes.") }
            chosen = ListStore(fileName: "smoke-\(name).json")
        }
        if let chosen {
            let restored = chosen.load()
            queue = restored.queue
            history = restored.history
            store = chosen
        } else {
            Log.event("store off")
        }
        if let url = arguments["url"] as? String, let request = YouTubeURL.parse(url) {
            start(request)
            if smokeTest, let text = arguments["smokeTitle"] as? String, let title = TitleLookup.clean(text, limit: TitleLookup.maxTitle) {
                resolve(request.id, as: .found(VideoTitle(title: title, author: nil)))
            }
        } else if smokeTest {
            fail("-smokeTest needs a valid -url.")
        }
        if smokeTest, let value = arguments["openURL"] as? String {
            var honoured = false
            if let url = URL(string: value) {
                switch LinkCommand.parse(url) {
                case .success(let command): honoured = open(command) == nil
                case .failure(let refusal): Log.event(refusal.logLine)
                }
            }
            if !honoured { fail("-openURL needs an add or play link with a YouTube video, or one that this run's playlists can honour.") }
        }
        lookUpNextTitle()
    }

    /// At most one write a second: the first change schedules it, later ones ride along. A failed write is not rescheduled; the next change or quitting tries again.
    private func listsChanged() {
        guard store != nil else { return }
        unsaved = true
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Writes an unsaved change at once; called on quit, after a Clear and before a smoke run exits.
    func saveNow() {
        guard let store, unsaved else { return }
        saveTask?.cancel()
        saveTask = nil
        unsaved = !store.save(queue: queue, history: history)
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
        rowsChanged(adding: request.id)
        return true
    }

    /// `play` starts the first video and queues the rest; `add` only queues. A `play` too soon after the last one counts as `add`. Logs counts, never the link. Nil when honoured.
    @discardableResult
    func open(_ command: LinkCommand) -> LinkCommand.Refusal? {
        guard command.playlist == nil else {
            Log.event(LinkCommand.Refusal.playlistsOff.logLine)
            return .playlistsOff
        }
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
        rowsChanged(adding: request.id)
    }

    /// After a row of `id` was added and another may have gone: copies a known title, then lets the worker drop or start a lookup.
    private func rowsChanged(adding id: String) {
        if let title = knownTitle(id) { resolve(id, as: .found(title)) }
        dropUnneededLookup()
        lookUpNextTitle()
    }

    private func knownTitle(_ id: String) -> VideoTitle? { history.title(for: id) ?? queue.title(for: id) }

    private func resolve(_ id: String, as title: TitleState) {
        queue.resolve(id, as: title)
        history.resolve(id, as: title)
    }

    /// One lookup at a time, `lookupGap` apart, and none for a video whose title is already known in either list; History rows come first, top-down, so the video on screen is asked about first. Smoke runs make none, and nothing is asked again once YouTube has refused.
    private func lookUpNextTitle() {
        guard !smokeTest, !lookupsStopped, lookup == nil,
              let id = history.nextLookup?.id ?? queue.nextLookup?.request.id else { return }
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

    /// Cancels the lookup in flight once no row in either list still waits for that video, then moves on.
    private func dropUnneededLookup() {
        guard let id = lookup?.id, !queue.needsTitle(id), !history.needsTitle(id) else { return }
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
        phase = .input(error: message)
        if smokeTest { exit(2) }
    }
}
