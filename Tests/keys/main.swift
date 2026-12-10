// Checks for the parts of Louver that can be exercised without a window server session of
// their own: shortcut matching in the event tap (events are handed to it directly, nothing is
// posted), default shortcuts, snap geometry, shortcut conflicts, louver:// links and the
// switcher's keys and search. Run with Scripts/test.sh.
import AppKit
var failures = 0
func check(_ cond: Bool, _ msg: String) { if !cond { failures += 1; print("FAIL: \(msg)") } else { print("ok: \(msg)") } }

// ---------- Event tap matching ----------
final class Box: @unchecked Sendable { var actions: [WindowAction] = []; var released: [TriggerKey] = []; var keys: [SwitcherKey] = [] }
let box = Box()
let engine = EventTapEngine()
engine.onAction = { a, _ in box.actions.append(a) }
engine.onTriggerReleased = { t in box.released.append(t) }
engine.onSwitcherKey = { k in box.keys.append(k) }
var cfg = HotkeyConfig()
for (a, b) in WindowAction.defaultBindings { cfg.bindings[b] = a }
cfg.bindings[KeyBinding(trigger: .capsLock, keyCode: KeyCode.leftArrow)] = .leftHalf
cfg.capsLockEnabled = true
engine.config = cfg

func key(_ code: UInt16, down: Bool, flags: CGEventFlags) -> CGEvent {
    let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
    e.flags = flags; return e
}
func send(_ code: UInt16, _ flags: CGEventFlags, type: CGEventType = .keyDown) -> Bool {
    box.actions.removeAll()
    let e = key(code, down: type == .keyDown, flags: flags)
    return engine.handle(type: type, event: e) == nil   // true = consumed
}
let rCmd = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | DeviceModifier.rightCommand)
let lCmd = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | DeviceModifier.leftCommand)
let rOpt = CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | DeviceModifier.rightOption)
let lOpt = CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | DeviceModifier.leftOption)
let arrowExtra: CGEventFlags = [.maskNumericPad, .maskSecondaryFn]
func releaseRightCommand() {
    _ = engine.handle(type: .flagsChanged, event: key(0x36, down: true, flags: rCmd))
    _ = engine.handle(type: .flagsChanged, event: key(0x36, down: false, flags: []))
}

check(send(KeyCode.leftArrow, rCmd.union(arrowExtra)) && box.actions == [.previousApp], "Right⌘← → previousApp, consumed")
check(send(KeyCode.leftArrow, rCmd, type: .keyUp), "keyUp of swallowed key also consumed")
releaseRightCommand()   // the switcher keeps the keyboard until its trigger is let go (see Switcher keys)
check(!send(KeyCode.leftArrow, lCmd.union(arrowExtra)) && box.actions.isEmpty, "Left⌘← passes through")
check(send(KeyCode.c, rOpt) && box.actions == [.center], "Right⌥C → center")
check(!send(KeyCode.c, rCmd) && box.actions.isEmpty, "Right⌘C passes through (no longer Louver's)")
check(!send(KeyCode.c, lCmd) && box.actions.isEmpty, "Left⌘C passes through (copy)")
check(!send(KeyCode.f, lCmd), "Left⌘F passes through (find)")
check(send(KeyCode.f, rOpt) && box.actions == [.fill], "Right⌥F → fill")
check(!send(KeyCode.f, rCmd) && !send(KeyCode.f, lOpt) && !send(KeyCode.returnKey, rOpt), "Right⌘F, Left⌥F and Right⌥↩ pass through")
check(!send(KeyCode.v, rCmd), "Right⌘V (unbound) passes through")
check(send(KeyCode.leftArrow, rOpt.union(arrowExtra)) && box.actions == [.leftHalf], "Right⌥← → leftHalf")
check(!send(KeyCode.leftArrow, lOpt.union(arrowExtra)), "Left⌥← passes through (word nav)")
check(send(KeyCode.delete, rOpt) && box.actions == [.restore], "Right⌥⌫ → restore")
check(!send(KeyCode.leftArrow, CGEventFlags(rawValue: rCmd.rawValue | rOpt.rawValue)), "Right⌘⌥← passes through")
check(send(KeyCode.leftArrow, CGEventFlags(rawValue: rCmd.rawValue | CGEventFlags.maskShift.rawValue | DeviceModifier.leftShift)) && box.actions == [.focusLeft], "Right⌘⇧← → focus window left")
check(!send(KeyCode.leftArrow, CGEventFlags(rawValue: rCmd.rawValue | DeviceModifier.leftCommand)), "Both ⌘ held passes through")
check(!send(KeyCode.leftArrow, arrowExtra), "Plain ← passes")
// Caps Lock (F18) as trigger
check(send(KeyCode.f18, []) , "F18 down consumed")
check(send(KeyCode.leftArrow, arrowExtra) && box.actions == [.leftHalf], "Caps+← → leftHalf")
check(send(KeyCode.f18, [], type: .keyUp), "F18 up consumed")
check(!send(KeyCode.leftArrow, arrowExtra), "← after Caps released passes")
// Trigger release commits app switch
box.released.removeAll()
_ = send(KeyCode.rightArrow, rCmd)
_ = engine.handle(type: .flagsChanged, event: key(0x36, down: true, flags: rCmd))
_ = engine.handle(type: .flagsChanged, event: key(0x36, down: false, flags: []))
check(box.released == [.rightCommand], "Releasing Right⌘ after switch reports release")
// Paused
cfg.paused = true; engine.config = cfg
check(!send(KeyCode.leftArrow, rOpt) , "Paused: passes through")
cfg.paused = false; cfg.frontmostExcluded = true; engine.config = cfg
check(!send(KeyCode.leftArrow, rOpt), "Excluded app: snap passes through")
check(send(KeyCode.rightArrow, rCmd), "Excluded app: switching still works")
releaseRightCommand()

// ---------- Geometry ----------
let vis = CGRect(x: 0, y: 25, width: 1440, height: 875)  // AX coords, menu bar 25pt
let cur = CGRect(x: 100, y: 100, width: 800, height: 600)
func t(_ a: WindowAction, gap: CGFloat = 0, cycle: Int = 0) -> CGRect { a.targetFrame(visible: vis, current: cur, gap: gap, cycle: cycle)!.0 }
check(t(.leftHalf) == CGRect(x: 0, y: 25, width: 720, height: 875), "left 1/2")
check(t(.leftHalf, cycle: 1) == CGRect(x: 0, y: 25, width: 960, height: 875), "left 2/3")
check(t(.leftHalf, cycle: 2) == CGRect(x: 0, y: 25, width: 480, height: 875), "left 1/3")
check(t(.rightHalf, cycle: 2) == CGRect(x: 960, y: 25, width: 480, height: 875), "right 1/3")
check(t(.topHalf) == CGRect(x: 0, y: 25, width: 1440, height: 438), "top half: \(t(.topHalf))")
check(t(.bottomHalf).maxY == 900, "bottom half reaches bottom: \(t(.bottomHalf))")
check(t(.fill) == vis, "fill = visible frame")
check(t(.center) == CGRect(x: 320, y: 163, width: 800, height: 600), "center keeps size: \(t(.center))")
let big = WindowAction.center.targetFrame(visible: vis, current: CGRect(x: 0, y: 0, width: 3000, height: 2000), gap: 0)!.0
check(big == vis, "center shrinks oversize window to fit: \(big)")
check(t(.leftHalf, gap: 10) == CGRect(x: 10, y: 35, width: 705, height: 855), "left half with 10pt gap: \(t(.leftHalf, gap: 10))")
check(t(.rightHalf, gap: 10).minX - t(.leftHalf, gap: 10).maxX == 10, "inner gap equals 10")
check(t(.bottomRight) == CGRect(x: 720, y: 463, width: 720, height: 438) || t(.bottomRight).maxX == 1440, "bottom right quarter \(t(.bottomRight))")
check(t(.maximizeWidth) == CGRect(x: 0, y: 100, width: 1440, height: 600), "full width keeps the height and the vertical place: \(t(.maximizeWidth))")
check(t(.maximizeWidth, gap: 10) == CGRect(x: 10, y: 100, width: 1420, height: 600), "full width with a 10pt gap: \(t(.maximizeWidth, gap: 10))")
let tall = WindowAction.maximizeWidth.targetFrame(visible: vis, current: CGRect(x: 100, y: 0, width: 500, height: 3000), gap: 0)!.0
check(tall == vis, "full width on a window taller than the screen fits it to the screen: \(tall)")
// Anchor: window with min width 900 snapped to right half stays flush right
let o = SnapAnchor(horizontal: .max, vertical: .min).origin(for: CGSize(width: 900, height: 875), in: t(.rightHalf), clampedTo: vis)
check(o == CGPoint(x: 540, y: 25), "min-size window anchored right: \(o)")
// Flip is its own inverse
let r = CGRect(x: 10, y: 20, width: 300, height: 200)
check(ScreenGeometry.flip(ScreenGeometry.flip(r)) == r, "flip round-trips")
// ---------- Left-side triggers ----------
cfg = HotkeyConfig()
cfg.bindings[KeyBinding(trigger: .leftCommand, keyCode: KeyCode.c)] = .center
cfg.bindings[KeyBinding(trigger: .rightCommand, keyCode: KeyCode.f)] = .fill
engine.config = cfg
check(send(KeyCode.c, lCmd) && box.actions == [.center], "Left⌘C bound → center")
check(!send(KeyCode.c, rCmd), "Right⌘C passes through when only Left⌘C is bound")
check(!send(KeyCode.f, lCmd), "Left⌘F passes (bound on right only)")
check(send(KeyCode.f, rCmd) && box.actions == [.fill], "Right⌘F still fires")
check(!send(KeyCode.c, CGEventFlags(rawValue: lCmd.rawValue | DeviceModifier.rightCommand)), "Both ⌘ held → pass")

