import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// A smoke run must never take focus; this records whether it did, so the run can fail instead of passing silently.
    @MainActor static var everActive = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        if PlayerModel.smokeTestRequested { NSApp.setActivationPolicy(.prohibited) }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard PlayerModel.smokeTestRequested else { return }
        Self.everActive = true
        Log.event("activated")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct YTPlayerApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = PlayerModel()
    @AppStorage("alwaysOnTop") private var alwaysOnTop = false
    @AppStorage("watchClipboard") private var watchClipboard = true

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
            }
        }
        MenuBarExtra("YT Player", systemImage: "play.rectangle", isInserted: .constant(!PlayerModel.smokeTestRequested)) {
            Button("Open URL…") { model.showURLField() }
            Toggle("Always on Top", isOn: $alwaysOnTop)
            Toggle("Watch Clipboard", isOn: $watchClipboard)
            Divider()
            Button("Quit YT Player") { NSApp.terminate(nil) }
        }
        .menuBarExtraStyle(.menu)
    }
}
