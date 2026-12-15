import SwiftUI
import YouTubeKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { Spike.shared.start() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
enum Entry {
    static func main() {
        // Profiling runs never create NSApplication: no window, no Dock icon, no focus change.
        if YTKProfile.requested {
            Task.detached { exit(await YTKProfile.runDriver()) }
            dispatchMain()
        }
        YTPlayerApp.main()
    }
}

struct YTPlayerApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = PlayerModel()
    @AppStorage("alwaysOnTop") private var alwaysOnTop = false

    var body: some Scene {
        Window("YT Player", id: "main") {
            ContentView().environment(model)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 854, height: 480)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open URL…") { model.phase = .input(error: nil) }
                    .keyboardShortcut("l")
            }
            CommandGroup(after: .windowArrangement) {
                Toggle("Always on Top", isOn: $alwaysOnTop)
                    .keyboardShortcut("t", modifiers: [.command, .option])
            }
        }
    }
}
