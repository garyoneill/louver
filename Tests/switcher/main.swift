// Drives the real AppSwitcher (Louver/AppSwitcher/AppSwitcher.swift) with stand-ins for the
// HUD, the hotkey manager and the settings, and made-up window lists, so its selection, row
// and search logic can be checked without showing anything or touching real windows.
//
// It never switches, quits, hides, closes or minimizes anything: every scenario ends with
// Esc, and the only "release" happens in practice mode (which doesn't activate).
// Needs at least three ordinary apps running. Run with Scripts/test.sh.
import AppKit
import ApplicationServices

// ---------- Stand-ins ----------
enum AppOrder { case launch, recent }

final class AppSettings {
    var includeHiddenApps = true
    var appOrder = AppOrder.launch
    // Caps Lock as the trigger: the switcher's "is it still held?" check then relies on the
    // hotkey manager alone (below: always yes), so the idle timer never commits by itself.
    func binding(for action: WindowAction) -> KeyBinding? { KeyBinding(trigger: .capsLock, keyCode: KeyCode.rightArrow) }
}

@MainActor
final class HotkeyManager {
    static let shared = HotkeyManager()
    var switcherActive = false
    func setSwitcherActive(_ active: Bool) { switcherActive = active }
    func isTriggerHeld(_ trigger: TriggerKey) -> Bool { true }
}

@MainActor
final class AppSwitcherHUD {
    static var instance: AppSwitcherHUD?
    static var content: SwitcherHUDContent?
    static var visible = false
    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?
    var onHoverWindow: ((Int) -> Void)?
    var onClickWindow: ((Int) -> Void)?
    init() { Self.instance = self }
    func show(_ content: SwitcherHUDContent) { Self.content = content; Self.visible = true }
    func fadeOut() { Self.visible = false }
}

// ---------- Helpers ----------
var failures = 0
func check(_ cond: Bool, _ msg: String) { if !cond { failures += 1; print("FAIL: \(msg)") } else { print("ok: \(msg)") } }

final class FakeWindows: @unchecked Sendable {
    private let lock = NSLock()
    private var lists: [pid_t: [(String, Bool)]] = [:]
    private var reads: [pid_t: Int] = [:]
    func set(_ pid: pid_t, _ list: [(String, Bool)]) { lock.lock(); lists[pid] = list; lock.unlock() }
    func read(_ pid: pid_t) -> [SwitcherWindow] {
        lock.lock(); defer { lock.unlock() }
        reads[pid, default: 0] += 1
        let element = AXUIElementCreateApplication(pid)   // never acted on
        return (lists[pid] ?? []).map { SwitcherWindow(element: element, title: $0.0, isMinimized: $0.1) }
    }
    func readCount(_ pid: pid_t) -> Int { lock.lock(); defer { lock.unlock() }; return reads[pid] ?? 0 }
    func resetCounts() { lock.lock(); reads = [:]; lock.unlock() }
}

let fake = FakeWindows()

