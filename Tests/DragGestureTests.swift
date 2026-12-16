import XCTest

final class DragGestureTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 800, height: 450)
    private let centre = CGPoint(x: 400, y: 225)

    func testBelowThresholdIsPending() {
        XCTAssertEqual(DragGesture.decide(down: centre, current: centre, bounds: bounds, overContent: true), .pending)
        XCTAssertEqual(DragGesture.decide(down: centre, current: CGPoint(x: 404, y: 225), bounds: bounds, overContent: true), .pending)
    }

    func testAboveThresholdStartsDrag() {
        XCTAssertEqual(DragGesture.decide(down: centre, current: CGPoint(x: 405, y: 225), bounds: bounds, overContent: true), .startDrag)
        XCTAssertEqual(DragGesture.decide(down: centre, current: CGPoint(x: 402, y: 228), bounds: bounds, overContent: true), .pending)
        XCTAssertEqual(DragGesture.decide(down: centre, current: CGPoint(x: 400, y: 100), bounds: bounds, overContent: true), .startDrag)
    }

    func testBottomOfContentDrags() {
        XCTAssertEqual(DragGesture.decide(down: CGPoint(x: 400, y: 20), current: CGPoint(x: 400, y: 20), bounds: bounds, overContent: true), .pending)
        XCTAssertEqual(DragGesture.decide(down: CGPoint(x: 400, y: 20), current: CGPoint(x: 500, y: 20), bounds: bounds, overContent: true), .startDrag)
    }

    func testPressNotOverContentPassesThrough() {
        XCTAssertEqual(DragGesture.decide(down: centre, current: CGPoint(x: 500, y: 225), bounds: bounds, overContent: false), .passThrough)
    }

    func testModifierKeyPassesThrough() {
        XCTAssertEqual(DragGesture.decide(down: centre, current: centre, bounds: bounds, overContent: true, modifierDown: true), .passThrough)
    }

    func testOutsideBoundsPassesThrough() {
        for p in [CGPoint(x: -1, y: 225), CGPoint(x: 400, y: 451), CGPoint(x: 900, y: 225)] {
            XCTAssertEqual(DragGesture.decide(down: p, current: CGPoint(x: p.x + 50, y: p.y), bounds: bounds, overContent: true), .passThrough)
        }
    }

    func testBoundsOffsetIsRespected() {
        let offset = CGRect(x: 100, y: 300, width: 800, height: 450)
        XCTAssertEqual(DragGesture.decide(down: CGPoint(x: 500, y: 290), current: CGPoint(x: 500, y: 290), bounds: offset, overContent: true), .passThrough)
        XCTAssertEqual(DragGesture.decide(down: CGPoint(x: 500, y: 310), current: CGPoint(x: 500, y: 310), bounds: offset, overContent: true), .pending)
    }
}
