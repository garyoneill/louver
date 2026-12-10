import Carbon.HIToolbox
import Foundation

/// Human-readable names for virtual key codes, translated through the user's current
/// keyboard layout so a German user sees "Y" where a US user sees "Z".
enum KeyNames {
    private static let special: [UInt16: String] = [
        KeyCode.leftArrow: "←", KeyCode.rightArrow: "→", KeyCode.upArrow: "↑", KeyCode.downArrow: "↓",
        KeyCode.delete: "⌫", KeyCode.forwardDelete: "⌦", KeyCode.returnKey: "↩", KeyCode.tab: "⇥",
        KeyCode.space: "Space", KeyCode.escape: "⎋", KeyCode.home: "↖", KeyCode.end: "↘",
        KeyCode.pageUp: "⇞", KeyCode.pageDown: "⇟", 0x4C: "⌤",
        0x7A: "F1", 0x78: "F2", 0x63: "F3", 0x76: "F4", 0x60: "F5", 0x61: "F6", 0x62: "F7",
        0x64: "F8", 0x65: "F9", 0x6D: "F10", 0x67: "F11", 0x6F: "F12", 0x69: "F13", 0x6B: "F14",
        0x71: "F15", 0x6A: "F16", 0x40: "F17", 0x4F: "F18", 0x50: "F19", 0x5A: "F20",
    ]

    /// US ANSI fallback when the layout can't be queried.
    private static let ansi: [UInt16: String] = [
        0x00: "A", 0x01: "S", 0x02: "D", 0x03: "F", 0x04: "H", 0x05: "G", 0x06: "Z", 0x07: "X",
        0x08: "C", 0x09: "V", 0x0B: "B", 0x0C: "Q", 0x0D: "W", 0x0E: "E", 0x0F: "R", 0x10: "Y",
        0x11: "T", 0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4", 0x16: "6", 0x17: "5", 0x18: "=",
        0x19: "9", 0x1A: "7", 0x1B: "-", 0x1C: "8", 0x1D: "0", 0x1E: "]", 0x1F: "O", 0x20: "U",
        0x21: "[", 0x22: "I", 0x23: "P", 0x25: "L", 0x26: "J", 0x27: "'", 0x28: "K", 0x29: ";",
        0x2A: "\\", 0x2B: ",", 0x2C: "/", 0x2D: "N", 0x2E: "M", 0x2F: ".", 0x32: "`",
    ]

    static func name(for keyCode: UInt16) -> String {
        if let s = special[keyCode] { return s }
        if let s = translate(keyCode), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return s.uppercased()
        }
        return ansi[keyCode] ?? "Key \(keyCode)"
    }

    private static func translate(_ keyCode: UInt16) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        return data.withUnsafeBytes { buffer -> String? in
            guard let base = buffer.baseAddress else { return nil }
            let layout = base.assumingMemoryBound(to: UCKeyboardLayout.self)
            var deadKeyState: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var length = 0
            let status = UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDisplay), 0,
                                        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                        &deadKeyState, chars.count, &length, &chars)
            guard status == noErr, length > 0 else { return nil }
            return String(utf16CodeUnits: chars, count: length)
        }
    }
}
