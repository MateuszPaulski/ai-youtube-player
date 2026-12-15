import AppKit
import XCTest

final class KeyCommandTests: XCTestCase {
    private func decide(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags = [], editing: Bool = false) -> KeyAction? {
        KeyCommand.decide(keyCode: keyCode, modifiers: flags.rawValue, editingText: editing)
    }

    func testMappedKeys() {
        XCTAssertEqual(decide(49), .togglePlay)
        XCTAssertEqual(decide(123), .seek(-5))
        XCTAssertEqual(decide(124), .seek(5))
        XCTAssertEqual(decide(126), .volume(0.1))
        XCTAssertEqual(decide(125), .volume(-0.1))
    }

    func testHeldSpaceIsSwallowedButDoesNothing() {
        XCTAssertEqual(KeyCommand.decide(keyCode: 49, modifiers: 0, editingText: false, isRepeat: true), .ignore)
        XCTAssertEqual(KeyCommand.decide(keyCode: 124, modifiers: 0, editingText: false, isRepeat: true), .seek(5))
        XCTAssertEqual(KeyCommand.decide(keyCode: 125, modifiers: 0, editingText: false, isRepeat: true), .volume(-0.1))
        XCTAssertNil(KeyCommand.decide(keyCode: 49, modifiers: NSEvent.ModifierFlags.command.rawValue, editingText: false, isRepeat: true))
        XCTAssertNil(KeyCommand.decide(keyCode: 49, modifiers: 0, editingText: true, isRepeat: true))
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
