import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// A smoke run must never take focus; this records whether it did, so the run can fail instead of passing silently.
    @MainActor static var everActive = false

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
        guard PlayerModel.smokeTestRequested else { return }
        Log.event("failed: terminated before playing")
        exit(2)
    }
}

@main
struct YTPlayerApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = PlayerModel()
    @AppStorage("alwaysOnTop") private var alwaysOnTop = false
    @AppStorage("watchClipboard") private var watchClipboard = true
    @AppStorage("player") private var playerRaw = PlayerKind.embed.rawValue

    var body: some Scene {
        Window("YT Player", id: "main") {
            ContentView().environment(model)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 854, height: 480)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open URL…") { model.showURLField() }
                    .keyboardShortcut("l")
            }
            CommandGroup(after: .pasteboard) {
                Toggle("Watch Clipboard", isOn: $watchClipboard)
            }
            CommandGroup(after: .windowArrangement) {
                Toggle("Always on Top", isOn: $alwaysOnTop)
                    .keyboardShortcut("t", modifiers: [.command, .option])
                playerPicker
            }
        }
        MenuBarExtra("YT Player", systemImage: "play.rectangle", isInserted: .constant(!PlayerModel.smokeTestRequested)) {
            Button("Open URL…") { model.showURLField() }
            Toggle("Always on Top", isOn: $alwaysOnTop)
            playerPicker
            Toggle("Watch Clipboard", isOn: $watchClipboard)
            Divider()
            Button("Quit YT Player") { NSApp.terminate(nil) }
        }
        .menuBarExtraStyle(.menu)
    }

    private var playerPicker: some View {
        Picker("Player", selection: Binding(get: { PlayerKind.resolve(playerRaw) }, set: { playerRaw = $0.rawValue })) {
            ForEach(PlayerKind.allCases, id: \.self) { Text($0.title).tag($0) }
        }
    }
}
