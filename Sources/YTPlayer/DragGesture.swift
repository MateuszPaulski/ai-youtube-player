import CoreGraphics

enum DragDecision: Equatable {
    case passThrough, pending, startDrag
}

enum DragGesture {
    static let threshold: CGFloat = 4
    static let bottomBand: CGFloat = 56

    /// All points share one y-up space (window coordinates), so the bottom band starts at `bounds.minY`.
    static func decide(down: CGPoint, current: CGPoint, bounds: CGRect) -> DragDecision {
        guard bounds.contains(down), down.y >= bounds.minY + bottomBand else { return .passThrough }
        return hypot(current.x - down.x, current.y - down.y) > threshold ? .startDrag : .pending
    }
}
