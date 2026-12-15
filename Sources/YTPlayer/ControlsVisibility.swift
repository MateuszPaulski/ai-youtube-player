enum ControlsVisibility {
    /// The bar stays up while paused or ended, while the pointer has moved recently, while a slider is being dragged and in a smoke run.
    /// Loading and buffering follow the pointer, so a pre-roll ad or consent prompt is not covered.
    static func isVisible(isPaused: Bool, pointerRecent: Bool, dragging: Bool, smoke: Bool) -> Bool {
        isPaused || pointerRecent || dragging || smoke
    }
}
