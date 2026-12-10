import Foundation
import CoreGraphics

/// A picture of the keyboard, by key position: the main block of an Apple keyboard with the
/// arrow keys beside it. Louver's default shortcuts are laid out by position (U I over J K is
/// the four quarters; Q W E are the thirds, left to right; D and G sit either side of F, which
/// fills), so drawing the keyboard shows that logic at a glance, where a list hides it.
/// Which keyboard the picture is drawn as. The two differ around Return: a UK (ISO) keyboard
/// has a tall Return, a § key at the top left, and an extra key beside each of the left Shift
/// and Return; a US (ANSI) keyboard has a wide Return with \ above it.
enum KeyboardShape: String, CaseIterable, Identifiable, Sendable {
    case uk, us
    var id: String { rawValue }
    var title: String { self == .uk ? "UK" : "US" }
}

enum KeyboardMap {
    struct Key: Identifiable {
        enum Kind: Equatable {
            /// An ordinary key, by its position.
            case key(UInt16)
            /// A key Louver can use as a trigger.
            case trigger(TriggerKey)
            /// A modifier Louver never uses as a trigger (Shift, Control).
            case modifier(String)
        }
        let kind: Kind
        /// Left edge, in key widths from the left of the keyboard.
        let x: CGFloat
        /// Row, top to bottom.
        let row: Int
        /// Width in key widths.
        let width: CGFloat
        /// A UK Return is two rows tall, and narrower in its lower row by this much on the
        /// left (in key widths). Zero for every other key.
        var notch: CGFloat = 0
        var id: String { "\(row)-\(x)" }

        var isTall: Bool { notch > 0 }
    }

    /// Width of the whole picture in key widths: the main block, a gap, and three arrow keys.
    static let columns: CGFloat = 18
    static let rows = 5
    /// Where the arrow keys start.
    static let arrowsX: CGFloat = 15

    static func keys(_ shape: KeyboardShape) -> [Key] { shape == .uk ? ukKeys : usKeys }

    private static let usKeys = makeKeys(.us)
    private static let ukKeys = makeKeys(.uk)

    private static func makeKeys(_ shape: KeyboardShape) -> [Key] {
        var keys: [Key] = []
        func row(_ index: Int, _ items: [(Key.Kind, CGFloat)]) {
            var x: CGFloat = 0
            for (kind, width) in items {
                keys.append(Key(kind: kind, x: x, row: index, width: width))
                x += width
            }
        }
        func plain(_ codes: [UInt16]) -> [(Key.Kind, CGFloat)] { codes.map { (.key($0), 1) } }
        let digits: [UInt16] = [0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19, 0x1D, 0x1B, 0x18]
        let qRow: [UInt16] = [0x0C, 0x0D, 0x0E, 0x0F, 0x11, 0x10, 0x20, 0x22, 0x1F, 0x23, 0x21, 0x1E]
        let aRow: [UInt16] = [0x00, 0x01, 0x02, 0x03, 0x05, 0x04, 0x26, 0x28, 0x25, 0x29, 0x27]
        let zRow: [UInt16] = [0x06, 0x07, 0x08, 0x09, 0x0B, 0x2D, 0x2E, 0x2B, 0x2F, 0x2C]

        switch shape {
        case .us:
            row(0, plain([KeyCode.grave] + digits) + [(.key(KeyCode.delete), 1.5)])
            row(1, [(.key(KeyCode.tab), 1.5)] + plain(qRow + [KeyCode.backslash]))
            row(2, [(.trigger(.capsLock), 1.75)] + plain(aRow) + [(.key(KeyCode.returnKey), 1.75)])
            row(3, [(.modifier("⇧"), 2.25)] + plain(zRow) + [(.modifier("⇧"), 2.25)])
        case .uk:
            // § where the US keyboard has `, which moves down beside the left Shift.
            row(0, plain([KeyCode.section] + digits) + [(.key(KeyCode.delete), 1.5)])
            row(1, [(.key(KeyCode.tab), 1.5)] + plain(qRow))
            // Return: one key wide in this row, running down into the next, where \ sits beside it.
            keys.append(Key(kind: .key(KeyCode.returnKey), x: 13.5, row: 1, width: 1, notch: 0.25))
            row(2, [(.trigger(.capsLock), 1.75)] + plain(aRow + [KeyCode.backslash]))
            row(3, [(.modifier("⇧"), 1.25)] + plain([KeyCode.grave] + zRow) + [(.modifier("⇧"), 2.25)])
        }
        row(4, [(.modifier("⌃"), 1.5), (.trigger(.leftOption), 1.25), (.trigger(.leftCommand), 1.5), (.key(KeyCode.space), 6),
                (.trigger(.rightCommand), 1.5), (.trigger(.rightOption), 1.25), (.modifier("⌃"), 1.5)])
        // The arrows, as on a full-size keyboard: ↑ over ↓, with ← and → either side.
        keys.append(Key(kind: .key(KeyCode.upArrow), x: arrowsX + 1, row: 3, width: 1))
        keys.append(Key(kind: .key(KeyCode.leftArrow), x: arrowsX, row: 4, width: 1))
        keys.append(Key(kind: .key(KeyCode.downArrow), x: arrowsX + 1, row: 4, width: 1))
        keys.append(Key(kind: .key(KeyCode.rightArrow), x: arrowsX + 2, row: 4, width: 1))
        return keys
    }

    /// Every key position the picture shows.
    static func keyCodes(_ shape: KeyboardShape) -> Set<UInt16> {
        Set(keys(shape).compactMap { key -> UInt16? in
            if case .key(let code) = key.kind { return code }
            return nil
        })
    }

    /// What the shortcuts on one trigger look like on the keyboard: the action on each key
    /// (pressed with the trigger alone), and the shortcuts the picture can't hold, which are
    /// the ones that also need ⇧ or ⌃, or sit on a key that isn't drawn (F5, the keypad).
    static func layout(for trigger: TriggerKey, bindings: [WindowAction: KeyBinding], shape: KeyboardShape = .us,
                       includes: (WindowAction) -> Bool = { _ in true }) -> (onKeys: [UInt16: WindowAction], others: [WindowAction]) {
        let drawn = keyCodes(shape)
        var onKeys: [UInt16: WindowAction] = [:]
        var others: [WindowAction] = []
        // In declaration order, the same order the tap resolves duplicates in.
        for action in WindowAction.allCases where includes(action) {
            guard let binding = bindings[action], binding.trigger == trigger else { continue }
            if binding.extras.isEmpty, drawn.contains(binding.keyCode), onKeys[binding.keyCode] == nil {
                onKeys[binding.keyCode] = action
            } else {
                others.append(action)
            }
        }
        return (onKeys, others)
    }
}