// ---------- Conflicts ----------
var b = WindowAction.defaultBindings
var w = ShortcutConflicts.warnings(for: .center, in: b, normalSide: .left)
check(w.count == 1 && w[0].kind == .note, "Right⌘C with normal=left → note only: \(w.map(\.text))")
w = ShortcutConflicts.warnings(for: .center, in: b, normalSide: .right)
check(w.first?.kind == .clash && w.first?.fixes.first == .leftOption, "normal=right → clash, fix Left⌥: \(w.map(\.text))")
b[.center] = KeyBinding(trigger: .leftCommand, keyCode: KeyCode.c)
w = ShortcutConflicts.warnings(for: .center, in: b, normalSide: .left)
check(w.first?.kind == .clash && w.first?.fixes == [.rightCommand, .capsLock], "Left⌘C clash offers Right⌘ / Caps")
print(w.first!.text)
check(ShortcutConflicts.clashingActions(in: WindowAction.defaultBindings, normalSide: .left).isEmpty, "defaults never clash with normal=left")
// With the right side kept "normal", every default clashes except Larger / Smaller (⌥= and ⌥− aren't letters) … whatever
// the exact set, it must be exactly the defaults whose plain combo means something to macOS.
check(Set(ShortcutConflicts.clashingActions(in: WindowAction.defaultBindings, normalSide: .right))
        == Set(WindowAction.defaultBindings.filter { ShortcutConflicts.systemMeaning(of: $0.value) != nil }.keys),
      "with normal=right, exactly the defaults that shadow a macOS combo clash")
b = WindowAction.defaultBindings; b[.fill] = KeyBinding(trigger: .rightOption, keyCode: KeyCode.leftArrow)
check(ShortcutConflicts.warnings(for: .fill, in: b, normalSide: .left).contains { $0.kind == .duplicate }, "duplicate detected")
check(TriggerKey.rightOption.on(.left) == .leftOption && TriggerKey.capsLock.on(.left) == .capsLock, "trigger side moves")
// ---------- Switcher keys ----------
cfg = HotkeyConfig()
for (a, b) in WindowAction.defaultBindings { cfg.bindings[b] = a }
cfg.switcherTrigger = .rightCommand
engine.config = cfg
func typed(_ code: UInt16, shift: Bool = false) -> SwitcherKey { .character(keyCode: code, shift: shift) }
let rCmdShift = CGEventFlags(rawValue: rCmd.rawValue | CGEventFlags.maskShift.rawValue | DeviceModifier.leftShift)
let rCmdCtrl = CGEventFlags(rawValue: rCmd.rawValue | CGEventFlags.maskControl.rawValue | DeviceModifier.leftControl)
box.keys.removeAll()
check(!send(KeyCode.q, rCmd), "Right⌘Q passes when switcher closed (quit app normally)")
check(!send(KeyCode.w, rCmd) && !send(KeyCode.a, rCmd) && !send(KeyCode.n, rCmd), "Right⌘W / A / N pass when switcher closed")
check(!send(KeyCode.m, rCmd) && !send(KeyCode.c, rCmd), "Right⌘M / C pass when switcher closed (nothing is bound there now)")
check(!send(KeyCode.downArrow, rCmd.union(arrowExtra)) && !send(KeyCode.delete, rCmd) && !send(KeyCode.returnKey, rCmd), "Right⌘↓ / ⌫ / ↩ pass when switcher closed")
check(send(KeyCode.c, rOpt) && box.actions == [.center], "Right⌥C centers when switcher closed")
check(box.keys.isEmpty, "nothing reaches the switcher while it's closed")
cfg.switcherActive = true; engine.config = cfg
check(send(KeyCode.q, rCmd) && box.keys == [typed(KeyCode.q)], "Right⌘Q with switcher open → goes to the switcher")
check(send(KeyCode.q, rCmd, type: .keyUp), "…and its key-up is swallowed too")
check(send(KeyCode.escape, rCmd) && box.keys.last == .cancel, "Right⌘Esc → cancel")
check(send(0x14, rCmd) && box.keys.last == typed(0x14), "Right⌘3 → goes to the switcher")
check(!send(KeyCode.q, lCmd), "Left⌘Q never captured by switcher")
check(send(KeyCode.rightArrow, rCmd) && box.actions == [.nextApp], "arrows still navigate while open")
// Window row and typing
box.keys.removeAll()
check(send(KeyCode.downArrow, rCmd.union(arrowExtra)) && box.keys == [.expand], "Right⌘↓ → show the app's windows")
check(send(KeyCode.downArrow, rCmd.union(arrowExtra), type: .keyUp), "↓ key-up swallowed")
check(send(KeyCode.upArrow, rCmd.union(arrowExtra)) && box.keys.last == .collapse, "Right⌘↑ → hide them")
check(send(KeyCode.w, rCmd) && box.keys.last == typed(KeyCode.w), "Right⌘W → switcher (close window)")
check(send(KeyCode.m, rCmd) && box.keys.last == typed(KeyCode.m), "Right⌘M → switcher (minimize)")
check(send(KeyCode.w, rCmd, type: .keyUp) && send(KeyCode.m, rCmd, type: .keyUp), "W and M key-ups swallowed (⌘W never reaches the app)")
check(send(KeyCode.c, rCmd) && box.actions.isEmpty && box.keys.last == typed(KeyCode.c), "Right⌘C types into the search while open (no Center)")
check(send(KeyCode.c, rCmd, type: .keyUp), "typed key's key-up swallowed")
check(send(KeyCode.space, rCmd) && box.keys.last == typed(KeyCode.space), "Space types")
check(send(KeyCode.delete, rCmd) && box.keys.last == .backspace, "⌫ edits the search")
check(send(KeyCode.returnKey, rCmd) && box.keys.last == .commit, "Return switches (and Right⌘↩ never reaches the app)")
check(send(KeyCode.returnKey, rCmd, type: .keyUp), "Return key-up swallowed")
check(send(KeyCode.m, rCmdShift) && box.keys.last == typed(KeyCode.m, shift: true), "Right⌘⇧M types a capital (starts a search with M)")
check(send(KeyCode.s, rCmdShift) && box.actions.isEmpty, "Right⌘⇧S types while open (no Side by Side)")
check(send(KeyCode.m, rCmdShift, type: .keyUp) && send(KeyCode.s, rCmdShift, type: .keyUp), "shifted key-ups swallowed")
// What the switcher must leave alone, even while open
box.keys.removeAll()
check(!send(KeyCode.a, lCmd) && !send(KeyCode.a, []) && !send(KeyCode.n, rOpt), "Left⌘A, plain A and Right⌥N are never captured")
box.keys.removeAll()
check(send(KeyCode.a, rOpt) && box.actions == [.almostFill] && box.keys.isEmpty, "Right⌥A is still Almost Fill while the switcher is open (not typed)")
_ = send(KeyCode.a, rOpt, type: .keyUp)
check(!send(KeyCode.a, rCmdCtrl) && !send(KeyCode.a, CGEventFlags(rawValue: rCmd.rawValue | DeviceModifier.leftCommand)), "Right⌘⌃A and both-⌘ A pass")
check(!send(KeyCode.tab, rCmd) && !send(0x7A, rCmd), "Right⌘Tab and Right⌘F1 pass")
check(!send(KeyCode.escape, rCmdShift), "Right⌘⇧Esc passes")
check(box.keys.isEmpty, "none of those reached the switcher")
check(!send(KeyCode.a, lCmd, type: .keyUp) && !send(KeyCode.tab, rCmd, type: .keyUp), "passed keys' key-ups pass too")
// Autorepeat: only ⌫ and the arrows repeat
func sendRepeat(_ code: UInt16, _ flags: CGEventFlags) -> Bool {
    let e = key(code, down: true, flags: flags); e.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
    return engine.handle(type: .keyDown, event: e) == nil
}
box.keys.removeAll()
check(sendRepeat(KeyCode.w, rCmd) && sendRepeat(KeyCode.downArrow, rCmd) && box.keys.isEmpty, "held W / ↓ are swallowed but act once")
check(sendRepeat(KeyCode.delete, rCmd) && box.keys == [.backspace], "held ⌫ repeats")
_ = send(KeyCode.w, rCmd, type: .keyUp); _ = send(KeyCode.downArrow, rCmd, type: .keyUp); _ = send(KeyCode.delete, rCmd, type: .keyUp)
// Rebound switching shortcuts keep working while open; plain ← / → then steer the switcher
cfg.bindings = cfg.bindings.filter { $0.value.group != .switching }
cfg.bindings[KeyBinding(trigger: .rightCommand, keyCode: KeyCode.n)] = .nextApp
cfg.bindings[KeyBinding(trigger: .rightCommand, keyCode: KeyCode.p)] = .previousApp
engine.config = cfg
box.keys.removeAll()
check(send(KeyCode.n, rCmd) && box.actions == [.nextApp] && box.keys.isEmpty, "next-app rebound to Right⌘N still steps (isn't typed)")
check(send(KeyCode.rightArrow, rCmd.union(arrowExtra)) && box.keys == [.next] && send(KeyCode.leftArrow, rCmd.union(arrowExtra)) && box.keys.last == .previous, "then ← / → steer the open switcher")
releaseRightCommand()
for (a, b) in WindowAction.defaultBindings where a.group == .switching { cfg.bindings[b] = a }
cfg.bindings[KeyBinding(trigger: .rightCommand, keyCode: KeyCode.n)] = nil
cfg.bindings[KeyBinding(trigger: .rightCommand, keyCode: KeyCode.p)] = nil
// The switcher opens on the main thread a moment after the shortcut: keys typed in that
// moment wait for it instead of reaching the frontmost app as ⌘W / ⌘Q.
cfg.switcherActive = false; engine.config = cfg
box.keys.removeAll()
check(!send(KeyCode.w, rCmd), "before any switch: Right⌘W passes")
_ = send(KeyCode.w, rCmd, type: .keyUp)
check(send(KeyCode.rightArrow, rCmd.union(arrowExtra)) && box.actions == [.nextApp], "Right⌘→ asks for the switcher")
check(send(KeyCode.w, rCmd) && box.keys == [typed(KeyCode.w)], "W typed before the HUD is up is held for the switcher (not ⌘W)")
check(send(KeyCode.w, rCmd, type: .keyUp), "…key-up too")
engine.switcherClosed(afterHandling: 0)
check(send(KeyCode.q, rCmd), "a stale 'closed' from an earlier session doesn't cancel that")
_ = send(KeyCode.q, rCmd, type: .keyUp)
engine.switcherClosed(afterHandling: .max)   // the switcher closed (Esc), Right ⌘ still held
check(!send(KeyCode.q, rCmd) && !send(KeyCode.c, rCmd), "after Esc, Right⌘ keys reach the app again")
check(send(KeyCode.rightArrow, rCmd.union(arrowExtra)) && send(KeyCode.q, rCmd), "pressing → again re-arms it")
_ = send(KeyCode.q, rCmd, type: .keyUp)
releaseRightCommand()
check(!send(KeyCode.q, rCmd), "releasing the trigger ends it: Right⌘Q passes")
_ = send(KeyCode.rightArrow, rCmd.union(arrowExtra))
_ = engine.handle(type: .tapDisabledByUserInput, event: CGEvent(source: nil)!)
check(!send(KeyCode.q, rCmd) && !send(KeyCode.q, rCmd, type: .keyUp), "a tap pause ends it too (nothing stays captured)")
// Caps Lock as the switcher's trigger
cfg.capsLockEnabled = true
cfg.bindings[KeyBinding(trigger: .capsLock, keyCode: KeyCode.rightArrow)] = .nextApp
cfg.switcherTrigger = .capsLock; cfg.switcherActive = true; engine.config = cfg
box.keys.removeAll()
_ = send(KeyCode.f18, [])
check(send(KeyCode.rightArrow, arrowExtra) && box.actions == [.nextApp], "Caps+→ → next app")
check(send(KeyCode.a, []) && box.keys == [typed(KeyCode.a)] && send(KeyCode.a, [], type: .keyUp), "Caps held: A goes to the switcher, key-up swallowed")
_ = send(KeyCode.f18, [], type: .keyUp)
check(!send(KeyCode.a, []) && !send(KeyCode.a, [], type: .keyUp), "Caps released: A types normally")
// Key kinds
check(SwitcherKey.from(keyCode: KeyCode.tab, shift: false) == nil && SwitcherKey.from(keyCode: KeyCode.f18, shift: false) == nil, "Tab and F18 aren't switcher keys")
check(SwitcherKey.from(keyCode: KeyCode.keypadEnter, shift: false) == .commit, "keypad Enter commits")
check(SwitcherKey.from(keyCode: KeyCode.delete, shift: true) == .backspace, "⇧⌫ still deletes")
check(SwitcherKey.from(keyCode: KeyCode.upArrow, shift: true) == nil, "⇧↑ is left to the normal shortcuts")
check((0...0x7F).filter { SwitcherKey.isPrintable(UInt16($0)) }.count == 51, "49 main-block keys plus the two JIS keys are printable")
// ---------- Switcher commands and search ----------
check(SwitcherCommand(keyCode: KeyCode.q, keyName: "Q") == .quit && SwitcherCommand(keyCode: KeyCode.h, keyName: "H") == .hide, "Q quits, H hides")
check(SwitcherCommand(keyCode: KeyCode.w, keyName: "W") == .closeWindow && SwitcherCommand(keyCode: KeyCode.m, keyName: "M") == .minimizeWindow, "W closes a window, M minimizes")
check(SwitcherCommand(keyCode: KeyCode.a, keyName: "Q") == .quit && SwitcherCommand(keyCode: KeyCode.q, keyName: "A") == nil, "commands follow the key's label (AZERTY Q), not its position")
check(SwitcherCommand(keyCode: 0x14, keyName: "\"") == .jump(2) && SwitcherCommand(keyCode: 0x19, keyName: "9") == .jump(8), "number row jumps by position (no Shift needed on AZERTY)")
check(SwitcherCommand(keyCode: KeyCode.c, keyName: "C") == nil && SwitcherCommand(keyCode: 0x1D, keyName: "0") == nil, "other keys are just typed")
func words(_ q: String) -> [String] { SwitcherSearch.words(in: q) }
check(words("  saf   inv ") == ["saf", "inv"] && words("   ").isEmpty, "the search is split into words")
check(SwitcherSearch.score(name: "Safari", words: words("saf")) == 3, "name starts with the search → best")
check(SwitcherSearch.score(name: "Visual Studio Code", words: words("code")) == 2, "a word of the name starts with it → next")
check(SwitcherSearch.score(name: "Xcode", words: words("code")) == 1, "elsewhere in the name → last")
check(SwitcherSearch.score(name: "Safari", words: words("SAFARI")) == 3 && SwitcherSearch.score(name: "Pokémon", words: words("pokemon")) == 3, "case and accents are ignored")
check(SwitcherSearch.score(name: "Safari", words: words("mail")) == nil && SwitcherSearch.score(name: "Safari", words: []) == nil, "no match → nil")
check(SwitcherSearch.score(name: "Safari", words: words("saf inv")) == nil, "every word must be in the name for a name match")
check(SwitcherSearch.windowMatches(appName: "Safari", title: "Invoice 42 — Acme", words: words("saf inv")), "a window is searched by app name and title together")
check(SwitcherSearch.windowMatches(appName: "Safari", title: "Invoice 42", words: words("invoice")) && !SwitcherSearch.windowMatches(appName: "Safari", title: "Invoice 42", words: words("receipt")), "window titles match by substring")
check(SwitcherKeyboard.text(keyCode: KeyCode.space, shift: false) == " ", "Space types a space")
if let a = SwitcherKeyboard.text(keyCode: KeyCode.a, shift: false), let A = SwitcherKeyboard.text(keyCode: KeyCode.a, shift: true) {
    check(a.count == 1 && A == a.uppercased() && a != A, "layout lookup: Shift gives the capital (\(a) / \(A))")
} else { check(false, "layout lookup returned nothing for the A key") }
check(SwitcherKeyboard.text(keyCode: KeyCode.escape, shift: false) == nil, "control keys type nothing")
// ---------- New shortcuts ----------
cfg = HotkeyConfig()
for (a, b) in WindowAction.defaultBindings { cfg.bindings[b] = a }
engine.config = cfg
let rOptShift = CGEventFlags(rawValue: rOpt.rawValue | CGEventFlags.maskShift.rawValue | DeviceModifier.leftShift)
check(send(KeyCode.rightBracket, rOpt) && box.actions == [.nextDisplay], "Right⌥] → next display")
check(send(KeyCode.leftBracket, rOpt) && box.actions == [.previousDisplay], "Right⌥[ → previous display")
check(!send(KeyCode.rightArrow, rOptShift) && !send(KeyCode.upArrow, rOptShift), "Right⌥⇧→ / ⇧↑ pass (no Shift shortcuts on Right⌥ any more)")
check(!send(KeyCode.tab, rOpt), "Right⌥Tab passes (stacks removed)")
check(!send(KeyCode.rightArrow, CGEventFlags(rawValue: lOpt.rawValue | CGEventFlags.maskShift.rawValue)), "Left⌥⇧→ passes (select word)")
check(Set(WindowAction.defaultBindings.values).count == WindowAction.defaultBindings.count, "no two default shortcuts collide")
check(WindowAction.allCases.allSatisfy { $0.defaultBinding != nil }, "every action has a default shortcut")
// The one-key scheme: Right ⌥ plus one key for every window action.
let oneKey: [(UInt16, WindowAction)] = [
    (KeyCode.f, .fill), (KeyCode.c, .center), (KeyCode.delete, .restore),
    (KeyCode.u, .topLeft), (KeyCode.i, .topRight), (KeyCode.j, .bottomLeft), (KeyCode.k, .bottomRight),
    (KeyCode.q, .leftThird), (KeyCode.w, .centerThird), (KeyCode.e, .rightThird), (KeyCode.d, .leftTwoThirds), (KeyCode.g, .rightTwoThirds),
    (KeyCode.a, .almostFill), (KeyCode.h, .maximizeHeight), (KeyCode.x, .maximizeWidth), (KeyCode.s, .sideBySide), (KeyCode.t, .tileAll),
    (KeyCode.equal, .larger), (KeyCode.minus, .smaller), (KeyCode.leftBracket, .previousDisplay), (KeyCode.rightBracket, .nextDisplay),
]
check(oneKey.allSatisfy { send($0.0, rOpt) && box.actions == [$0.1] && send($0.0, rOpt, type: .keyUp) }, "Right⌥ + one key reaches all 21 of these, key-ups swallowed")
check(oneKey.allSatisfy { !send($0.0, lOpt) && !send($0.0, lOpt, type: .keyUp) }, "the same keys with Left⌥ all pass through (typing ƒ, ∂, å…)")
check(oneKey.allSatisfy { !send($0.0, rCmd) }, "…and with Right⌘ too")
for item in oneKey { _ = send(item.0, rCmd, type: .keyUp) }
check(WindowAction.allCases.allSatisfy { a in
    guard let b = a.defaultBinding else { return false }
    return b.extras.isEmpty || a.focusDirection != nil
}, "no default needs Shift, except focus by direction")
check(WindowAction.allCases.filter { $0.group == .snapping && $0.focusDirection == nil }.allSatisfy { $0.defaultBinding.map { $0.trigger == .rightOption } ?? true }, "every window action's default is on Right⌥")
// Saved shortcuts move over only if they're still the old default.
check(WindowAction.previousDefaultBindings.allSatisfy { $0.value != $0.key.defaultBinding }, "every previous default listed really did change")
check(Set(WindowAction.previousDefaultBindings.values).isDisjoint(with: Set(WindowAction.defaultBindings.values)), "no new default lands on a key an old default still holds")

