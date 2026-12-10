import Foundation
import CoreGraphics

/// Virtual key codes (kVK_* from Carbon's HIToolbox/Events.h). These are *physical* key
/// positions on an ANSI keyboard, independent of the active keyboard layout.
enum KeyCode {
    static let a: UInt16 = 0x00, s: UInt16 = 0x01, d: UInt16 = 0x02, f: UInt16 = 0x03, g: UInt16 = 0x05, e: UInt16 = 0x0E
    static let equal: UInt16 = 0x18, minus: UInt16 = 0x1B
    static let h: UInt16 = 0x04, z: UInt16 = 0x06, x: UInt16 = 0x07, c: UInt16 = 0x08, v: UInt16 = 0x09
    static let q: UInt16 = 0x0C, w: UInt16 = 0x0D, r: UInt16 = 0x0F, t: UInt16 = 0x11
    static let o: UInt16 = 0x1F, p: UInt16 = 0x23, n: UInt16 = 0x2D, m: UInt16 = 0x2E
    static let u: UInt16 = 0x20, i: UInt16 = 0x22, j: UInt16 = 0x26, k: UInt16 = 0x28
    static let comma: UInt16 = 0x2B, period: UInt16 = 0x2F, grave: UInt16 = 0x32
    /// \ (beside Return on a UK keyboard, above it on a US one) and § (UK keyboards only).
    static let backslash: UInt16 = 0x2A, section: UInt16 = 0x0A
    static let leftBracket: UInt16 = 0x21, rightBracket: UInt16 = 0x1E
    static let returnKey: UInt16 = 0x24, keypadEnter: UInt16 = 0x4C, tab: UInt16 = 0x30, space: UInt16 = 0x31
    static let delete: UInt16 = 0x33, escape: UInt16 = 0x35, forwardDelete: UInt16 = 0x75
    static let leftArrow: UInt16 = 0x7B, rightArrow: UInt16 = 0x7C
    static let downArrow: UInt16 = 0x7D, upArrow: UInt16 = 0x7E
    static let home: UInt16 = 0x73, end: UInt16 = 0x77, pageUp: UInt16 = 0x74, pageDown: UInt16 = 0x79
    /// Caps Lock is remapped to F18 (see CapsLockRemapper) so it can act as a held modifier.
    static let f18: UInt16 = 0x4F
}

/// Device-dependent modifier bits from IOKit's IOLLEvent.h. CGEventFlags carries these in
/// its low 16 bits alongside the device-*independent* flags (.maskCommand etc.). The
/// generic flags can't tell left from right; these bits can.
enum DeviceModifier {
    static let leftControl: UInt64  = 0x0000_0001  // NX_DEVICELCTLKEYMASK
    static let leftShift: UInt64    = 0x0000_0002  // NX_DEVICELSHIFTKEYMASK
    static let rightShift: UInt64   = 0x0000_0004  // NX_DEVICERSHIFTKEYMASK
    static let leftCommand: UInt64  = 0x0000_0008  // NX_DEVICELCMDKEYMASK
    static let rightCommand: UInt64 = 0x0000_0010  // NX_DEVICERCMDKEYMASK
    static let leftOption: UInt64   = 0x0000_0020  // NX_DEVICELALTKEYMASK
    static let rightOption: UInt64  = 0x0000_0040  // NX_DEVICERALTKEYMASK
    static let rightControl: UInt64 = 0x0000_2000  // NX_DEVICERCTLKEYMASK
}

/// Which physical side of the keyboard a modifier is on.
enum KeySide: String, Codable, CaseIterable, Identifiable, Sendable {
    case left, right
    var id: String { rawValue }
    var title: String { self == .left ? "Left" : "Right" }
    var opposite: KeySide { self == .left ? .right : .left }
}

/// The key that has to be held for a shortcut to fire. Left and right ⌘/⌥ are separate
/// triggers, so a shortcut can live on one side while the other keeps its macOS behaviour.
enum TriggerKey: String, Codable, CaseIterable, Identifiable, Sendable {
    case rightCommand, leftCommand, rightOption, leftOption, capsLock

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rightCommand: return "Right Command (⌘)"
        case .leftCommand: return "Left Command (⌘)"
        case .rightOption: return "Right Option (⌥)"
        case .leftOption: return "Left Option (⌥)"
        case .capsLock: return "Caps Lock (⇪)"
        }
    }

    /// Compact form used in menus and the key recorder.
    var symbol: String {
        switch self {
        case .rightCommand: return "Right ⌘"
        case .leftCommand: return "Left ⌘"
        case .rightOption: return "Right ⌥"
        case .leftOption: return "Left ⌥"
        case .capsLock: return "⇪ Caps"
        }
    }

    /// Spoken name for VoiceOver.
    var spokenName: String {
        switch self {
        case .rightCommand: return "Right Command"
        case .leftCommand: return "Left Command"
        case .rightOption: return "Right Option"
        case .leftOption: return "Left Option"
        case .capsLock: return "Caps Lock"
        }
    }

    /// nil for Caps Lock, which has no left/right twin.
    var side: KeySide? {
        switch self {
        case .rightCommand, .rightOption: return .right
        case .leftCommand, .leftOption: return .left
        case .capsLock: return nil
        }
    }

    var isCommand: Bool { self == .rightCommand || self == .leftCommand }
    var isOption: Bool { self == .rightOption || self == .leftOption }

    /// The same modifier on the other side of the keyboard (Caps Lock maps to itself).
    var mirrored: TriggerKey {
        switch self {
        case .rightCommand: return .leftCommand
        case .leftCommand: return .rightCommand
        case .rightOption: return .leftOption
        case .leftOption: return .rightOption
        case .capsLock: return .capsLock
        }
    }

    /// This modifier moved onto the given side.
    func on(_ side: KeySide) -> TriggerKey {
        guard let current = self.side else { return self }
        return current == side ? self : mirrored
    }
}

/// Optional extra modifiers that may be held together with the trigger (e.g. Right ⌥ ⇧ ←).
struct ExtraModifiers: OptionSet, Codable, Hashable, Sendable {
    let rawValue: Int
    static let shift = ExtraModifiers(rawValue: 1 << 0)
    static let control = ExtraModifiers(rawValue: 1 << 1)

    var symbols: String {
        (contains(.control) ? "⌃" : "") + (contains(.shift) ? "⇧" : "")
    }
}

/// A single shortcut: trigger + optional extras + a key.
struct KeyBinding: Codable, Hashable, Sendable {
    var trigger: TriggerKey
    var keyCode: UInt16
    var extras: ExtraModifiers = []

    /// The non-trigger part, e.g. "⇧←".
    var keyDisplay: String { extras.symbols + KeyNames.name(for: keyCode) }

    /// Spoken form for VoiceOver, e.g. "Right Option, Shift, Left Arrow".
    var spokenName: String {
        var parts = [trigger.spokenName]
        if extras.contains(.control) { parts.append("Control") }
        if extras.contains(.shift) { parts.append("Shift") }
        let key = KeyNames.name(for: keyCode)
        let names: [String: String] = ["←": "Left Arrow", "→": "Right Arrow", "↑": "Up Arrow", "↓": "Down Arrow",
                                       "⌫": "Delete", "⌦": "Forward Delete", "↩": "Return", "⇥": "Tab", "⎋": "Escape"]
        parts.append(names[key] ?? key)
        return parts.joined(separator: ", ")
    }
}
