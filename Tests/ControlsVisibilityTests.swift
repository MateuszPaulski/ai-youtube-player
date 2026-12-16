import XCTest

final class ControlsVisibilityTests: XCTestCase {
    private func visible(paused: Bool = false, pointer: Bool = false, dragging: Bool = false, smoke: Bool = false) -> Bool {
        ControlsVisibility.isVisible(isPaused: paused, pointerRecent: pointer, dragging: dragging, smoke: smoke)
    }

    func testHiddenWhilePlayingLoadingOrBufferingAndIdle() {
        XCTAssertFalse(visible())
    }

    func testPinnedWhilePausedOrEnded() {
        XCTAssertTrue(visible(paused: true))
    }

    func testShownOnRecentPointerOrDrag() {
        XCTAssertTrue(visible(pointer: true))
        XCTAssertTrue(visible(dragging: true))
    }

    func testForcedInSmokeRun() {
        XCTAssertTrue(visible(smoke: true))
    }
}