// ---------- louver:// links ----------
check(URLRoute(URL(string: "louver://snap/left-half")!) == .perform(.leftHalf), "louver://snap/left-half")
check(URLRoute(URL(string: "louver://display/next")!) == .perform(.nextDisplay), "louver://display/next")
check(URLRoute(URL(string: "louver://stack/next")!) == nil, "stack links removed")
check(URLRoute(URL(string: "louver://center")!) == .perform(.center), "louver://center shorthand")
check(URLRoute(URL(string: "louver://pause")!) == .pause, "louver://pause")
check(URLRoute(URL(string: "louver://snap/next-app")!) == nil, "app switching isn't a snap link")
check(URLRoute(URL(string: "louver://nonsense")!) == nil, "unknown link rejected")
check(URLRoute(URL(string: "https://snap/left-half")!) == nil, "other schemes rejected")
check(WindowAction.allCases.allSatisfy { WindowAction(urlName: $0.urlName) == $0 }, "every action round-trips through its link name")
// ---------- Robustness ----------
// A missed key-up while the tap was paused must not leave keys swallowed or Caps "held".
cfg = HotkeyConfig(); for (a, b) in WindowAction.defaultBindings { cfg.bindings[b] = a }
cfg.bindings[KeyBinding(trigger: .capsLock, keyCode: KeyCode.h)] = .center
cfg.capsLockEnabled = true; engine.config = cfg
_ = send(KeyCode.f18, [])                                   // Caps held…
_ = send(KeyCode.leftArrow, rOpt)                           // …a shortcut swallowed (key-up pending)
_ = engine.handle(type: .tapDisabledByUserInput, event: CGEvent(source: nil)!)   // macOS pauses the tap
check(!send(KeyCode.h, []), "after a tap pause, plain H types normally (Caps not stuck)")
check(!send(KeyCode.leftArrow, [], type: .keyUp), "after a tap pause, a later ← key-up reaches the app")
_ = send(KeyCode.c, [])                                     // normal key passes…
check(!send(KeyCode.c, [], type: .keyUp), "a passed-through key's key-up is never swallowed")
// ---------- Held trigger tracking (app switcher waits on this) ----------
_ = engine.handle(type: .flagsChanged, event: key(0x36, down: true, flags: rCmd))
check(engine.isHeld(.rightCommand) && !engine.isHeld(.leftCommand), "Right ⌘ down is tracked as held")
_ = engine.handle(type: .flagsChanged, event: key(0x36, down: false, flags: []))
check(!engine.isHeld(.rightCommand), "Right ⌘ up is tracked as released")
_ = send(KeyCode.rightArrow, rCmd)   // key-down flags also refresh the held state
check(engine.isHeld(.rightCommand), "held state refreshed from key-down flags")
_ = engine.handle(type: .flagsChanged, event: key(0x36, down: false, flags: []))
cfg.capsLockEnabled = true; engine.config = cfg
_ = send(KeyCode.f18, [])
check(engine.isHeld(.capsLock), "Caps (F18) down is tracked as held")
_ = send(KeyCode.f18, [], type: .keyUp)
check(!engine.isHeld(.capsLock), "Caps (F18) up is tracked as released")
// ---------- Thirds, larger/smaller ----------
do {
    let v = CGRect(x: 0, y: 25, width: 1500, height: 900)
    let lt = WindowAction.leftThird.targetFrame(visible: v, current: v, gap: 0)!.0
    check(lt == CGRect(x: 0, y: 25, width: 500, height: 900), "left third (landscape) \(lt)")
    let ct = WindowAction.centerThird.targetFrame(visible: v, current: v, gap: 0)!.0
    check(ct == CGRect(x: 500, y: 25, width: 500, height: 900), "center third \(ct)")
    let rtt = WindowAction.rightTwoThirds.targetFrame(visible: v, current: v, gap: 0)!.0
    check(rtt == CGRect(x: 500, y: 25, width: 1000, height: 900), "right two-thirds \(rtt)")
    let ltt = WindowAction.leftTwoThirds.targetFrame(visible: v, current: v, gap: 10)!.0
    check(ltt.minX == 10 && ltt.maxX == 993 && ltt.minY == 35, "left two-thirds with gap \(ltt)")
    let portrait = CGRect(x: 0, y: 0, width: 900, height: 1500)
    let pt = WindowAction.leftThird.targetFrame(visible: portrait, current: portrait, gap: 0)!.0
    check(pt == CGRect(x: 0, y: 0, width: 900, height: 500), "portrait: left third becomes top third \(pt)")
    let pb = WindowAction.rightThird.targetFrame(visible: portrait, current: portrait, gap: 0)!.0
    check(pb == CGRect(x: 0, y: 1000, width: 900, height: 500), "portrait: right third becomes bottom third \(pb)")

    let area = CGRect(x: 0, y: 0, width: 1000, height: 1000)
    let free = CGRect(x: 300, y: 300, width: 400, height: 400)
    let bigger = WindowAction.resized(free, in: area, grow: true)
    check(bigger == CGRect(x: 270, y: 270, width: 460, height: 460), "larger grows around the centre \(bigger)")
    let leftHalf = CGRect(x: 0, y: 0, width: 500, height: 1000)
    let grown = WindowAction.resized(leftHalf, in: area, grow: true)
    check(grown.minX == 0 && grown.width == 560 && grown.height == 1000, "larger keeps flush edges \(grown)")
    let shrunk = WindowAction.resized(leftHalf, in: area, grow: false)
    check(shrunk == CGRect(x: 0, y: 0, width: 440, height: 1000), "smaller on a half keeps the left edge and the full height \(shrunk)")
    let shorter = WindowAction.resized(CGRect(x: 0, y: 500, width: 1000, height: 500), in: area, grow: false)
    check(shorter == CGRect(x: 0, y: 560, width: 1000, height: 440), "smaller on a bottom half keeps the bottom edge and the full width \(shorter)")
    let lessFull = WindowAction.resized(area, in: area, grow: false)
    check(lessFull == CGRect(x: 30, y: 30, width: 940, height: 940), "smaller on a window that fills the screen shrinks it both ways \(lessFull)")
    var tiny = CGRect(x: 400, y: 400, width: 250, height: 250)
    for _ in 0..<10 { tiny = WindowAction.resized(tiny, in: area, grow: false) }
    check(tiny.width >= 250 && tiny.height >= 250, "smaller never goes below a quarter \(tiny)")
    let full = WindowAction.resized(area, in: area, grow: true)
    check(full == area, "larger stops at the screen")

    check(WindowAction.leftHalf.displayHop! == (-1, .rightHalf), "left half hops left as right half")
    check(WindowAction.rightThird.displayHop! == (1, .leftThird), "right third hops right as left third")
    check(WindowAction.fill.displayHop == nil, "fill doesn't hop")

    let corner = CGRect(x: 100, y: 100, width: 400, height: 300).resizedFromCorner(dx: -50, dy: -20, fromLeft: true, fromTop: true, minimum: CGSize(width: 160, height: 100))
    check(corner == CGRect(x: 50, y: 80, width: 450, height: 320), "top-left corner resize keeps bottom-right fixed \(corner)")
    let clamp = CGRect(x: 100, y: 100, width: 400, height: 300).resizedFromCorner(dx: -900, dy: 0, fromLeft: false, fromTop: false, minimum: CGSize(width: 160, height: 100))
    check(clamp.width == 160 && clamp.minX == 100, "corner resize respects the minimum")
}

