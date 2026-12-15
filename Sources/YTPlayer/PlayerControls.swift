import AppKit
import SwiftUI

struct PlayerControls: View {
    static let height: CGFloat = 44

    let state: PlaybackState
    let session: PlayerSession
    @State private var scrub: Double?
    @State private var dragging = false
    @State private var fullScreen = false

    private var visible: Bool {
        ControlsVisibility.isVisible(isPlaying: state.isPlaying, pointerRecent: session.controlsVisible, dragging: dragging, smoke: session.smoke)
    }

    var body: some View {
        HStack(spacing: 10) {
            Button { session.togglePlay() } label: {
                Image(systemName: state.isPlaying ? "pause.fill" : "play.fill").frame(width: 20)
            }
            .accessibilityLabel(state.isPlaying ? "Pause" : "Play")
            Text(TimeFormat.string(scrub ?? state.currentTime)).monospacedDigit()
            Slider(value: Binding(get: { scrub ?? state.currentTime }, set: { scrub = $0 }), in: 0...max(state.duration, 1)) { editing in
                dragging = editing
                if !editing, let target = scrub {
                    session.seek(to: target)
                    scrub = nil
                }
            }
            .disabled(state.duration <= 0)
            Text(TimeFormat.string(state.duration)).monospacedDigit()
            Button { session.toggleMute() } label: {
                Image(systemName: state.isMuted || state.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 20)
            }
            .accessibilityLabel(state.isMuted ? "Unmute" : "Mute")
            Slider(value: Binding(get: { state.volume }, set: { session.setVolume($0) }), in: 0...1) { dragging = $0 }
                .frame(width: 80)
            Button { session.toggleFullScreen() } label: {
                Image(systemName: fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right").frame(width: 20)
            }
            .accessibilityLabel(fullScreen ? "Exit Full Screen" : "Enter Full Screen")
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
        .animation(.easeInOut(duration: 0.2), value: visible)
        .onAppear { fullScreen = session.isFullScreen }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in fullScreen = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in fullScreen = false }
    }
}
