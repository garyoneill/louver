import Foundation

/// Checks shortcuts against common macOS shortcuts and against each other, and suggests
/// one-click fixes.
///
/// The user picks which side's ⌘/⌥ keep their normal behaviour (`normalSide`, Left by
/// default). A Louver shortcut on that side that matches a system shortcut is a real
/// clash (e.g. Left ⌘C would stop copying). Choosing the side moves Louver's shortcuts off
/// it (`movingOff`); one set there by hand afterwards gets an offer to move it to the other
/// side or to Caps Lock. The same combo on the *other* side is fine; we just note that the normal side
/// still does the usual thing.
enum ShortcutConflicts {
    struct Warning: Hashable {
        enum Kind { case duplicate, clash, note }
        var kind: Kind
        var text: String
        /// Suggested replacement triggers, best first.
        var fixes: [TriggerKey] = []
    }

    // Values are verb phrases completing "⌘C would no longer …".
    private static let commandShortcuts: [UInt16: String] = [
        KeyCode.c: "copy", KeyCode.v: "paste", KeyCode.x: "cut", KeyCode.z: "undo", KeyCode.a: "select all",
        KeyCode.s: "save", KeyCode.f: "open Find", KeyCode.q: "quit apps", KeyCode.w: "close windows",
        KeyCode.t: "open new tabs", KeyCode.n: "create new documents", KeyCode.o: "open files", KeyCode.p: "print",
        KeyCode.h: "hide apps", KeyCode.m: "minimise windows", KeyCode.r: "reload",
        KeyCode.tab: "open the App Switcher", KeyCode.space: "open Spotlight",
        KeyCode.grave: "cycle through windows", KeyCode.comma: "open app Settings",
        KeyCode.leftArrow: "jump to the start of a line, or go Back",
        KeyCode.rightArrow: "jump to the end of a line, or go Forward",
        KeyCode.upArrow: "jump to the top of a document", KeyCode.downArrow: "jump to the end of a document",
        KeyCode.delete: "delete to line start, or Move to Trash",
    ]

    private static let commandShiftShortcuts: [UInt16: String] = [
        KeyCode.z: "redo", KeyCode.leftArrow: "select to the start of a line", KeyCode.rightArrow: "select to the end of a line",
        KeyCode.upArrow: "select to the top", KeyCode.downArrow: "select to the end",
        0x14: "take screenshots", 0x15: "take screenshots", 0x17: "open screenshot tools", KeyCode.n: "create new folders",
    ]

    private static let optionShortcuts: [UInt16: String] = [
        KeyCode.leftArrow: "move one word left", KeyCode.rightArrow: "move one word right",
        KeyCode.upArrow: "move by paragraph", KeyCode.downArrow: "move by paragraph",
        KeyCode.delete: "delete the previous word", KeyCode.forwardDelete: "delete the next word",
    ]

    /// What the plain macOS combo does, or nil if it isn't a common shortcut.
    static func systemMeaning(of binding: KeyBinding) -> String? {
        if binding.trigger.isCommand {
            let table = binding.extras.contains(.shift) ? commandShiftShortcuts : commandShortcuts
            guard binding.extras.subtracting(.shift).isEmpty else { return nil }
            return table[binding.keyCode]
        }
        if binding.trigger.isOption {
            if binding.extras.isEmpty, let meaning = optionShortcuts[binding.keyCode] { return meaning }
            if binding.extras.subtracting(.shift).isEmpty, KeyNames.isCharacterKey(binding.keyCode) {
                return "type special characters"
            }
        }
        return nil
    }

