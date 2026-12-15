import XCTest

final class ControlsVisibilityTests: XCTestCase {
    private func visible(playing: Bool = true, pointer: Bool = false, dragging: Bool = false, smoke: Bool = false) -> Bool {
        ControlsVisibility.isVisible(isPlaying: playing, pointerRecent: pointer, dragging: dragging, smoke: smoke)
    }

    func testHiddenWhilePlayingAndIdle() {
        XCTAssertFalse(visible())
    }

    func testShownWhilePaused() {
        XCTAssertTrue(visible(playing: false))
    }

    func testShownOnRecentPointerOrDrag() {
        XCTAssertTrue(visible(pointer: true))
        XCTAssertTrue(visible(dragging: true))
    }

    func testForcedInSmokeRun() {
        XCTAssertTrue(visible(smoke: true))
    }
}
