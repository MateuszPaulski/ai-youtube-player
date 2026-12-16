import AppKit
import XCTest

final class KeyCommandTests: XCTestCase {
    private func decide(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags = [], editing: Bool = false, isRepeat: Bool = false) -> KeyAction? {
        KeyCommand.decide(keyCode: keyCode, modifiers: flags, editingText: editing, isRepeat: isRepeat)
    }

    func testMappedKeys() {
        XCTAssertEqual(decide(49), .togglePlay)
        XCTAssertEqual(decide(123), .seek(-5))
        XCTAssertEqual(decide(124), .seek(5))
        XCTAssertEqual(decide(126), .volume(0.1))
        XCTAssertEqual(decide(125), .volume(-0.1))
    }

    func testHeldSpaceIsSwallowedButDoesNothing() {
        XCTAssertEqual(decide(49, isRepeat: true), .ignore)
        XCTAssertEqual(decide(124, isRepeat: true), .seek(5))
        XCTAssertEqual(decide(125, isRepeat: true), .volume(-0.1))
        XCTAssertNil(decide(49, .command, isRepeat: true))
        XCTAssertNil(decide(49, editing: true, isRepeat: true))
    }

    func testOtherKeysAreNotOurs() {
        XCTAssertNil(decide(0))
        XCTAssertNil(decide(36))
    }

    func testArrowKeyFunctionFlagsDoNotBlock() {
        XCTAssertEqual(decide(124, [.function, .numericPad]), .seek(5))
        XCTAssertEqual(decide(49, .shift), .togglePlay)
    }

    func testCommandControlOptionPassThrough() {
        for flag in [NSEvent.ModifierFlags.command, .control, .option] {
            XCTAssertNil(decide(49, flag))
            XCTAssertNil(decide(124, [flag, .shift]))
        }
    }

    func testTypingIntoATextFieldPassesThrough() {
        XCTAssertNil(decide(49, editing: true))
        XCTAssertNil(decide(123, editing: true))
    }
}
