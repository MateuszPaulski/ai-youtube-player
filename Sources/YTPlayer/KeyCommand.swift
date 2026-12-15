import AppKit

enum KeyAction: Equatable {
    case togglePlay
    case seek(Double)
    case volume(Double)
    /// A held Space: swallowed so it never reaches the page, but it does nothing.
    case ignore
}

enum KeyCommand {
    static let seekStep = 5.0
    static let volumeStep = 0.1

    /// Nil for keys that are not ours, and for anything typed with Cmd, Ctrl or Opt or into a text field. Seek and volume repeat; play/pause does not.
    static func decide(keyCode: UInt16, modifiers: NSEvent.ModifierFlags.RawValue, editingText: Bool, isRepeat: Bool = false) -> KeyAction? {
        let flags = NSEvent.ModifierFlags(rawValue: modifiers)
        guard !editingText, flags.isDisjoint(with: [.command, .control, .option]) else { return nil }
        switch keyCode {
        case 49: return isRepeat ? .ignore : .togglePlay
        case 123: return .seek(-seekStep)
        case 124: return .seek(seekStep)
        case 126: return .volume(volumeStep)
        case 125: return .volume(-volumeStep)
        default: return nil
        }
    }
}
