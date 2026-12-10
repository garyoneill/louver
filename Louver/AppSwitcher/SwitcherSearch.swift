import Carbon.HIToolbox
import Foundation

/// What a printable key does in the switcher while nothing has been typed yet. Once the
/// search has text, the same keys are letters of the search instead.
enum SwitcherCommand: Equatable {
    case quit, hide, closeWindow, minimizeWindow
    /// 1–9: jump straight to that app.
    case jump(Int)

    /// Number-row key codes for 1…9. Matched by position, so they need no Shift on layouts
    /// (AZERTY) where the number row types punctuation.
    static let digitKeyCodes: [UInt16] = [0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19]

    /// `keyName` is the key's name in the user's keyboard layout (KeyNames.name), so Q is
    /// the key labelled Q, as it is for ⌘Q.
    init?(keyCode: UInt16, keyName: String) {
        if let digit = Self.digitKeyCodes.firstIndex(of: keyCode) { self = .jump(digit); return }
        switch keyName.uppercased() {
        case "Q": self = .quit
        case "H": self = .hide
        case "W": self = .closeWindow
        case "M": self = .minimizeWindow
        default: return nil
        }
    }
}

/// Matching for the switcher's type-to-filter. Case and accents are ignored, and every word
/// typed has to appear somewhere ("saf inv" finds Safari's "Invoice" window).
enum SwitcherSearch {
    private static let loose: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    static func words(in query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    static func matches(_ text: String, words: [String]) -> Bool {
        words.allSatisfy { text.range(of: $0, options: loose) != nil }
    }

    /// How well an app's name matches, or nil if it doesn't: 3 when the name starts with what
    /// was typed, 2 when one of its words does ("code" in Visual Studio Code), 1 otherwise.
    static func score(name: String, words: [String]) -> Int? {
        guard let first = words.first, matches(name, words: words) else { return nil }
        let anchored = loose.union(.anchored)
        if name.range(of: first, options: anchored) != nil { return 3 }
        let parts = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return parts.contains { $0.range(of: first, options: anchored) != nil } ? 2 : 1
    }

    /// A window is searched by its app's name and its title together.
    static func windowMatches(appName: String, title: String, words: [String]) -> Bool {
        matches(appName + " " + title, words: words)
    }
}

/// Turns a key position into the text it types in the current keyboard layout. Main thread
/// only (Text Input Sources): the event tap sends positions, and the switcher asks here.
enum SwitcherKeyboard {
    static func text(keyCode: UInt16, shift: Bool) -> String? {
        if keyCode == KeyCode.space { return " " }
        // The current layout first (also the layout behind an input method), so titles in any
        // script can be typed; the ASCII-capable one if that has no key map.
        let sources = [TISCopyCurrentKeyboardLayoutInputSource(), TISCopyCurrentASCIICapableKeyboardLayoutInputSource()]
        for source in sources.compactMap({ $0?.takeRetainedValue() }) {
            guard let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { continue }
            let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
            let text = data.withUnsafeBytes { buffer -> String? in
                guard let base = buffer.baseAddress else { return nil }
                var deadKeyState: UInt32 = 0
                var chars = [UniChar](repeating: 0, count: 4)
                var length = 0
                let modifiers = UInt32(shift ? (shiftKey >> 8) & 0xFF : 0)
                let status = UCKeyTranslate(base.assumingMemoryBound(to: UCKeyboardLayout.self), keyCode,
                                            UInt16(kUCKeyActionDown), modifiers, UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeyState,
                                            chars.count, &length, &chars)
                guard status == noErr, length > 0 else { return nil }
                return String(utf16CodeUnits: chars, count: length)
            }
            if let text, !text.isEmpty, text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
                return text
            }
        }
        return nil
    }
}