// ---------- Trigger-held mouse drag ----------
// These hand the tap real clicks at real windows, so they need an unlocked screen with at
// least one ordinary window on it. Behind the lock screen every click is on the lock screen.
let screenLocked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
if screenLocked {
    print("skipped: mouse checks (the screen is locked; run again unlocked)")
} else {
    final class MBox: @unchecked Sendable { var drags: [String] = [] }
    let mb = MBox()
    engine.onMouseDrag = { d in
        switch d { case .began(let g, _): mb.drags.append(g == .move ? "move" : "resize"); case .moved: mb.drags.append("moved"); case .ended: mb.drags.append("ended") }
    }
    var c = engine.config; c.mouseTrigger = .rightOption; engine.config = c
    // A point inside a real app window (front-most layer-0 window), and one on the menu bar.
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as! [[String: Any]]
    var windowPoint = CGPoint(x: 10, y: 10)
    for info in list where (info[kCGWindowLayer as String] as? Int) == 0 {
        let b = info[kCGWindowBounds as String] as! [String: CGFloat]
        let r = CGRect(x: b["X"]!, y: b["Y"]!, width: b["Width"]!, height: b["Height"]!)
        if r.width > 200 && r.height > 200 && EventTapEngine.isMovableWindow(at: CGPoint(x: r.midX, y: r.midY), excluding: []) {
            windowPoint = CGPoint(x: r.midX, y: r.midY); break
        }
    }
    var at = windowPoint
    func mouse(_ t: CGEventType, _ flags: CGEventFlags) -> Bool {
        let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: at, mouseButton: (t == .rightMouseDown || t == .rightMouseDragged || t == .rightMouseUp) ? .right : .left)!
        e.flags = flags
        return engine.handle(type: t, event: e) == nil
    }
    func flagsChange(_ f: CGEventFlags) { let e = CGEvent(source: nil)!; e.type = .flagsChanged; e.flags = f; _ = engine.handle(type: .flagsChanged, event: e) }
    flagsChange(rOpt)
    check(mouse(.leftMouseDown, rOpt), "Right ⌥ + click is taken for moving")
    check(mouse(.leftMouseDragged, rOpt), "its drag is taken")
    check(mouse(.leftMouseUp, rOpt), "its mouse-up is taken")
    check(mb.drags == ["move", "moved", "ended"], "move gesture reported \(mb.drags)")
    mb.drags.removeAll()
    check(mouse(.rightMouseDown, rOpt) && mouse(.rightMouseUp, rOpt) && mb.drags == ["resize", "ended"], "Right ⌥ + right-click resizes")
    at = CGPoint(x: 5, y: 2)   // the menu bar
    check(!mouse(.leftMouseDown, rOpt) && !mouse(.leftMouseUp, rOpt), "Right ⌥ + click on the menu bar passes through")
    at = windowPoint
    flagsChange(lOpt)
    check(!mouse(.leftMouseDown, lOpt), "Left ⌥ + click passes through (Option-click still works)")
    check(!mouse(.leftMouseUp, lOpt), "and its mouse-up too")
    flagsChange([])
    check(!mouse(.leftMouseDown, []) && !mouse(.leftMouseDragged, []) && !mouse(.leftMouseUp, []), "plain clicks and drags pass through")
    flagsChange(CGEventFlags(rawValue: rOpt.rawValue | CGEventFlags.maskShift.rawValue))
    check(!mouse(.leftMouseDown, CGEventFlags(rawValue: rOpt.rawValue | CGEventFlags.maskShift.rawValue)), "Right ⌥⇧ + click passes through")
    _ = mouse(.leftMouseUp, [])
    // Snap Assist's panel: a click on it goes to its cards even with the trigger still held.
    at = windowPoint
    flagsChange(rOpt)
    mb.drags.removeAll()
    c.assistArea = CGRect(x: windowPoint.x - 50, y: windowPoint.y - 50, width: 100, height: 100); engine.config = c
    check(!mouse(.leftMouseDown, rOpt) && !mouse(.leftMouseUp, rOpt) && mb.drags.isEmpty, "Right ⌥ + click on Snap Assist's panel passes through to it")
    c.assistArea = CGRect(x: windowPoint.x + 500, y: windowPoint.y + 500, width: 100, height: 100); engine.config = c
    check(mouse(.leftMouseDown, rOpt) && mouse(.leftMouseUp, rOpt), "…and beside the panel a Right ⌥ + click still moves the window")
    mb.drags.removeAll()
    c.assistArea = nil; engine.config = c
    flagsChange([])
    c.mouseTrigger = nil; engine.config = c
    flagsChange(rOpt)
    check(!mouse(.leftMouseDown, rOpt), "turned off: Right ⌥ + click passes through")
    _ = mouse(.leftMouseUp, rOpt)
    flagsChange([])
}

