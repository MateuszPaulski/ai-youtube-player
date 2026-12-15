enum ControlsVisibility {
    /// The bar stays up while paused, while the pointer has moved recently, while a slider is being dragged and in a smoke run.
    static func isVisible(isPlaying: Bool, pointerRecent: Bool, dragging: Bool, smoke: Bool) -> Bool {
        !isPlaying || pointerRecent || dragging || smoke
    }
}
