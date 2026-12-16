import CoreGraphics

enum DragDecision: Equatable {
    case passThrough, pending, startDrag
}

enum DragGesture {
    static let threshold: CGFloat = 4

    /// All points share one y-up space (window coordinates). `overContent` is false when something of ours (controls, banner) covers the press.
    /// A press with a modifier key (Ctrl-click, Shift-click ...) belongs to the page.
    static func decide(down: CGPoint, current: CGPoint, bounds: CGRect, overContent: Bool, modifierDown: Bool = false) -> DragDecision {
        guard !modifierDown, overContent, bounds.contains(down) else { return .passThrough }
        return hypot(current.x - down.x, current.y - down.y) > threshold ? .startDrag : .pending
    }
}