// ---------- Links ----------
check(URLRoute(URL(string: "louver://layout/Desk%20Setup")!) == nil, "louver://layout links are no longer a thing")
check(URLRoute(URL(string: "louver://snap/left-third")!) == .perform(.leftThird), "louver://snap/left-third")
check(URLRoute(URL(string: "louver://snap/larger")!) == .perform(.larger), "louver://snap/larger")
check(URLRoute(URL(string: "louver://snap/full-width")!) == .perform(.maximizeWidth) && URLRoute(URL(string: "louver://snap/maximize-width")!) == .perform(.maximizeWidth), "full-width and maximize-width links")
check(URLRoute(URL(string: "louver://snap/full-height")!) == .perform(.maximizeHeight) && URLRoute(URL(string: "louver://snap/maximize-height")!) == .perform(.maximizeHeight), "louver://snap/full-height, the name the app shows, works as well as maximize-height")
check(URLRoute(URL(string: "louver://snap/undo")!) == .perform(.restore) && URLRoute(URL(string: "louver://snap/restore")!) == .perform(.restore), "louver://snap/undo works as well as restore")
check(WindowAction.allCases.filter { $0.group == .snapping }.allSatisfy { URLRoute(URL(string: "louver://snap/\($0.urlName)")!) == .perform($0) }, "every window action has a working link name")

// ---------- Cheat sheet: trigger held alone ----------
do {
    final class HBox: @unchecked Sendable { var events: [TriggerHold] = [] }
    let hb = HBox()
    engine.onTriggerHold = { hb.events.append($0) }
    func flags(_ f: CGEventFlags) { let e = CGEvent(source: nil)!; e.type = .flagsChanged; e.flags = f; _ = engine.handle(type: .flagsChanged, event: e) }
    flags([])
    hb.events.removeAll()
    flags(rOpt); flags([])
    check(hb.events == [.pressed(.rightOption), .released], "Right ⌥ pressed and released alone \(hb.events)")
    hb.events.removeAll()
    flags(rOpt); _ = send(KeyCode.leftArrow, rOpt); _ = send(KeyCode.leftArrow, rOpt, type: .keyUp); flags([])
    check(hb.events == [.pressed(.rightOption), .interrupted], "a key press interrupts the hold \(hb.events)")
    hb.events.removeAll()
    flags(lCmd); flags(CGEventFlags(rawValue: lCmd.rawValue | rOpt.rawValue)); flags([])
    check(hb.events.isEmpty || hb.events == [.pressed(.leftCommand), .interrupted], "a second modifier interrupts \(hb.events)")
    hb.events.removeAll()
    flags(CGEventFlags(rawValue: rOpt.rawValue | CGEventFlags.maskShift.rawValue)); flags([])
    check(!hb.events.contains(.pressed(.rightOption)), "Right ⌥⇧ is not a lone hold")
    engine.onTriggerHold = nil
}

// ---------- License links ----------

// MARK: Split and Tile
do {
    let laptop = CGRect(x: 0, y: 33, width: 1512, height: 873)
    let portrait = CGRect(x: 0, y: 25, width: 1080, height: 1890)
    func covers(_ frames: [CGRect], _ area: CGRect) -> Bool {
        frames.reduce(CGRect.null) { $0.union($1) }.isApproximately(area, tolerance: 1)
            && frames.reduce(0) { $0 + $1.width * $1.height } <= area.width * area.height + 1   // no overlap
    }
    let one = WindowAction.arrangement(count: 1, visible: laptop, gap: 0)
    check(one == [laptop], "one window fills the display")
    let two = WindowAction.arrangement(count: 2, visible: laptop, gap: 0)
    check(two.count == 2 && two[0].minX == laptop.minX && two[1].maxX == laptop.maxX && two[0].height == laptop.height && covers(two, laptop),
          "two windows: side by side, the most recent on the left")
    let three = WindowAction.arrangement(count: 3, visible: laptop, gap: 0)
    check(three.count == 3 && three.allSatisfy { $0.height == laptop.height && abs($0.width - laptop.width / 3) <= 1 } && covers(three, laptop)
          && three[0].minX < three[1].minX && three[1].minX < three[2].minX, "three windows: equal thirds, left to right")
    let four = WindowAction.arrangement(count: 4, visible: laptop, gap: 0)
    check(four.count == 4 && covers(four, laptop) && four.allSatisfy { abs($0.width - laptop.width / 2) <= 1 && abs($0.height - laptop.height / 2) <= 1 },
          "four windows: an equal 2 × 2 grid")
    check(four[0].minX == four[2].minX && four[0].minY == four[1].minY && four[1].minX > four[0].minX && four[2].minY > four[0].minY,
          "…in reading order: top left, top right, bottom left, bottom right")
    check(WindowAction.arrangement(count: 9, visible: laptop, gap: 0) == four, "more than four windows: still the grid of four")
    check(WindowAction.arrangement(count: 0, visible: laptop, gap: 0).isEmpty, "no windows: nothing")
    let stacked = WindowAction.arrangement(count: 2, visible: portrait, gap: 0)
    check(stacked[0].width == portrait.width && stacked[0].maxY <= stacked[1].minY && covers(stacked, portrait), "a portrait display stacks two in rows")
    let rows = WindowAction.arrangement(count: 3, visible: portrait, gap: 0)
    check(rows.allSatisfy { $0.width == portrait.width } && covers(rows, portrait), "…and three in rows")
    let spaced = WindowAction.arrangement(count: 4, visible: laptop, gap: 10)
    check(abs(spaced[0].minX - laptop.minX - 10) <= 1 && abs(spaced[1].minX - spaced[0].maxX - 10) <= 1 && abs(laptop.maxY - spaced[3].maxY - 10) <= 1,
          "spacing is the same between windows as at the screen's edges")
    // A window that won't take its slot's exact size hugs the screen edge it belongs against.
    check(WindowAction.anchor(for: three[0], in: laptop) == SnapAnchor(horizontal: .min, vertical: .min)
          && WindowAction.anchor(for: three[2], in: laptop) == SnapAnchor(horizontal: .max, vertical: .min)
          && WindowAction.anchor(for: three[1], in: laptop).horizontal == .center
          && WindowAction.anchor(for: four[3], in: laptop) == SnapAnchor(horizontal: .max, vertical: .max),
          "left slots hug the left edge, right ones the right, the middle third stays centred")
    // Pressed again: two swap, three move along, four turn clockwise.
    check(WindowAction.nextSlot(after: 0, count: 2) == 1 && WindowAction.nextSlot(after: 1, count: 2) == 0, "Split again swaps the two")
    check((0..<3).map { WindowAction.nextSlot(after: $0, count: 3) } == [1, 2, 0], "three move one third along")
    check((0..<4).map { WindowAction.nextSlot(after: $0, count: 4) } == [1, 3, 0, 2], "four turn clockwise")
    var slot = 0, visited: [Int] = []
    for _ in 0..<4 { visited.append(slot); slot = WindowAction.nextSlot(after: slot, count: 4) }
    check(Set(visited).count == 4 && slot == 0, "four presses bring every window round to where it started")
    // Ultrawide: four windows in a row; rotation moves one place along.
    let ultrawide = CGRect(x: 0, y: 25, width: 5120, height: 1415)
    let wide4 = WindowAction.arrangement(count: 4, visible: ultrawide, gap: 0)
    check(wide4.allSatisfy { $0.height == ultrawide.height } && covers(wide4, ultrawide) && wide4.map(\.minX) == wide4.map(\.minX).sorted(),
          "an ultrawide display puts four windows side by side")
    check((0..<4).map { WindowAction.nextSlot(after: $0, count: 4, visible: ultrawide) } == [1, 2, 3, 0], "…and rotates them one place along")
    check(WindowAction.grid(count: 4, visible: CGRect(x: 0, y: 25, width: 3440, height: 1415)) == (4, 1)
          && WindowAction.grid(count: 4, visible: CGRect(x: 0, y: 25, width: 2560, height: 1415)) == (2, 2), "21:9 and wider get a row of four; 16:9 a grid")
    // Odd gaps still land on whole points, so the spacing looks even.
    let odd = WindowAction.arrangement(count: 3, visible: laptop, gap: 7)
    check(odd.allSatisfy { $0 == $0.rounded }, "an odd gap still gives whole-point frames")
    // A fresh press keeps windows that are already in a place where they are.
    check(WindowAction.stablePlaces(of: [two[1], two[0].insetBy(dx: 200, dy: 200)], in: two) == [1, 0],
          "Split: the window you're in stays on the side it's already on")
    check(WindowAction.stablePlaces(of: [laptop.insetBy(dx: 300, dy: 200), four[2], four[0], laptop.insetBy(dx: 100, dy: 100)], in: four) == [1, 2, 0, 3],
          "Tile: windows already in the grid stay put, the rest fill the free places in order")
    check(WindowAction.stablePlaces(of: [laptop, laptop, laptop], in: three) == [0, 1, 2], "nothing in place: places in order, most recent first")
    // Recognising windows that are already arranged, even when an app rounds its size.
    check(WindowAction.occupiedSlots(of: [four[2], four[0], four[3], four[1]], in: four) == [2, 0, 3, 1], "windows in the grid are recognised in any order")
    let terminalish = [three[0].insetBy(dx: 6, dy: 5), three[1], three[2].offsetBy(dx: 4, dy: 0)]
    check(WindowAction.occupiedSlots(of: terminalish, in: three) == [0, 1, 2], "a window a few points off its slot still counts")
    check(WindowAction.occupiedSlots(of: [two[0], two[0]], in: two) == nil, "two windows in the same slot aren't an arrangement")
    check(WindowAction.occupiedSlots(of: [laptop, two[1]], in: two) == nil || WindowAction.occupiedSlots(of: [laptop.insetBy(dx: 300, dy: 200), two[1]], in: two) == nil,
          "a window floating in the middle isn't in a slot")
    check(WindowAction.occupiedSlots(of: [two[0]], in: two) == nil, "fewer windows than slots isn't an arrangement")
}

