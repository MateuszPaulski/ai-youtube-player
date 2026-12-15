import XCTest

final class DragGestureTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 800, height: 450)
    private let centre = CGPoint(x: 400, y: 225)

    func testBelowThresholdIsPending() {
        XCTAssertEqual(DragGesture.decide(down: centre, current: centre, bounds: bounds), .pending)
        XCTAssertEqual(DragGesture.decide(down: centre, current: CGPoint(x: 404, y: 225), bounds: bounds), .pending)
    }

    func testAboveThresholdStartsDrag() {
        XCTAssertEqual(DragGesture.decide(down: centre, current: CGPoint(x: 405, y: 225), bounds: bounds), .startDrag)
        XCTAssertEqual(DragGesture.decide(down: centre, current: CGPoint(x: 402, y: 228), bounds: bounds), .pending)
        XCTAssertEqual(DragGesture.decide(down: centre, current: CGPoint(x: 400, y: 100), bounds: bounds), .startDrag)
    }

    func testBottomBandPassesThrough() {
        let inBand = CGPoint(x: 400, y: 20)
        XCTAssertEqual(DragGesture.decide(down: inBand, current: CGPoint(x: 500, y: 20), bounds: bounds), .passThrough)
        XCTAssertEqual(DragGesture.decide(down: CGPoint(x: 400, y: 55), current: CGPoint(x: 400, y: 55), bounds: bounds), .passThrough)
        XCTAssertEqual(DragGesture.decide(down: CGPoint(x: 400, y: 56), current: CGPoint(x: 400, y: 56), bounds: bounds), .pending)
    }

    func testModifierKeyPassesThrough() {
        XCTAssertEqual(DragGesture.decide(down: centre, current: centre, bounds: bounds, modifierDown: true), .passThrough)
    }

    func testOutsideBoundsPassesThrough() {
        for p in [CGPoint(x: -1, y: 225), CGPoint(x: 400, y: 451), CGPoint(x: 900, y: 225)] {
            XCTAssertEqual(DragGesture.decide(down: p, current: CGPoint(x: p.x + 50, y: p.y), bounds: bounds), .passThrough)
        }
    }

    func testBoundsOffsetIsRespected() {
        let offset = CGRect(x: 100, y: 300, width: 800, height: 450)
        XCTAssertEqual(DragGesture.decide(down: CGPoint(x: 500, y: 340), current: CGPoint(x: 500, y: 340), bounds: offset), .passThrough)
        XCTAssertEqual(DragGesture.decide(down: CGPoint(x: 500, y: 360), current: CGPoint(x: 500, y: 360), bounds: offset), .pending)
    }
}
