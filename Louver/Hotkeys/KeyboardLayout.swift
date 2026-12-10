import Carbon.HIToolbox

enum KeyboardLayout {
    /// The shape of the keyboard actually attached: UK (ISO) or US (ANSI). Anything else,
    /// or nothing reported, counts as UK.
    static var physicalShape: KeyboardShape {
        KBGetLayoutType(Int16(LMGetKbdType())) == UInt32(kKeyboardANSI) ? .us : .uk
    }

    /// The current keyboard layout's identifier, e.g. "com.apple.keylayout.German".
    static var currentID: String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    /// Whether this is a layout on which ⌥ is part of ordinary typing: German (@ and €),
    /// Polish (ą, ę, ł), French, Spanish, the Nordic layouts and so on. On the English
    /// layouts ⌥ only reaches rarely used symbols.
    static var typesLettersWithOption: Bool {
        guard let id = currentID else { return false }
        return !isEnglishLayout(id)
    }

    static func isEnglishLayout(_ id: String) -> Bool {
        let english = ["US", "ABC", "British", "Australian", "Irish", "Canadian", "USInternational",
                       "USExtended", "Dvorak", "DVORAK", "Colemak", "NewZealand", "SouthAfrican"]
        guard let name = id.components(separatedBy: ".").last else { return false }
        // "British-PC" and "Dvorak-Left" are still English; "ABC-AZERTY" and "ABC-QWERTZ" are not.
        return english.contains { name == $0 || ($0 != "ABC" && name.hasPrefix($0 + "-")) }
    }
}