// MARK: A held shortcut key after its trigger is let go
do {
    engine.switcherClosed(afterHandling: Int.max)
    func repeated(_ code: UInt16, _ flags: CGEventFlags) -> Bool {
        box.actions.removeAll()
        let e = key(code, down: true, flags: flags); e.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        return engine.handle(type: .keyDown, event: e) == nil
    }
    check(send(KeyCode.delete, rOpt) && box.actions == [.restore], "Right⌥⌫ → undo")
    _ = engine.handle(type: .flagsChanged, event: key(0x3D, down: false, flags: []))   // Right ⌥ let go first
    check(repeated(KeyCode.delete, []) && box.actions.isEmpty, "⌫ still held after Right⌥ is released: its repeats never reach the app")
    check(send(KeyCode.delete, [], type: .keyUp), "…and its key-up is still Louver's")
    check(!send(KeyCode.delete, []), "a fresh ⌫ afterwards deletes as usual")
    check(!repeated(KeyCode.delete, []), "…and repeats as usual when held")
    _ = send(KeyCode.delete, [], type: .keyUp)
    check(send(KeyCode.equal, rOpt) && box.actions == [.larger], "Right⌥= → larger")
    _ = engine.handle(type: .flagsChanged, event: key(0x3D, down: false, flags: []))
    check(repeated(KeyCode.equal, []), "= held after Right⌥ is released doesn't type =")
    _ = send(KeyCode.equal, [], type: .keyUp)
}

// MARK: A key already held when the trigger is pressed stays the app's
do {
    func repeated(_ code: UInt16, _ flags: CGEventFlags) -> Bool {
        box.actions.removeAll()
        let e = key(code, down: true, flags: flags); e.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        return engine.handle(type: .keyDown, event: e) == nil
    }
    check(!send(KeyCode.w, []), "W pressed by itself reaches the app")
    _ = engine.handle(type: .flagsChanged, event: key(0x3D, down: true, flags: rOpt))   // Right ⌥ goes down while W is held
    check(!repeated(KeyCode.w, rOpt) && box.actions.isEmpty, "W's repeats with Right⌥ now held still reach the app, and snap nothing")
    check(!send(KeyCode.w, rOpt, type: .keyUp), "…and so does its key-up: the key can't stick down")
    check(send(KeyCode.w, rOpt) && box.actions == [.centerThird], "a fresh Right⌥W straight after still snaps")
    check(repeated(KeyCode.w, rOpt), "…and that press's own repeats are Louver's")
    check(send(KeyCode.w, rOpt, type: .keyUp), "…as is its key-up")
    _ = engine.handle(type: .flagsChanged, event: key(0x3D, down: false, flags: []))
}

// MARK: Snap Assist: where the arrow keys move the highlight
do {
    // Five cards in a space three wide: rows of 3 and 2 (the short row centred).
    let five = SnapAssistLayout(count: 5, in: CGSize(width: 560, height: 700))
    check(five.cards.count == 5 && Set(five.cards.map(\.minY)).count == 2, "5 cards sit in two rows")
    check(five.index(from: nil, dx: 1, dy: 0) == 0 && five.index(from: nil, dx: 0, dy: -1) == 0, "the first arrow lands on card 1")
    check(five.index(from: 0, dx: 1, dy: 0) == 1 && five.index(from: 2, dx: 1, dy: 0) == 3, "→ follows the numbers, across rows")
    check(five.index(from: 4, dx: 1, dy: 0) == 4 && five.index(from: 0, dx: -1, dy: 0) == 0, "← and → stop at the ends")
    check(five.index(from: 0, dx: 0, dy: 1) == 3 && five.index(from: 2, dx: 0, dy: 1) == 4, "↓ goes to the nearest card below")
    check(five.index(from: 3, dx: 0, dy: -1).map { [0, 1].contains($0) } == true, "↑ goes back up")
    check(five.index(from: 0, dx: 0, dy: -1) == 0 && five.index(from: 4, dx: 0, dy: 1) == 4, "↑ on the top row and ↓ on the bottom row stay put")
    let one = SnapAssistLayout(count: 1, in: CGSize(width: 400, height: 600))
    check(one.index(from: nil, dx: 0, dy: 1) == 0 && one.index(from: 0, dx: 1, dy: 0) == 0, "one card: every arrow is that card")
    check(SnapAssistLayout(count: 0, in: CGSize(width: 400, height: 600)).index(from: nil, dx: 1, dy: 0) == nil, "no cards: nothing to highlight")
}

// MARK: Picking a trigger key for a group
do {
    func dupes(_ b: [WindowAction: KeyBinding]) -> Int { b.count - Set(b.values).count }
    let defaults = WindowAction.defaultBindings
    let toCommand = ShortcutConflicts.movingGroup(.snapping, from: .rightOption, to: .rightCommand, in: defaults)
    check(dupes(toCommand) == 0, "Window Snapping → Right ⌘: no two shortcuts end up the same")
    check(toCommand[.leftHalf]?.trigger == .rightCommand && toCommand[.nextApp]?.trigger == .rightOption, "…the halves take Right ⌘ and app switching takes Right ⌥")
    let toOption = ShortcutConflicts.movingGroup(.switching, from: .rightCommand, to: .rightOption, in: defaults)
    check(dupes(toOption) == 0 && toOption[.nextApp]?.trigger == .rightOption && toOption[.leftHalf]?.trigger == .rightCommand, "App Switching → Right ⌥ swaps the same way")
    let toCaps = ShortcutConflicts.movingGroup(.snapping, from: .rightOption, to: .capsLock, in: defaults)
    check(dupes(toCaps) == 0 && toCaps[.fill]?.trigger == .capsLock && toCaps[.nextApp]?.trigger == .rightCommand, "Window Snapping → Caps Lock leaves app switching alone")
    let back = ShortcutConflicts.movingGroup(.snapping, from: .rightCommand, to: .rightOption, in: toCommand)
    check(back == defaults, "swapping back restores the defaults exactly")
}

// MARK: Choosing the side macOS keeps moves Louver's shortcuts off it
do {
    func dupes(_ b: [WindowAction: KeyBinding]) -> Int { b.count - Set(b.values).count }
    let defaults = WindowAction.defaultBindings
    check(ShortcutConflicts.movingOff(.left, in: defaults) == defaults, "macOS on the left: the defaults are already on the right and stay")
    let onLeft = ShortcutConflicts.movingOff(.right, in: defaults)
    check(onLeft.values.allSatisfy { $0.trigger.side != .right } && dupes(onLeft) == 0, "macOS on the right: every shortcut moves to the left")
    check(ShortcutConflicts.clashingActions(in: onLeft, normalSide: .right).isEmpty, "…and nothing clashes afterwards")
    check(ShortcutConflicts.movingOff(.left, in: onLeft) == defaults, "choosing the left again restores the defaults exactly")
    var caps = defaults; caps[.fill]?.trigger = .capsLock
    check(ShortcutConflicts.movingOff(.right, in: caps)[.fill]?.trigger == .capsLock, "a Caps Lock shortcut stays on Caps Lock")
    // The same keys on both sides: moving one side over would double them up, so the sides swap.
    var both = defaults
    both[.fill] = KeyBinding(trigger: .rightOption, keyCode: KeyCode.f)
    both[.center] = KeyBinding(trigger: .leftOption, keyCode: KeyCode.f)
    let swapped = ShortcutConflicts.movingOff(.right, in: both)
    check(dupes(swapped) == dupes(both) && swapped[.fill]?.trigger == .leftOption && swapped[.center]?.trigger == .rightOption,
          "the same keys on both sides swap instead of doubling up")
}

// MARK: Keyboard layouts on which ⌥ is part of ordinary typing
check(KeyboardLayout.isEnglishLayout("com.apple.keylayout.US") && KeyboardLayout.isEnglishLayout("com.apple.keylayout.ABC")
      && KeyboardLayout.isEnglishLayout("com.apple.keylayout.British-PC") && KeyboardLayout.isEnglishLayout("com.apple.keylayout.Dvorak-Left"),
      "US, ABC, British and Dvorak layouts don't need the Right ⌥ hint")
check(!KeyboardLayout.isEnglishLayout("com.apple.keylayout.German") && !KeyboardLayout.isEnglishLayout("com.apple.keylayout.PolishPro")
      && !KeyboardLayout.isEnglishLayout("com.apple.keylayout.French") && !KeyboardLayout.isEnglishLayout("com.apple.keylayout.ABC-AZERTY"),
      "German, Polish, French and AZERTY layouts get the hint")

