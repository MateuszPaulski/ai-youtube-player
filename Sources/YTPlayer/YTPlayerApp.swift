import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let allowLinksKey = "allowLinks"

    let model: PlayerModel
    let updater: AppUpdater

    override init() {
        let model = PlayerModel()
        self.model = model
        updater = AppUpdater(model: model)
        super.init()
    }

    /// A smoke run must never take focus; this records whether it did, so the run can fail instead of passing silently.
    static var everActive = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        updater.start()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // YouTubeKit downloads YouTube's player script (about 2.7 MB, cacheable) through URLSession.shared normally once per app run per script address, for native and music alike; the default 20 MB disk cache refuses an entry that size, so a later launch could not reuse it.
        URLCache.shared = URLCache(memoryCapacity: 16 << 20, diskCapacity: 128 << 20)
        guard PlayerModel.smokeTestRequested else { return }
        NSApp.setActivationPolicy(.prohibited)
        // Independent of the player view, so a smoke run whose window is gone still ends.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
            Log.event("failed: smoke deadline")
            exit(2)
        }
    }

    /// Does no window or activation work: whether the app comes forward is up to the caller (`open -g` keeps it back).
    func application(_ application: NSApplication, open urls: [URL]) {
        guard !PlayerModel.smokeTestRequested else { return Log.event("link ignored: smoke run") }
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: Self.allowLinksKey) == nil || defaults.bool(forKey: Self.allowLinksKey) else { return Log.event("link ignored: links are off") }
        for url in urls {
            switch LinkCommand.parse(url) {
            case .success(let command): model.open(command)
            case .failure(let refusal): Log.event(refusal.logLine)
            }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard PlayerModel.smokeTestRequested else { return }
        Self.everActive = true
        Log.event("activated")
    }

    /// A smoke run's only clean exit is `exit(0)` after PLAYING; the 30 s deadline ends one whose window went away.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        Log.event("last window closed")
        return !PlayerModel.smokeTestRequested
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.saveNow()
        guard PlayerModel.smokeTestRequested else { return }
        Log.event("failed: terminated before playing")
        exit(2)
    }
}

@main
struct YTPlayerApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @AppStorage("alwaysOnTop") private var alwaysOnTop = false
    @AppStorage("watchClipboard") private var watchClipboard = true
    @AppStorage(AppDelegate.allowLinksKey) private var allowLinks = true
    @AppStorage("player") private var playerRaw = PlayerKind.embed.rawValue

    var body: some Scene {
        Window("AI YouTube Player", id: "main") {
            ContentView().environment(delegate.model)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 854, height: 480)
        // Without this, SwiftUI re-presents the window's content for every URL event, which restarts the video that is playing.
        .handlesExternalEvents(matching: [])
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open URL…") { delegate.model.showURLField() }
                    .keyboardShortcut("l")
                NewPlaylistItem(model: delegate.model)
                AddPlayingVideoMenu(model: delegate.model)
                Divider()
                PlaylistFileItems(model: delegate.model)
            }
            CommandGroup(after: .appInfo) {
                CheckForUpdatesItem(updater: delegate.updater)
            }
            CommandGroup(after: .pasteboard) {
                Toggle("Watch Clipboard", isOn: $watchClipboard)
                Toggle("Allow Links from Other Apps", isOn: $allowLinks)
            }
            CommandGroup(after: .windowArrangement) {
                Toggle("Always on Top", isOn: $alwaysOnTop)
                    .keyboardShortcut("t", modifiers: [.command, .option])
                playerPicker
            }
        }
        MenuBarExtra("AI YouTube Player", systemImage: "play.rectangle", isInserted: .constant(!PlayerModel.smokeTestRequested)) {
            Button("Open URL…") { delegate.model.showURLField() }
            AddPlayingVideoMenu(model: delegate.model)
            Toggle("Always on Top", isOn: $alwaysOnTop)
            playerPicker
            Toggle("Watch Clipboard", isOn: $watchClipboard)
            Toggle("Allow Links from Other Apps", isOn: $allowLinks)
            CheckForUpdatesItem(updater: delegate.updater)
            Divider()
            Button("Quit AI YouTube Player") { NSApp.terminate(nil) }
        }
        .menuBarExtraStyle(.menu)
    }

    private var playerPicker: some View {
        Picker("Player", selection: Binding(get: { PlayerKind.resolve(playerRaw) }, set: { playerRaw = $0.rawValue })) {
            ForEach(PlayerKind.allCases, id: \.self) { Text($0.title).tag($0) }
        }
    }
}

/// Its own view, so the reads of `isAvailable` and `canCheckForUpdates` are tracked by SwiftUI in both menus.
private struct CheckForUpdatesItem: View {
    let updater: AppUpdater

    var body: some View {
        if updater.isAvailable {
            Button("Check for Updates…") { updater.checkForUpdates() }
                .disabled(!updater.canCheckForUpdates)
        }
    }
}
