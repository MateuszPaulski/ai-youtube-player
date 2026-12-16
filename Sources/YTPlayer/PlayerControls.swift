import AppKit
import SwiftUI

struct PlayerControls: View {
    static let height: CGFloat = 44

    let state: PlaybackState
    let session: PlayerSession
    var next: (() -> Void)? = nil
    @State private var scrub: Double?
    @State private var dragging = false
    @State private var fullScreen = false

    private var visible: Bool {
        ControlsVisibility.isVisible(isPaused: state.isPaused, pointerRecent: session.controlsVisible, dragging: dragging, smoke: session.smoke)
    }

    var body: some View {
        HStack(spacing: 10) {
            iconButton(state.isPlaying ? "pause.fill" : "play.fill", state.isPlaying ? "Pause" : "Play") { session.togglePlay() }
            if let next { iconButton("forward.end.fill", "Play Next", action: next) }
            Text(TimeFormat.string(scrub ?? state.currentTime)).monospacedDigit()
            Slider(value: Binding(get: { scrub ?? state.currentTime }, set: { if dragging { scrub = $0 } else { session.seek(to: $0) } }), in: 0...max(state.duration, 1)) { editing in
                dragging = editing
                if !editing, let target = scrub {
                    session.seek(to: target)
                    scrub = nil
                }
            }
            .disabled(state.duration <= 0)
            Text(TimeFormat.string(state.duration)).monospacedDigit()
            iconButton(state.isMuted || state.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", state.isMuted ? "Unmute" : "Mute") { session.toggleMute() }
            Slider(value: Binding(get: { state.volume }, set: { session.setVolume($0) }), in: 0...1) { dragging = $0 }
                .frame(width: 80)
            iconButton(fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", fullScreen ? "Exit Full Screen" : "Enter Full Screen") { session.toggleFullScreen() }
        }
        .buttonStyle(.borderless)
        .font(.callout)
        .padding(.horizontal, 12)
        .frame(height: Self.height)
        .background(.ultraThinMaterial)
        .contentShape(Rectangle())
        .environment(\.colorScheme, .dark)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
        .animation(.easeInOut(duration: 0.2), value: visible)
        .onAppear { fullScreen = session.isFullScreen }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in fullScreen = session.isFullScreen }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in fullScreen = session.isFullScreen }
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 20) }.accessibilityLabel(label)
    }
}