// MARK: Snap Assist: the keys it takes while it's showing
do {
    final class Picked: @unchecked Sendable { var keys: [AssistKey] = [] }
    let picked = Picked()
    engine.onAssistKey = { picked.keys.append($0) }
    var assist = HotkeyConfig()
    for (a, b) in WindowAction.defaultBindings { assist.bindings[b] = a }
    assist.assistTrigger = .rightOption
    engine.config = assist
    let one: UInt16 = 0x12, two: UInt16 = 0x13, five: UInt16 = 0x17
    check(!send(KeyCode.escape, []) && !send(one, rOpt) && picked.keys.isEmpty, "with nothing offered, Esc and Right ⌥ 1 pass through")
    _ = send(KeyCode.escape, [], type: .keyUp); _ = send(one, rOpt, type: .keyUp)
    assist.assistCount = 3
    engine.config = assist
    check(send(two, rOpt) && picked.keys == [.pick(2)], "Right ⌥ 2 picks the second window")
    check(send(two, rOpt, type: .keyUp), "…and its key-up is swallowed too")
    check(!send(five, rOpt), "a digit past the last window passes through (Right ⌥ 5 still types)")
    _ = send(five, rOpt, type: .keyUp)
    picked.keys.removeAll()
    check(send(one, []) && picked.keys == [.pick(1)], "1 by itself picks the first window")
    check(send(one, [], type: .keyUp), "…and its key-up is swallowed too")
    picked.keys.removeAll()
    check(send(0x55, []) && picked.keys == [.pick(3)], "3 on the number pad picks the third")
    _ = send(0x55, [], type: .keyUp)
    picked.keys.removeAll()
    check(!send(five, []) && picked.keys.isEmpty, "a plain digit past the last window still types")
    _ = send(five, [], type: .keyUp)
    check(!send(one, lOpt) && !send(one, rCmd) && !send(one, lCmd) && !send(one, .maskShift) && !send(one, .maskControl) && picked.keys.isEmpty,
          "Left ⌥ 1, Right ⌘ 1, ⌘1, ⇧1 and ⌃1 pass through")
    _ = send(one, [], type: .keyUp)
    check(!send(one, CGEventFlags(rawValue: rOpt.rawValue | CGEventFlags.maskShift.rawValue)), "Right ⌥ ⇧ 1 passes through")
    _ = send(one, rOpt, type: .keyUp)
    // Arrows move a highlight; Return picks it, but only after an arrow in this offer.
    picked.keys.removeAll()
    check(!send(KeyCode.returnKey, []) && picked.keys.isEmpty, "Return before any arrow is the app's")
    _ = send(KeyCode.returnKey, [], type: .keyUp)
    check(send(KeyCode.rightArrow, []) && picked.keys == [.move(1, 0)], "→ by itself moves the highlight")
    check(send(KeyCode.rightArrow, [], type: .keyUp), "…and its key-up is swallowed too")
    picked.keys.removeAll()
    do {
        let e = key(KeyCode.downArrow, down: true, flags: []); e.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        check(send(KeyCode.downArrow, []) && engine.handle(type: .keyDown, event: e) == nil && picked.keys == [.move(0, 1), .move(0, 1)],
              "a held ↓ keeps moving it")
        _ = send(KeyCode.downArrow, [], type: .keyUp)
    }
    picked.keys.removeAll()
    check(send(KeyCode.returnKey, []) && picked.keys == [.confirm], "Return after an arrow picks the highlighted window")
    _ = send(KeyCode.returnKey, [], type: .keyUp)
    check(!send(KeyCode.rightArrow, lCmd) && !send(KeyCode.rightArrow, .maskShift) && !send(KeyCode.returnKey, .maskShift),
          "⌘→, ⇧→ and ⇧Return pass through")
    _ = send(KeyCode.rightArrow, [], type: .keyUp); _ = send(KeyCode.returnKey, [], type: .keyUp)
    // The next offer starts clean: Return isn't taken because of an arrow in the last one.
    assist.assistGeneration += 1
    engine.config = assist
    picked.keys.removeAll()
    check(!send(KeyCode.returnKey, []) && picked.keys.isEmpty, "in a new offer, Return is the app's again until an arrow is pressed")
    _ = send(KeyCode.returnKey, [], type: .keyUp)
    picked.keys.removeAll()
    check(send(KeyCode.escape, []) && picked.keys == [.cancel], "Esc on its own skips the offer")
    _ = send(KeyCode.escape, [], type: .keyUp)
    check(!send(KeyCode.escape, lCmd) && !send(KeyCode.escape, rOpt), "Esc with a modifier passes through (⌘ Esc, ⌥ Esc)")
    _ = send(KeyCode.escape, [], type: .keyUp)
    check(send(KeyCode.leftArrow, rOpt.union(arrowExtra)) && box.actions == [.leftHalf], "shortcuts still work while it's showing")
    _ = send(KeyCode.leftArrow, rOpt, type: .keyUp)
    // Someone's own shortcut on Right ⌥ 1 stays theirs.
    assist.bindings[KeyBinding(trigger: .rightOption, keyCode: one)] = .center
    engine.config = assist
    picked.keys.removeAll()
    check(send(one, rOpt) && box.actions == [.center] && picked.keys.isEmpty, "a shortcut on Right ⌥ 1 wins over picking")
    _ = send(one, rOpt, type: .keyUp)
    // The moment between the snap and the panel appearing: digits already belong to it.
    assist.bindings[KeyBinding(trigger: .rightOption, keyCode: one)] = nil
    assist.assistCount = 0
    assist.assistPending = true
    engine.config = assist
    picked.keys.removeAll()
    check(send(five, rOpt) && picked.keys == [.pick(5)], "before the panel is up, Right ⌥ 5 is kept for it rather than typed")
    _ = send(five, rOpt, type: .keyUp)
    check(!send(KeyCode.escape, []), "…but Esc isn't taken until there's a panel to skip")
    _ = send(KeyCode.escape, [], type: .keyUp)
    check(!send(five, []) && !send(five, lOpt), "…and a plain 5 or Left ⌥ 5 still types")
    _ = send(five, [], type: .keyUp)
    assist.assistPending = false
    assist.assistCount = 3
    assist.paused = true
    engine.config = assist
    check(!send(KeyCode.escape, []), "paused: Esc passes through")
    _ = send(KeyCode.escape, [], type: .keyUp)
    engine.config = cfg
    check(AssistKey.digit(for: 0x12) == 1 && AssistKey.digit(for: 0x19) == 9 && AssistKey.digit(for: 0x1D) == nil, "digit keys 1–9 by position; 0 isn't one")
}

// MARK: Snap Assist: the side a snap leaves free
do {
    let screens = [CGRect(x: 0, y: 25, width: 1440, height: 875), CGRect(x: 1440, y: 0, width: 1080, height: 1920)]
    for visible in screens {
        for gap in [CGFloat(0), 10] {
            let area = visible.insetBy(dx: gap, dy: gap)
            func frame(_ a: WindowAction, _ cycle: Int = 0) -> CGRect { a.targetFrame(visible: visible, current: visible, gap: gap, cycle: cycle)!.0 }
            let cases: [(WindowAction, Int, Int)] = [(.leftHalf, 0, 1), (.rightHalf, 0, 1), (.topHalf, 0, 1), (.bottomHalf, 0, 1),
                                                     (.leftHalf, 1, 3), (.leftHalf, 2, 3), (.rightHalf, 1, 3), (.topHalf, 2, 3), (.bottomHalf, 4, 3),
                                                     (.leftThird, 0, 1), (.rightThird, 0, 1), (.leftTwoThirds, 0, 1), (.rightTwoThirds, 0, 1)]
            for (action, cycle, steps) in cases {
                guard let other = action.assistComplement(cycle: cycle, steps: steps) else { check(false, "\(action) has a free side"); continue }
                let a = frame(action, cycle), b = frame(other.action, other.cycle)
                let overlap = a.intersection(b)
                let together = a.union(b)
                let covered = a.width * a.height + b.width * b.height
                check((overlap.isNull || overlap.width * overlap.height < 4) && together.isApproximately(area, tolerance: 1)
                      && abs(covered - together.width * together.height) <= together.width * gap + together.height * gap + 2000,
                      "\(action) step \(cycle) and \(other.action) step \(other.cycle) share \(Int(visible.width))×\(Int(visible.height)) exactly (gap \(Int(gap)))")
            }
        }
    }
    check(WindowAction.topLeft.assistComplement() == nil && WindowAction.centerThird.assistComplement() == nil
          && WindowAction.fill.assistComplement() == nil && WindowAction.center.assistComplement() == nil,
          "quarters, the centre third, Fill and Center leave no single free side")
    check(WindowAction.leftHalf.assistComplement(cycle: 1, steps: 1)! == (.rightHalf, 0), "with cycling off, a half always leaves a half")

    let vis = CGRect(x: 0, y: 25, width: 1440, height: 875)
    let right = WindowAction.rightHalf.targetFrame(visible: vis, current: vis, gap: 0)!.0
    let left = WindowAction.leftHalf.targetFrame(visible: vis, current: vis, gap: 0)!.0
    check(WindowAction.freeArea(right, clearOf: left, gap: 0) == right, "the free side is the whole other half")
    // An app with a minimum width of 900 snapped left: the free side starts where it ends.
    let wide = CGRect(x: 0, y: 25, width: 900, height: 875)
    check(WindowAction.freeArea(right, clearOf: wide, gap: 8) == CGRect(x: 908, y: 25, width: 532, height: 875), "a window wider than its place cuts the free side back, gap included")
    check(WindowAction.freeArea(left, clearOf: CGRect(x: 500, y: 25, width: 940, height: 875), gap: 0) == CGRect(x: 0, y: 25, width: 500, height: 875), "…on the left side too")
    check(WindowAction.freeArea(right, clearOf: CGRect(x: 0, y: 25, width: 1300, height: 875), gap: 0) == nil, "too little left over: nothing is offered")
    let bottom = WindowAction.bottomHalf.targetFrame(visible: vis, current: vis, gap: 0)!.0
    check(WindowAction.freeArea(bottom, clearOf: CGRect(x: 0, y: 25, width: 1440, height: 500), gap: 0) == CGRect(x: 0, y: 525, width: 1440, height: 375), "a tall top window cuts the bottom side back")
    check(WindowAction.freeArea(CGRect(x: 0, y: 25, width: 1440, height: 300), clearOf: .zero, gap: 0) == nil, "a side too short for the cards isn't offered")

}

