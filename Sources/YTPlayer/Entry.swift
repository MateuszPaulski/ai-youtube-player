import Foundation

@main
enum Entry {
    @MainActor static func main() {
        guard W.requested else { return YTPlayerApp.main() }
        // Headless on purpose: no NSApplication, no scene, no window, no Dock icon.
        WarmHarness.shared.start()
        RunLoop.main.run()
    }
}