@MainActor func runTests() {
    let switcher = AppSwitcher(settings: AppSettings())
    switcher.windowReader = { pid, _ in fake.read(pid) }

    var content: SwitcherHUDContent { AppSwitcherHUD.content! }
    var selectedPID: pid_t? { content.items.indices.contains(content.selected) ? content.items[content.selected].app.processIdentifier : nil }
    var titles: [String]? { content.windows?.map(\.title) }
    func spin(_ seconds: TimeInterval = 0.25) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    // Key codes for characters in the current layout, so the test types real text on any keyboard.
    var keyCodes: [Character: UInt16] = [:]
    for code in UInt16(0)...0x32 where SwitcherKey.isPrintable(code) {
        if let text = SwitcherKeyboard.text(keyCode: code, shift: false), text.count == 1, keyCodes[text.first!] == nil { keyCodes[text.first!] = code }
    }
    func canType(_ text: String) -> Bool { text.lowercased().allSatisfy { $0 == " " || keyCodes[$0] != nil } }
    /// Types text into the open switcher. While the search is empty every key is shifted:
    /// unshifted Q / H / W / M on an empty search are commands (quit, hide…), which this test
    /// must never trigger.
    func type(_ text: String) {
        for ch in text.lowercased() {
            guard AppSwitcherHUD.visible else { check(false, "switcher closed while typing"); return }
            guard let code = ch == " " ? KeyCode.space : keyCodes[ch] else { check(false, "no key types '\(ch)' on this layout"); continue }
            switcher.handle(.character(keyCode: code, shift: content.query.isEmpty))
        }
    }
    func jump(_ number: Int) { switcher.handle(.character(keyCode: SwitcherCommand.digitKeyCodes[number - 1], shift: false)) }
    func esc() { switcher.handle(.cancel) }

    // ---------- Opening ----------
    switcher.step(1)
    guard AppSwitcherHUD.visible, content.items.count >= 3 else {
        print("SKIPPED: needs at least three ordinary apps running (found \(AppSwitcherHUD.content?.items.count ?? 0))")
        switcher.handle(.cancel)
        return
    }
    let apps = content.items.map(\.app)
    let pids = apps.map(\.processIdentifier)
    let names = apps.map { $0.localizedName ?? "" }
    let fakeTitles: [[String]] = [["Alpha zzqxreport", "Beta zzqxnotes", "Gamma plain"], ["Zzqxbudget 2027"], []]
    func expectedTitles(_ pid: pid_t?) -> [String] { pids.firstIndex(of: pid ?? -1).map { $0 < 3 ? fakeTitles[$0] : ["Untitled"] } ?? [] }
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    check(HotkeyManager.shared.switcherActive, "opening tells the tap the switcher is active")
    check(content.windows == nil && content.query.isEmpty && content.sessionCount == apps.count, "opens collapsed, with no search")
    if let front, let i = pids.firstIndex(of: front) {
        check(content.selected == (i + 1) % apps.count, "first → selects the app after the frontmost one")
    }

    // Made-up windows. The tokens can't appear in a real app name.
    fake.set(pids[0], [("Alpha zzqxreport", false), ("Beta zzqxnotes", true), ("Gamma plain", false)])
    fake.set(pids[1], [("Zzqxbudget 2027", false)])
    fake.set(pids[2], [])
    for pid in pids.dropFirst(3) { fake.set(pid, [("Untitled", false)]) }
    fake.resetCounts()

    // ---------- Window row ----------
    jump(1)
    check(content.selected == 0, "1 jumps to the first app")
    check(fake.readCount(pids[0]) == 0, "no windows are read while the row is closed")
    switcher.handle(.expand)
    let start0 = pids[0] == front ? 1 : 0
    check(titles == ["Alpha zzqxreport", "Beta zzqxnotes", "Gamma plain"], "↓ lists the app's windows \(titles ?? [])")
    check(content.selectedWindow == start0, "row starts on the front window (the next one for the app you're in)")
    check(content.windows?[1].isMinimized == true, "minimized windows are marked")
    switcher.handle(.expand)
    check(titles?.count == 3 && content.selectedWindow == start0, "↓ again changes nothing")
    jump(1)   // back to a known place: jumping to the selected app keeps the row
    while content.selectedWindow > 0 { switcher.step(-1) }
    check(content.selected == 0 && content.selectedWindow == 0, "← moves back through the row")
    switcher.step(1); switcher.step(1)
    check(content.selected == 0 && content.selectedWindow == 2, "→ moves through the row")
    switcher.step(1)
    check(content.selected == 1 && titles == ["Zzqxbudget 2027"] && content.selectedWindow == 0, "→ past the end goes on to the next app's first window")
    switcher.handle(.previous)
    check(content.selected == 0 && content.selectedWindow == 2, "← past the start goes back to the previous app's last window")
    switcher.handle(.next); switcher.handle(.next)
    check(content.selected == 2 && titles == [], "an app with no windows shows an empty row")
    switcher.step(-1)
    check(content.selected == 1 && content.selectedWindow == 0, "← from an empty row goes back")
    check(fake.readCount(pids[0]) == 1 && fake.readCount(pids[1]) == 1, "each app's windows are read once per session")
    AppSwitcherHUD.instance?.onHoverWindow?(0)
    jump(1)
    AppSwitcherHUD.instance?.onHoverWindow?(2)
    check(content.selected == 0 && content.selectedWindow == 2, "hovering a window selects it")
    AppSwitcherHUD.instance?.onHoverWindow?(9)
    check(content.selectedWindow == 2, "a stale hover index is ignored")
    switcher.handle(.collapse)
    check(content.windows == nil && content.selected == 0, "↑ closes the row")
    switcher.handle(.collapse)
    check(content.windows == nil, "↑ again changes nothing")
    switcher.step(1)
    check(content.selected == 1 && content.windows == nil, "with the row closed, → moves through apps")
    switcher.step(-1); switcher.step(-1)
    check(content.selected == apps.count - 1, "← wraps around the apps")
    AppSwitcherHUD.instance?.onHover?(1)
    check(content.selected == 1, "hovering an app selects it")
    esc()
    check(!AppSwitcherHUD.visible && !HotkeyManager.shared.switcherActive, "Esc with no search closes the switcher")
    HotkeyManager.shared.switcherActive = true
    switcher.handle(.expand); switcher.handle(.character(keyCode: KeyCode.a, shift: true)); switcher.handle(.backspace)
    check(!AppSwitcherHUD.visible && !HotkeyManager.shared.switcherActive, "keys with no switcher open do nothing, and release the tap")

    // ---------- Search ----------
    switcher.step(1)
    fake.resetCounts()
    let before = selectedPID
    type("zzqx")
    check(content.query == "Zzqx", "typed text is shown as typed (\(content.query))")
    check(content.items.isEmpty, "no app is called zzqx: nothing matches until titles are read")
    spin()
    check(content.items.map(\.app.processIdentifier) == [pids[0], pids[1]], "window titles are searched: two apps have a match")
    check(content.selected == 0 && titles == ["Alpha zzqxreport", "Beta zzqxnotes"] && content.selectedWindow == 0, "a title match opens the row with only the matching windows \(titles ?? [])")
    switcher.step(1); switcher.step(1)
    check(content.selected == 1 && titles == ["Zzqxbudget 2027"], "→ runs through the matching windows of every app")
    type("b")
    check(content.query == "Zzqxb" && content.items.map(\.app.processIdentifier) == [pids[1]] && titles == ["Zzqxbudget 2027"], "typing more narrows it")
    type("zz")
    check(content.items.isEmpty && content.windows == nil, "no match: empty")
    switcher.handle(.backspace); switcher.handle(.backspace)
    check(content.query == "Zzqxb" && content.items.count == 1, "⌫ widens it again")
    switcher.handle(.collapse)
    check(content.windows == nil && content.items.count == 1, "↑ closes a row that opened by itself")
    switcher.handle(.backspace)
    check(content.query == "Zzqx" && content.windows != nil, "editing the search lets it open again")
    esc()
    check(AppSwitcherHUD.visible && content.query.isEmpty && content.items.count == apps.count, "Esc clears the search first")
    check(selectedPID == pids[0] && content.windows == nil, "…keeping the selected app, row closed")
    type(" ")
    check(content.query.isEmpty, "a leading space isn't a search")
    type("alpha zzqx")
    check(content.items.map(\.app.processIdentifier) == [pids[0]] && titles == ["Alpha zzqxreport"], "several words: all must match")
    esc(); esc()
    check(!AppSwitcherHUD.visible, "Esc again closes the switcher")
    _ = before

    // By app name: every app whose name contains the text, best match selected.
    if let target = names.first(where: { !$0.isEmpty && canType($0) }) {
        switcher.step(1)
        type(target)
        let shownNames = content.items.map { $0.app.localizedName ?? "" }
        check(!shownNames.isEmpty && shownNames.allSatisfy { $0.range(of: target, options: [.caseInsensitive, .diacriticInsensitive]) != nil }, "typing an app's name (\(target)) shows the apps containing it \(shownNames)")
        check(content.items.indices.contains(content.selected) && (content.items[content.selected].app.localizedName ?? "").lowercased().hasPrefix(target.lowercased()), "…with a name that starts with it selected")
        check(content.windows == nil, "a name match doesn't open the row by itself")
        switcher.handle(.expand)
        check(titles == expectedTitles(selectedPID), "↓ on a name match lists all of its windows \(titles ?? [])")
        esc(); esc()
        check(!AppSwitcherHUD.visible, "closed")
    }

    // Q / H / W / M and 1–9 are commands only while nothing is typed.
    switcher.step(1)
    type("x9")
    check(content.query == "X9" || content.query.count == 2, "digits type once a search has started (\(content.query))")
    if !content.query.isEmpty, let q = keyCodes["q"], let w = keyCodes["w"], let m = keyCodes["m"], let h = keyCodes["h"] {
        for code in [q, h, w, m] { switcher.handle(.character(keyCode: code, shift: false)) }
        check(content.query.lowercased().hasSuffix("qhwm") && AppSwitcherHUD.visible, "Q, H, W, M are letters once a search has started (\(content.query))")
    }
    esc(); esc()
    check(apps.allSatisfy { !$0.isTerminated }, "nothing was quit")

    // From here on commands are recorded, never carried out: nothing in this test can quit,
    // hide, close or minimize anything, whatever the code under test does.
    var performed: [(command: SwitcherCommand, pid: pid_t?)] = []
    switcher.commandPerformer = { performed.append(($0, $1)) }

    // A search that begins with a command letter: typed at typing speed it is a search, and
    // the command never runs.
    if let m = keyCodes["m"], let a = keyCodes["a"], let w = keyCodes["w"], let o = keyCodes["o"],
       let q = keyCodes["q"], let u = keyCodes["u"], let h = keyCodes["h"] {
        for (first, second, word) in [(m, a, "ma"), (w, o, "wo"), (q, u, "qu"), (h, o, "ho")] {
            switcher.step(1)
            let hiddenBefore = apps.map(\.isHidden)
            switcher.handle(.character(keyCode: first, shift: false))
            check(content.query.isEmpty, "\(word.prefix(1).uppercased()) alone waits before acting")
            switcher.handle(.character(keyCode: second, shift: false))
            check(content.query.lowercased() == word, "typing “\(word)” searches for it (\(content.query))")
            spin(AppSwitcher.commandDelay + 0.2)
            check(content.query.lowercased() == word && performed.isEmpty && apps.allSatisfy { !$0.isTerminated } && apps.map(\.isHidden) == hiddenBefore,
                  "…and no command runs afterwards")
            esc(); esc()
        }
        // Taken back with Esc before it acts.
        switcher.step(1)
        switcher.handle(.character(keyCode: q, shift: false))
        esc()
        spin(AppSwitcher.commandDelay + 0.2)
        check(AppSwitcherHUD.visible && apps.allSatisfy { !$0.isTerminated }, "Q then Esc quits nothing and keeps the switcher open")
        // After a search has been typed and deleted, letters stay letters.
        switcher.handle(.character(keyCode: a, shift: false))
        switcher.handle(.backspace)
        check(content.query.isEmpty, "search deleted again")
        switcher.handle(.character(keyCode: w, shift: false))
        check(content.query.lowercased() == "w", "W after a deleted search is still a letter, not Close")
        esc(); esc()
        check(!AppSwitcherHUD.visible && apps.allSatisfy { !$0.isTerminated } && performed.isEmpty, "closed, nothing quit")

        // A command key on its own acts after the delay, on the app selected when it was pressed.
        switcher.step(1)
        var target = selectedPID
        switcher.handle(.character(keyCode: m, shift: false))
        check(performed.isEmpty, "M alone hasn't acted yet")
        spin(AppSwitcher.commandDelay + 0.2)
        check(performed.count == 1 && performed.first?.command == .minimizeWindow && performed.first?.pid == target, "…and minimizes after the delay")
        esc()

        // "W, →": the W is for the app selected at the press, not the one → moves to.
        performed = []
        switcher.step(1)
        target = selectedPID
        switcher.handle(.character(keyCode: w, shift: false))
        switcher.step(1)
        check(performed.count == 1 && performed.first?.command == .closeWindow && performed.first?.pid == target && selectedPID != target,
              "W then →: Close goes to the app that was selected, and then the selection moves")
        spin(AppSwitcher.commandDelay + 0.2)
        check(performed.count == 1, "…and it doesn't run a second time")
        esc()

        // Q, Q (the ⌘-Tab habit): the first acts at once, the second waits its turn.
        performed = []
        switcher.step(1)
        switcher.handle(.character(keyCode: q, shift: false))
        switcher.handle(.character(keyCode: q, shift: false))
        check(performed.count == 1 && performed.first?.command == .quit && content.query.isEmpty, "Q Q quits once straight away and isn't a search for “qq”")
        esc()
        spin(AppSwitcher.commandDelay + 0.2)
        check(performed.count == 1 && AppSwitcherHUD.visible, "…and Esc takes the second Q back")
        esc()

        // Esc on a pending command, then a new session: the old timer does nothing.
        performed = []
        switcher.step(1)
        switcher.handle(.character(keyCode: h, shift: false))
        esc(); esc()
        switcher.step(1)
        spin(AppSwitcher.commandDelay + 0.2)
        check(performed.isEmpty && AppSwitcherHUD.visible, "a command dropped in one session never runs in the next")
        esc()
        performed = []
    }

    // ---------- Release (practice mode: nothing is activated) ----------
    let practice = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 10, height: 10), styleMask: [.borderless], backing: .buffered, defer: false)
    practice.orderFrontRegardless()
    AppSwitcher.practiceMode = true
    AppSwitcher.practiceWindow = practice
    if practice.isVisible {
        switcher.step(1); jump(1); switcher.handle(.expand)
        switcher.triggerReleased()
        check(!AppSwitcherHUD.visible && !HotkeyManager.shared.switcherActive, "releasing the trigger closes the switcher")
        switcher.step(1); switcher.handle(.commit)
        check(!AppSwitcherHUD.visible, "Return closes it too")
        switcher.step(1)
        check(content.windows == nil && content.query.isEmpty, "a new session starts clean")
        esc()
        if let w = keyCodes["w"] {
            performed = []
            switcher.step(1)
            let target = selectedPID
            switcher.handle(.character(keyCode: w, shift: false))
            switcher.triggerReleased()
            check(performed.count == 1 && performed.first?.command == .closeWindow && performed.first?.pid == target && !AppSwitcherHUD.visible,
                  "W then letting go closes the window and the switcher")
        }
    } else { print("skipped: release checks (no practice window)") }
    AppSwitcher.practiceMode = false
    practice.orderOut(nil)
    check(NSWorkspace.shared.frontmostApplication?.processIdentifier == front, "the frontmost app never changed (if you switched apps yourself while this ran, run it again)")

}

MainActor.assumeIsolated { runTests() }
print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