// MARK: Linked resizing: the window beside follows the shared edge
do {
    let left = CGRect(x: 0, y: 25, width: 720, height: 875), right = CGRect(x: 720, y: 25, width: 720, height: 875)
    let area = CGRect(x: 0, y: 25, width: 1440, height: 875)
    let grown = WindowAction.resized(left, in: area, grow: true)
    check(grown.minX == 0 && grown.width > 720 && grown.height == 875, "Larger on a left half moves only its right edge")
    var linked = WindowAction.linkedFrames(from: left, to: grown, neighbours: [right], gap: 0)
    check(linked[0] == CGRect(x: grown.maxX, y: 25, width: 1440 - grown.maxX, height: 875), "…and the right half gives up exactly that much: \(String(describing: linked[0]))")
    let shrunk = WindowAction.resized(right, in: area, grow: false)
    linked = WindowAction.linkedFrames(from: right, to: shrunk, neighbours: [left], gap: 0)
    check(linked[0] == CGRect(x: 0, y: 25, width: shrunk.minX, height: 875), "Smaller on a right half lets the left half grow into the space")
    // With a gap, the gap is kept.
    let gl = WindowAction.leftHalf.targetFrame(visible: area, current: area, gap: 10)!.0
    let gr = WindowAction.rightHalf.targetFrame(visible: area, current: area, gap: 10)!.0
    let gGrown = WindowAction.resized(gl, in: area.insetBy(dx: 10, dy: 10), grow: true)
    linked = WindowAction.linkedFrames(from: gl, to: gGrown, neighbours: [gr], gap: 10)
    check(linked[0].map { $0.minX - gGrown.maxX == 10 && $0.maxX == gr.maxX } == true, "the gap between the pair stays 10 pt")
    // Stacked windows follow a top or bottom edge.
    let top = CGRect(x: 0, y: 25, width: 1440, height: 438), below = CGRect(x: 0, y: 463, width: 1440, height: 437)
    let taller = WindowAction.resized(top, in: area, grow: true)
    linked = WindowAction.linkedFrames(from: top, to: taller, neighbours: [below], gap: 0)
    check(linked[0] == CGRect(x: 0, y: taller.maxY, width: 1440, height: 900 - taller.maxY), "a bottom half follows the top half's lower edge")
    // Quarters beside a half: both follow.
    let q1 = CGRect(x: 720, y: 25, width: 720, height: 438), q2 = CGRect(x: 720, y: 463, width: 720, height: 437)
    linked = WindowAction.linkedFrames(from: left, to: grown, neighbours: [q1, q2], gap: 0)
    check(linked.count == 2 && linked[0]?.minX == grown.maxX && linked[1]?.minX == grown.maxX && linked[1]?.maxY == 900, "two quarters stacked beside a half both follow it")
    // Four tiles: Larger on the top left moves a corner, and all three others give way.
    let tl = CGRect(x: 0, y: 25, width: 720, height: 438), tr = CGRect(x: 720, y: 25, width: 720, height: 438)
    let bl = CGRect(x: 0, y: 463, width: 720, height: 437), br = CGRect(x: 720, y: 463, width: 720, height: 437)
    let corner4 = WindowAction.resized(tl, in: area, grow: true)
    linked = WindowAction.linkedFrames(from: tl, to: corner4, neighbours: [tr, bl, br], gap: 0)
    let after = [corner4, linked[0] ?? tr, linked[1] ?? bl, linked[2] ?? br]
    let overlapping = after.indices.contains { i in after.indices.contains { j in i < j && after[i].intersection(after[j]).width > 1 && after[i].intersection(after[j]).height > 1 } }
    check(linked.count == 3 && !overlapping && linked[2] == CGRect(x: corner4.maxX, y: corner4.maxY, width: 1440 - corner4.maxX, height: 900 - corner4.maxY),
          "Larger on one of four tiles: no tile is covered, the diagonal one gives way on both sides \(after)")
    // …but a diagonal window is left alone when only one edge moves (it can't be reached).
    check(WindowAction.linkedFrames(from: tl, to: CGRect(x: 0, y: 25, width: 806, height: 438), neighbours: [br], gap: 0).isEmpty,
          "a diagonal window stays put when only one edge moves")
    // A held key measures from where the pair stood when the key went down.
    let heldTo = CGRect(x: 0, y: 25, width: 978, height: 875)
    check(WindowAction.linkedFrames(from: left, to: heldTo, neighbours: [right], gap: 0)[0] == CGRect(x: 978, y: 25, width: 462, height: 875),
          "after several repeats the neighbour is still set against the final edge")
    // Windows that aren't against the edge are left alone.
    let floating = CGRect(x: 800, y: 100, width: 500, height: 400), far = CGRect(x: 960, y: 25, width: 480, height: 875)
    check(WindowAction.linkedFrames(from: left, to: grown, neighbours: [floating, far], gap: 0).isEmpty, "a floating window and one not touching the edge stay put")
    check(WindowAction.linkedFrames(from: left, to: grown, neighbours: [CGRect(x: 720, y: 700, width: 720, height: 200)], gap: 0)[0]?.minX == grown.maxX,
          "a short window that lies wholly along the edge follows it")
    let corner = CGRect(x: 720, y: 760, width: 400, height: 140)
    check(WindowAction.linkedFrames(from: CGRect(x: 0, y: 25, width: 720, height: 300), to: CGRect(x: 0, y: 25, width: 806, height: 300), neighbours: [corner], gap: 0).isEmpty,
          "a window that only meets the corner, not the edge, stays put")
    // A neighbour that would be squeezed to a sliver is left alone.
    let nearlyAll = CGRect(x: 0, y: 25, width: 1250, height: 875)
    check(WindowAction.linkedFrames(from: left, to: nearlyAll, neighbours: [right], gap: 0).isEmpty, "a neighbour isn't squeezed below a usable width")
    check(WindowAction.linkedFrames(from: left, to: left, neighbours: [right], gap: 0).isEmpty, "no edge moved: nothing follows")
}

// MARK: The keyboard picture
do {
    let defaults = WindowAction.defaultBindings
    let option = KeyboardMap.layout(for: .rightOption, bindings: defaults)
    check(option.others.isEmpty && option.onKeys.count == defaults.values.filter { $0.trigger == .rightOption }.count,
          "every default Right ⌥ shortcut has its own key on the picture")
    check(option.onKeys[KeyCode.u] == .topLeft && option.onKeys[KeyCode.k] == .bottomRight && option.onKeys[KeyCode.leftArrow] == .leftHalf
          && option.onKeys[KeyCode.delete] == .restore, "U is top left, K is bottom right, ← is the left half, ⌫ is Undo")
    let command = KeyboardMap.layout(for: .rightCommand, bindings: defaults)
    check(command.onKeys == [KeyCode.leftArrow: .previousApp, KeyCode.rightArrow: .nextApp] && command.others == [.focusLeft, .focusRight, .focusUp, .focusDown],
          "Right ⌘: the arrows switch apps, and the four ⇧ shortcuts are listed beside the picture")
    var custom = defaults
    custom[.fill] = KeyBinding(trigger: .rightOption, keyCode: 0x60)   // F5: not drawn
    check(KeyboardMap.layout(for: .rightOption, bindings: custom).others == [.fill], "a shortcut on a key that isn't drawn is listed, not lost")
    check(KeyboardMap.layout(for: .rightOption, bindings: defaults) { $0 != .tileAll }.onKeys[KeyCode.t] == nil, "a switched-off action leaves its key blank")
    check(KeyboardMap.layout(for: .capsLock, bindings: defaults).onKeys.isEmpty, "a trigger with no shortcuts shows a bare keyboard")
    // Both keyboards: rows are the same width, keys never overlap, each trigger key is drawn once.
    for shape in KeyboardShape.allCases {
        let keys = KeyboardMap.keys(shape)
        // A key's cells: one per row it covers (a UK Return covers two, narrower in the second).
        func cells(_ key: KeyboardMap.Key) -> [(row: Int, x: CGFloat, width: CGFloat)] {
            key.isTall ? [(key.row, key.x, key.width), (key.row + 1, key.x + key.notch, key.width - key.notch)] : [(key.row, key.x, key.width)]
        }
        let all = keys.flatMap { key in cells(key).map { (id: key.id, row: $0.row, x: $0.x, width: $0.width) } }
        let widths = Dictionary(grouping: all.filter { $0.x < KeyboardMap.arrowsX }, by: \.row).mapValues { $0.map(\.width).reduce(0, +) }
        check(widths.count == KeyboardMap.rows && widths.values.allSatisfy { abs($0 - 14.5) < 0.001 }, "\(shape.title): all five rows are 14.5 keys wide \(widths)")
        let overlaps = all.contains { a in all.contains { b in a.id != b.id && a.row == b.row && a.x < b.x + b.width - 0.001 && b.x < a.x + a.width - 0.001 } }
        check(!overlaps && all.allSatisfy { $0.x + $0.width <= KeyboardMap.columns }, "\(shape.title): no two keys overlap, and none runs off the picture")
        let triggers = keys.compactMap { key -> TriggerKey? in if case .trigger(let t) = key.kind { return t } else { return nil } }
        check(Set(triggers) == Set(TriggerKey.allCases) && triggers.count == TriggerKey.allCases.count, "\(shape.title): each trigger key is on the picture exactly once")
        check(KeyboardMap.keyCodes(shape).count == keys.count - 5 - 4, "\(shape.title): every ordinary key has its own key code")
        check(KeyboardMap.layout(for: .rightOption, bindings: defaults, shape: shape).others.isEmpty, "\(shape.title): every default Right ⌥ shortcut has a key on the picture")
    }
    let uk = KeyboardMap.keys(.uk), us = KeyboardMap.keys(.us)
    check(KeyboardMap.keyCodes(.uk).contains(KeyCode.section) && !KeyboardMap.keyCodes(.us).contains(KeyCode.section), "§ is on the UK keyboard only")
    check(uk.filter(\.isTall).count == 1 && us.allSatisfy { !$0.isTall }, "only the UK keyboard has a tall Return")
    check(uk.first { $0.kind == .key(KeyCode.grave) }?.row == 3 && us.first { $0.kind == .key(KeyCode.grave) }?.row == 0, "` is beside the left Shift on a UK keyboard and at the top left on a US one")
    check(uk.first { $0.kind == .key(KeyCode.backslash) }?.row == 2 && us.first { $0.kind == .key(KeyCode.backslash) }?.row == 1, "\\ is beside Return on a UK keyboard and above it on a US one")
    check(uk.count == us.count + 1, "the UK keyboard has one key more")
}

// MARK: Version numbers (the update check)
check(VersionNumber.isNewer("1.1", than: "1.0") && VersionNumber.isNewer("1.0.1", than: "1.0") && VersionNumber.isNewer("2.0", than: "1.9.9"), "1.1, 1.0.1 and 2.0 are newer than what came before")
check(VersionNumber.isNewer("1.10", than: "1.9"), "1.10 is newer than 1.9 (numbers, not text)")
check(!VersionNumber.isNewer("1.0", than: "1.0") && !VersionNumber.isNewer("1.0.0", than: "1.0") && !VersionNumber.isNewer("1.0", than: "1.0.0"), "1.0 and 1.0.0 are the same version")
check(!VersionNumber.isNewer("0.9", than: "1.0") && !VersionNumber.isNewer("", than: "1.0") && !VersionNumber.isNewer("garbage", than: "1.0"), "an older, empty or unreadable version is never newer")
check(VersionNumber.isNewer("v1.2", than: "1.1") && VersionNumber.isNewer("1.2-beta", than: "1.1"), "a v in front or a suffix doesn't confuse it")

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