    static func warnings(for action: WindowAction, in bindings: [WindowAction: KeyBinding],
                         normalSide: KeySide, title: (WindowAction) -> String = { $0.title }) -> [Warning] {
        guard let binding = bindings[action] else { return [] }
        var result: [Warning] = []

        if let other = WindowAction.allCases.first(where: { $0 != action && bindings[$0] == binding }) {
            // Earlier actions win a shared shortcut, so say which one actually fires.
            let wins = (WindowAction.allCases.firstIndex(of: other) ?? 0) < (WindowAction.allCases.firstIndex(of: action) ?? 0)
            result.append(Warning(kind: .duplicate,
                                  text: wins ? "\(title(other)) already uses this. Pick another shortcut."
                                             : "Also set for \(title(other)), which won’t work."))
        }

        guard let side = binding.trigger.side, let meaning = systemMeaning(of: binding) else { return result }
        let mod = binding.trigger.isCommand ? "⌘" : "⌥"
        // Apple's order: ⌃ and ⇧ before ⌘ or ⌥ ("⇧⌘Z").
        let combo = "\(binding.extras.symbols)\(mod)\(KeyNames.name(for: binding.keyCode))"
        if side == normalSide {
            // Real clash: this side is meant to keep the normal behaviour.
            result.append(Warning(
                kind: .clash,
                text: "Overrides \(side.title) \(combo) (\(meaning)).",
                fixes: [binding.trigger.mirrored, .capsLock]))
        } else {
            result.append(Warning(
                kind: .note,
                text: "\(normalSide.title) \(combo) still works as usual. Only \(side.title) \(combo) is used by Louver."))
        }
        return result
    }

    /// Every shortcut that clashes with a normal-side system shortcut.
    static func clashingActions(in bindings: [WindowAction: KeyBinding], normalSide: KeySide) -> [WindowAction] {
        WindowAction.allCases.filter { action in
            warnings(for: action, in: bindings, normalSide: normalSide).contains { $0.kind == .clash }
        }
    }
}

extension ShortcutConflicts {
    /// Moves a group's shortcuts from one trigger key to another, keeping their keys. Anything
    /// already on the new key, in any group, moves to the old one: the two keys swap, so
    /// picking the key App Switching uses for Window Snapping never leaves two shortcuts on
    /// the same keys (where only one of them would work).
    static func movingGroup(_ group: WindowAction.Group, from old: TriggerKey, to new: TriggerKey,
                            in bindings: [WindowAction: KeyBinding]) -> [WindowAction: KeyBinding] {
        func duplicates(_ b: [WindowAction: KeyBinding]) -> Int { b.count - Set(b.values).count }
        var updated = bindings
        for action in WindowAction.allCases {
            guard let trigger = bindings[action]?.trigger else { continue }
            if trigger == old, action.group == group {
                updated[action]?.trigger = new
            } else if trigger == new {
                updated[action]?.trigger = old
            }
        }
        guard duplicates(updated) > duplicates(bindings) else { return updated }
        // Still a clash (two unrelated shortcuts shared a key across the two triggers): swap
        // the two triggers everywhere, which can never put two shortcuts on the same keys.
        var swapped = bindings
        for action in WindowAction.allCases {
            guard let trigger = bindings[action]?.trigger else { continue }
            if trigger == old { swapped[action]?.trigger = new } else if trigger == new { swapped[action]?.trigger = old }
        }
        return swapped
    }
}

extension ShortcutConflicts {
    /// Takes Louver's shortcuts off the side that macOS keeps: each one on `side` moves to the
    /// same key on the other side. Called when that side is chosen, so nobody has to move
    /// them by hand. Caps Lock shortcuts stay where they are.
    static func movingOff(_ side: KeySide, in bindings: [WindowAction: KeyBinding]) -> [WindowAction: KeyBinding] {
        func duplicates(_ b: [WindowAction: KeyBinding]) -> Int { b.count - Set(b.values).count }
        var moved = bindings
        for (action, binding) in bindings where binding.trigger.side == side {
            moved[action]?.trigger = binding.trigger.mirrored
        }
        guard duplicates(moved) > duplicates(bindings) else { return moved }
        // A moved shortcut landed on one already there: swap the two sides everywhere instead,
        // which can never put two shortcuts on the same keys.
        var swapped = bindings
        for (action, binding) in bindings { swapped[action]?.trigger = binding.trigger.mirrored }
        return swapped
    }
}

extension KeyNames {
    /// Letters, digits and punctuation — keys that produce characters with ⌥ on most layouts.
    static func isCharacterKey(_ keyCode: UInt16) -> Bool {
        keyCode <= 0x32 && ![KeyCode.returnKey, KeyCode.tab, KeyCode.space].contains(keyCode)
    }
}
