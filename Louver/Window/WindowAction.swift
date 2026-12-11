import Foundation

/// Every action Louver can perform. Each can be bound to a shortcut and appears in the menu.
enum WindowAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case leftThird, centerThird, rightThird, leftTwoThirds, rightTwoThirds
    case fill, center, restore
    case larger, smaller
    case almostFill, maximizeHeight
    /// Stretches the window from one side of the screen to the other, keeping its height.
    case maximizeWidth
    /// Several windows at once: the window you're in beside the one you used before it, or
    /// your most recent windows on the display sharing it equally.
    case sideBySide, tileAll
    /// Move keyboard focus to the nearest window in a direction.
    case focusLeft, focusRight, focusUp, focusDown
    case nextDisplay, previousDisplay
    case previousApp, nextApp

    /// The direction (dx, dy in screen space, y down) of a focus action.
    var focusDirection: (dx: Int, dy: Int)? {
        switch self {
        case .focusLeft: return (-1, 0)
        case .focusRight: return (1, 0)
        case .focusUp: return (0, -1)
        case .focusDown: return (0, 1)
        default: return nil
        }
    }

    enum Group: String, CaseIterable, Sendable {
        case switching, snapping
        var title: String { self == .switching ? "App Switcher" : "Snapping" }
    }

    var id: String { rawValue }

    var group: Group {
        switch self {
        case .previousApp, .nextApp: return .switching
        default: return .snapping
        }
    }

    var title: String {
        switch self {
        case .leftHalf: return "Left Half"
        case .rightHalf: return "Right Half"
        case .topHalf: return "Top Half"
        case .bottomHalf: return "Bottom Half"
        case .topLeft: return "Top Left Quarter"
        case .topRight: return "Top Right Quarter"
        case .bottomLeft: return "Bottom Left Quarter"
        case .bottomRight: return "Bottom Right Quarter"
        case .leftThird: return "Left Third"
        case .centerThird: return "Centre Third"
        case .rightThird: return "Right Third"
        case .leftTwoThirds: return "Left Two-Thirds"
        case .rightTwoThirds: return "Right Two-Thirds"
        case .almostFill: return "Almost Fill"
        case .maximizeHeight: return "Full Height"
        case .maximizeWidth: return "Full Width"
        case .sideBySide: return "Side by Side"
        case .tileAll: return "Tile Windows"
        case .focusLeft: return "Focus Window Left"
        case .focusRight: return "Focus Window Right"
        case .focusUp: return "Focus Window Above"
        case .focusDown: return "Focus Window Below"
        case .larger: return "Larger"
        case .smaller: return "Smaller"
        case .fill: return "Fill Screen"
        case .center: return "Centre"
        case .restore: return "Undo"
        case .nextDisplay: return "Next Display"
        case .previousDisplay: return "Previous Display"
        case .previousApp: return "Previous App"
        case .nextApp: return "Next App"
        }
    }

    /// A name short enough to sit on a keycap.
    var shortTitle: String {
        switch self {
        case .leftHalf: return "Left"
        case .rightHalf: return "Right"
        case .topHalf: return "Top"
        case .bottomHalf: return "Bottom"
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        case .leftThird: return "Left ⅓"
        case .centerThird: return "Centre ⅓"
        case .rightThird: return "Right ⅓"
        case .leftTwoThirds: return "Left ⅔"
        case .rightTwoThirds: return "Right ⅔"
        case .almostFill: return "Almost Fill"
        case .maximizeHeight: return "Full Height"
        case .maximizeWidth: return "Full Width"
        case .sideBySide: return "Side by Side"
        case .tileAll: return "Tile"
        case .focusLeft: return "Focus Left"
        case .focusRight: return "Focus Right"
        case .focusUp: return "Focus Above"
        case .focusDown: return "Focus Below"
        case .larger: return "Larger"
        case .smaller: return "Smaller"
        case .fill: return "Fill"
        case .center: return "Centre"
        case .restore: return "Undo"
        case .nextDisplay: return "Next Display"
        case .previousDisplay: return "Prev Display"
        case .previousApp: return "Previous App"
        case .nextApp: return "Next App"
        }
    }

    /// Halves can cycle 1/2 → 2/3 → 1/3 on repeated presses (optional, off by default).
    var cycles: Bool {
        switch self {
        case .leftHalf, .rightHalf, .topHalf, .bottomHalf: return true
        default: return false
        }
    }

    /// For "press again to move to the next display": the direction a repeated press travels
    /// (−1 left, +1 right) and the layout the window takes on arrival, so a left half pressed
    /// again lands as the right half of the display to its left.
    var displayHop: (step: Int, arrival: WindowAction)? {
        switch self {
        case .leftHalf: return (-1, .rightHalf)
        case .rightHalf: return (1, .leftHalf)
        case .leftThird: return (-1, .rightThird)
        case .rightThird: return (1, .leftThird)
        case .leftTwoThirds: return (-1, .rightTwoThirds)
        case .rightTwoThirds: return (1, .leftTwoThirds)
        case .topLeft: return (-1, .topRight)
        case .topRight: return (1, .topLeft)
        case .bottomLeft: return (-1, .bottomRight)
        case .bottomRight: return (1, .bottomLeft)
        default: return nil
        }
    }

    /// The shortcut each action ships with.
    ///
    /// One rule: hold Right ⌥ and press one key. No Shift, and nothing to remember about
    /// which trigger an action is on. Right ⌘ ← / → is the exception, because it opens the
    /// app switcher, which then stays open for as long as Right ⌘ is held.
    ///
    /// The keys follow where the window lands, or the action's initial:
    ///
    ///     U I       Q W E         ← ↑ ↓ →   halves        F  fill      ⌫  undo
    ///     J K       D F G         [ ]       displays      C  center    = −  larger / smaller
    ///   quarters                  A almost fill   H full height   X full width   S side by side   T tile all
    ///
    /// Q W E are the thirds (left, center, right). D and G are the two-thirds, either side
    /// of F, which fills: the row reads wide-left, whole screen, wide-right.
    ///
    /// Right ⌥ plus a letter normally types a symbol (ƒ, ∂, å). Those stay available on the
    /// left ⌥ key, and anyone who needs Right ⌥ for typing can move every shortcut to Caps
    /// Lock in one step (Settings › Shortcuts).
    var defaultBinding: KeyBinding? {
        func option(_ keyCode: UInt16) -> KeyBinding { KeyBinding(trigger: .rightOption, keyCode: keyCode) }
        switch self {
        case .leftHalf: return option(KeyCode.leftArrow)
        case .rightHalf: return option(KeyCode.rightArrow)
        case .topHalf: return option(KeyCode.upArrow)
        case .bottomHalf: return option(KeyCode.downArrow)
        case .fill: return option(KeyCode.f)
        case .center: return option(KeyCode.c)
        case .restore: return option(KeyCode.delete)
        // Quarters: the square U I / J K.
        case .topLeft: return option(KeyCode.u)
        case .topRight: return option(KeyCode.i)
        case .bottomLeft: return option(KeyCode.j)
        case .bottomRight: return option(KeyCode.k)
        // Thirds: Q W E, three keys in a row. Two-thirds: D and G, either side of F (fill).
        case .leftThird: return option(KeyCode.q)
        case .centerThird: return option(KeyCode.w)
        case .rightThird: return option(KeyCode.e)
        case .leftTwoThirds: return option(KeyCode.d)
        case .rightTwoThirds: return option(KeyCode.g)
        // By initial.
        case .almostFill: return option(KeyCode.a)
        case .maximizeHeight: return option(KeyCode.h)
        // Full Width: X, for across (W is the centre third, in the row of thirds).
        case .maximizeWidth: return option(KeyCode.x)
        case .sideBySide: return option(KeyCode.s)
        case .tileAll: return option(KeyCode.t)
        // Larger / Smaller: + and −, as for zooming.
        case .larger: return option(KeyCode.equal)
        case .smaller: return option(KeyCode.minus)
        // Displays: [ and ], as for back and forward.
        case .previousDisplay: return option(KeyCode.leftBracket)
        case .nextDisplay: return option(KeyCode.rightBracket)
        // Apps.
        case .previousApp: return KeyBinding(trigger: .rightCommand, keyCode: KeyCode.leftArrow)
        case .nextApp: return KeyBinding(trigger: .rightCommand, keyCode: KeyCode.rightArrow)
        // Focus by direction needs the arrows, and every plain arrow is taken (halves on
        // Right ⌥, apps on Right ⌘), so these are the only defaults with Shift.
        case .focusLeft: return KeyBinding(trigger: .rightCommand, keyCode: KeyCode.leftArrow, extras: .shift)
        case .focusRight: return KeyBinding(trigger: .rightCommand, keyCode: KeyCode.rightArrow, extras: .shift)
        case .focusUp: return KeyBinding(trigger: .rightCommand, keyCode: KeyCode.upArrow, extras: .shift)
        case .focusDown: return KeyBinding(trigger: .rightCommand, keyCode: KeyCode.downArrow, extras: .shift)
        }
    }

    /// The defaults before the one-key Right ⌥ scheme. A saved shortcut that still equals
    /// its entry here was never changed by the user, so it's safe to move to the new default.
    static let previousDefaultBindings: [WindowAction: KeyBinding] = {
        func command(_ keyCode: UInt16, shift: Bool = false) -> KeyBinding {
            KeyBinding(trigger: .rightCommand, keyCode: keyCode, extras: shift ? .shift : [])
        }
        func optionShift(_ keyCode: UInt16) -> KeyBinding { KeyBinding(trigger: .rightOption, keyCode: keyCode, extras: .shift) }
        return [
            .fill: command(KeyCode.f), .center: command(KeyCode.c),
            .topLeft: command(KeyCode.u), .topRight: command(KeyCode.i), .bottomLeft: command(KeyCode.j), .bottomRight: command(KeyCode.k),
            .leftThird: command(KeyCode.m), .centerThird: command(KeyCode.comma), .rightThird: command(KeyCode.period),
            .leftTwoThirds: command(KeyCode.o), .rightTwoThirds: command(KeyCode.p),
            .larger: command(KeyCode.equal), .smaller: command(KeyCode.minus),
            .almostFill: command(KeyCode.f, shift: true), .sideBySide: command(KeyCode.s, shift: true), .tileAll: command(KeyCode.t, shift: true),
            .maximizeHeight: optionShift(KeyCode.upArrow),
            .nextDisplay: optionShift(KeyCode.rightArrow), .previousDisplay: optionShift(KeyCode.leftArrow),
        ]
    }()

    /// Name used in louver:// links, e.g. "left-half".
    var urlName: String {
        rawValue.reduce(into: "") { result, ch in
            if ch.isUppercase { result += "-" + ch.lowercased() } else { result.append(ch) }
        }
    }

    init?(urlName: String) {
        let name = urlName.lowercased()
        // The names the app itself shows for these two also work in links.
        let aliases: [String: WindowAction] = ["full-height": .maximizeHeight, "full-width": .maximizeWidth, "undo": .restore,
                                               "centre": .center, "centre-third": .centerThird]
        guard let match = aliases[name] ?? WindowAction.allCases.first(where: { $0.urlName == name }) else { return nil }
        self = match
    }

    static var defaultBindings: [WindowAction: KeyBinding] {
        var result: [WindowAction: KeyBinding] = [:]
        for action in allCases { if let b = action.defaultBinding { result[action] = b } }
        return result
    }
}
