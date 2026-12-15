import CoreGraphics

enum DragDecision: Equatable {
    case passThrough, pending, startDrag
}

enum DragGesture {
    static let threshold: CGFloat = 4
    static let bottomBand: CGFloat = 56

    /// All points share one y-up space (window coordinates), so the bottom band starts at `bounds.minY`.
    /// A press with a modifier key (Ctrl-click, Shift-click ...) belongs to the page.
    static func decide(down: CGPoint, current: CGPoint, bounds: CGRect, modifierDown: Bool = false) -> DragDecision {
        guard !modifierDown, bounds.contains(down), down.y >= bounds.minY + bottomBand else { return .passThrough }
        return hypot(current.x - down.x, current.y - down.y) > threshold ? .startDrag : .pending
    }
}
