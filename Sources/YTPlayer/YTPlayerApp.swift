import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// A prohibited app cannot become active, so a harness run can never take the keyboard focus.
    func applicationWillFinishLaunching(_ notification: Notification) {
        if Handover.requested, !Handover.visible { NSApp.setActivationPolicy(.prohibited) }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard Handover.requested, !Handover.visible else { return }
        Log.event("activated")
        exit(86)
    }

    func applicationDidFinishLaunching(_ notification: Notification) { Spike.shared.start() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct YTPlayerApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = PlayerModel()
    @AppStorage("alwaysOnTop") private var alwaysOnTop = false

    var body: some Scene {
        Window("YT Player", id: "main") {
            if Handover.requested {
                HandoverHost().ignoresSafeArea()
            } else {
                ContentView().environment(model)
            }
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
