import Foundation
import CoreGraphics

/// Immutable snapshot of everything the tap needs to decide, without touching the main thread.
struct HotkeyConfig: Sendable {
    var bindings: [KeyBinding: WindowAction] = [:]
    var paused = false
    var snappingEnabled = true
    var switchingEnabled = true
    var capsLockEnabled = false
    /// The frontmost app is on the exclusion list: let snapping shortcuts through to it.
    var frontmostExcluded = false
    var recording = false
    /// The app switcher HUD is open: with its trigger held, the keyboard belongs to it
    /// (arrows, Esc, Return and typing; see SwitcherKey).
    var switcherActive = false
    var switcherTrigger: TriggerKey?
    /// Hold this key and drag to move a window, or right-drag to resize it (nil = off).
    var mouseTrigger: TriggerKey?
    /// Running apps on the exclusion list: their windows are never moved with the mouse.
    var excludedPIDs: Set<pid_t> = []
    /// Each display's usable area (AX coordinates), so clicks on the menu bar and Dock never
    /// start a move. Empty = don't restrict (tests).
    var usableAreas: [CGRect] = []
    /// Snap Assist is offering this many windows for the free side of the screen (0 = it
    /// isn't showing). While it is, Esc skips it and the snapping trigger with a digit picks.
    var assistCount = 0
    var assistTrigger: TriggerKey?
    /// Where Snap Assist's panel is on screen (AX coordinates) while it's showing. A click
    /// there is a click on one of its cards, even with the trigger still held from the snap,
    /// and must never be taken as "move the window underneath".
    var assistArea: CGRect?
    /// A snap has just been made and Snap Assist is about to appear. The trigger with a digit
    /// already belongs to it, so "snap, then 2" works as fast as it can be typed, and the digit
    /// never lands in the front app as a symbol in the moment before the panel is up.
    var assistPending = false
    /// Goes up by one each time Snap Assist appears, so the tap can tell one offer from the next.
    var assistGeneration = 0
}

/// Keys that go to Snap Assist while it's showing.
enum AssistKey: Sendable, Equatable {
    /// Esc: leave the free side as it is.
    case cancel
    /// A digit, by itself or with the snapping trigger: put that window (1 = the first) on
    /// the free side.
    case pick(Int)
    /// An arrow key: move the highlight one card that way (dx, dy; down and right are +1).
    case move(Int, Int)
    /// Return, after an arrow: pick the highlighted card.
    case confirm

    static func arrow(for keyCode: UInt16) -> (dx: Int, dy: Int)? {
        switch keyCode {
        case KeyCode.leftArrow: return (-1, 0)
        case KeyCode.rightArrow: return (1, 0)
        case KeyCode.upArrow: return (0, -1)
        case KeyCode.downArrow: return (0, 1)
        default: return nil
        }
    }

    /// The digit keys by position, top row left to right: 1 to 9.
    static let digitKeyCodes: [UInt16] = [0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19]
    /// The same digits on a number pad.
    static let keypadKeyCodes: [UInt16] = [0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5B, 0x5C]

    static func digit(for keyCode: UInt16) -> Int? {
        (digitKeyCodes.firstIndex(of: keyCode) ?? keypadKeyCodes.firstIndex(of: keyCode)).map { $0 + 1 }
    }
}

enum MouseGesture: Sendable { case move, resize }

/// A trigger key held on its own (for the shortcut cheat sheet): pressed, then either
/// released or interrupted by another key, modifier or click.
enum TriggerHold: Sendable, Equatable {
    case pressed(TriggerKey)
    case interrupted
    case released
}

/// A trigger-held drag, reported in global AX/CG coordinates (top-left origin).
enum MouseDrag: Sendable {
    case began(MouseGesture, CGPoint)
    case moved(CGPoint)
    case ended
}

/// Keys that go to the open app switcher while its trigger is held.
///
/// The tap only sorts keys into kinds, by position, which needs no keyboard-layout lookup (not
/// allowed on this thread). What a printable key means is decided on the main thread by the
/// switcher: Q quits while nothing has been typed, and is a letter of the search after that.
enum SwitcherKey: Sendable, Equatable {
    /// Esc: clear the search, or close the switcher without switching.
    case cancel
    /// Return: switch now, without waiting for the trigger to be released.
    case commit
    /// ↓ / ↑: show or hide the selected app's windows.
    case expand, collapse
    /// ← / →, when they aren't the switching shortcuts themselves (those arrive as actions).
    case previous, next
    case backspace
    /// A printable key, by position on the keyboard.
    case character(keyCode: UInt16, shift: Bool)

    /// nil for keys the switcher leaves alone (Tab, function keys, Shift-arrows…): those are
    /// matched against the normal shortcuts, or reach the frontmost app, as usual.
    static func from(keyCode: UInt16, shift: Bool) -> SwitcherKey? {
        if keyCode == KeyCode.delete { return .backspace }
        if isPrintable(keyCode) { return .character(keyCode: keyCode, shift: shift) }
        guard !shift else { return nil }
        switch keyCode {
        case KeyCode.escape: return .cancel
        case KeyCode.returnKey, KeyCode.keypadEnter: return .commit
        case KeyCode.downArrow: return .expand
        case KeyCode.upArrow: return .collapse
        case KeyCode.leftArrow: return .previous
        case KeyCode.rightArrow: return .next
        default: return nil
        }
    }

    /// Letters, digits, punctuation and Space: the main block of the keyboard (0x00–0x32, which
    /// includes the extra ISO key) minus Return and Tab, plus the two extra JIS keys.
    static func isPrintable(_ keyCode: UInt16) -> Bool {
        switch keyCode {
        case KeyCode.returnKey, KeyCode.tab: return false
        case 0x00...0x32, 0x5D, 0x5E: return true
        default: return false
        }
    }

    /// Holding the key repeats it. Everything else acts once per press.
    var repeats: Bool { self == .backspace || self == .previous || self == .next }
}

/// A key combination captured by the shortcut recorder. `trigger` is nil if the user
/// pressed a plain key, in which case the group's trigger is used.
struct RecordedKey: Sendable {
    var keyCode: UInt16
    var trigger: TriggerKey?
    var extras: ExtraModifiers
}

/// Owns the CGEventTap and runs it on a dedicated high-priority thread.
///
/// Why a separate thread: the tap sits in front of *every* keystroke on the system. If its
/// run loop were the main thread, any main-thread work (an AX call to a slow app, a SwiftUI
/// layout pass) would delay typing everywhere and could get the tap disabled by the system's
/// timeout. Here the callback only does a few integer comparisons against a lock-protected
/// snapshot, then hands matched actions to the main queue asynchronously.
final class EventTapEngine: @unchecked Sendable {

    var onAction: (@Sendable (WindowAction, _ isRepeat: Bool) -> Void)?
    var onTriggerReleased: (@Sendable (TriggerKey) -> Void)?
    var onRecorded: (@Sendable (RecordedKey?) -> Void)?
    var onSwitcherKey: (@Sendable (SwitcherKey) -> Void)?
    var onMouseDrag: (@Sendable (MouseDrag) -> Void)?
    var onTriggerHold: (@Sendable (TriggerHold) -> Void)?
    var onAssistKey: (@Sendable (AssistKey) -> Void)?
    /// Caps Lock mode is on, yet the Caps Lock key itself arrived: its remap has been lost.
    var onCapsLockLost: (@Sendable () -> Void)?

    private let lock = NSLock()
    private var _config = HotkeyConfig()
    var config: HotkeyConfig {
        get { lock.lock(); defer { lock.unlock() }; return _config }
        set { lock.lock(); _config = newValue; lock.unlock() }
    }

    /// Written on the main thread (start/stop), read on the tap thread: guarded by `lock`.
    private var _tap: CFMachPort?
    private var tap: CFMachPort? {
        get { lock.lock(); defer { lock.unlock() }; return _tap }
        set { lock.lock(); _tap = newValue; lock.unlock() }
    }
    private var source: CFRunLoopSource?
    private var thread: Thread?
    private var runLoop: CFRunLoop?

    // State below is only touched on the tap thread.
    private var lastFlags: UInt64 = 0 { didSet { publishHeld() } }
    private var capsDown = false { didSet { publishHeld() } }

    /// Which trigger keys are physically held right now, as seen by the tap itself. Read from
    /// the main thread (the app switcher waits for its trigger to be released). Tracking it
    /// here needs no extra permission, unlike querying the keyboard's hardware state, which
    /// macOS gates behind Input Monitoring.
    private var _held: Set<TriggerKey> = []
    func isHeld(_ trigger: TriggerKey) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return _held.contains(trigger)
    }

    private func publishHeld() {
        var held: Set<TriggerKey> = []
        if lastFlags & DeviceModifier.rightCommand != 0 { held.insert(.rightCommand) }
        if lastFlags & DeviceModifier.leftCommand != 0 { held.insert(.leftCommand) }
        if lastFlags & DeviceModifier.rightOption != 0 { held.insert(.rightOption) }
        if lastFlags & DeviceModifier.leftOption != 0 { held.insert(.leftOption) }
        if capsDown { held.insert(.capsLock) }
        lock.lock(); _held = held; lock.unlock()
    }
    // The switcher opens on the main thread, a moment after the tap swallows the shortcut that
    // asks for it. A key typed in that moment (Right ⌘ →, then W straight away) must wait for
    // the switcher rather than reach the frontmost app as ⌘W. So the tap counts the switching
    // shortcuts it has sent, and the main thread reports how many it had handled when the
    // switcher last closed: any still on their way mean a switcher is about to open.
    // Both guarded by `lock`.
    private var _switchesSent = 0
    private var _switchesClosed = 0

    /// Main thread: the switcher is closed (or never opened), having handled this many of the
    /// switching shortcuts sent through `onAction`.
    func switcherClosed(afterHandling handled: Int) {
        lock.lock(); _switchesClosed = max(_switchesClosed, min(handled, _switchesSent)); lock.unlock()
    }

    /// Tap thread: the trigger is up, so nothing is pending any more.
    private func forgetPendingSwitches() {
        lock.lock(); _switchesClosed = _switchesSent; lock.unlock()
    }

    /// Keys whose keyDown we swallowed; their keyUp must be swallowed too.
    private var swallowedKeys = Set<UInt16>()
    /// The Snap Assist offer (by its generation) in which an arrow key has been used. Return
    /// belongs to that offer and to no other: pressed without an arrow first, it is the app's.
    private var assistNavigated = -1
    /// Trigger held during the current app-switch gesture (released → commit the switch).
    private var switchTrigger: TriggerKey?
    /// The mouse button driving a trigger-held move/resize (left = move, right = resize).
    private var mouseButton: CGMouseButton?
    /// A trigger currently held with nothing else (cheat sheet).
    private var holdingAlone: TriggerKey?

    private func endHold(_ event: TriggerHold) {
        guard holdingAlone != nil else { return }
        holdingAlone = nil
        onTriggerHold?(event)
    }

    var isRunning: Bool { tap != nil }

    /// Creates the tap. Fails (returns false) if Accessibility permission isn't granted.
    func start() -> Bool {
        guard tap == nil else { return true }
        // Mouse buttons are watched too (never plain mouse movement), only to catch drags
        // that start with the mouse trigger held; every other click passes straight through.
        let mouseTypes: [CGEventType] = [.leftMouseDown, .leftMouseDragged, .leftMouseUp,
                                         .rightMouseDown, .rightMouseDragged, .rightMouseUp]
        let mask = mouseTypes.reduce((1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: CGEventMask(mask), callback: eventTapCallback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        self.tap = tap
        resetKeyState()   // no state survives from a previous run of the tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        self.source = source

        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [weak self] in
            guard let self else { return }
            self.runLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "Louver.EventTap"
        thread.qualityOfService = .userInteractive
        self.thread = thread
        thread.start()
        ready.wait()
        return true
    }

    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let runLoop, let source {
            CFRunLoopRemoveSource(runLoop, source, .commonModes)
            CFRunLoopStop(runLoop)
        }
        CFMachPortInvalidate(tap)
        self.tap = nil
        self.source = nil
        self.runLoop = nil
        self.thread = nil
    }

    /// Belt-and-braces check from a timer in case a tapDisabled event was missed.
    func ensureEnabled() {
        guard let tap, !CGEvent.tapIsEnabled(tap: tap) else { return }
        // Key-ups may have been missed while it was off: start from a clean slate on the
        // next event, so a key never counts as still held.
        lock.lock(); _needsReset = true; lock.unlock()
        CGEvent.tapEnable(tap: tap, enable: true)
    }
    private var _needsReset = false

    // MARK: - Event handling (tap thread)

    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        lock.lock(); let needsReset = _needsReset; _needsReset = false; lock.unlock()
        if needsReset { resetKeyState() }
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // While disabled we may have missed key-ups (e.g. Secure Input came on). Forget any
            // held/swallowed state so normal typing can never get stuck behind stale state.
            resetKeyState()
            // The system disables taps that are too slow or when secure input toggles. Turn it right back on.
            Log.keys.notice("Shortcut listener was paused by macOS (\(type == .tapDisabledByTimeout ? "timeout" : "user input", privacy: .public)); re-enabled")
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        case .flagsChanged:
            handleFlagsChanged(event)
            return Unmanaged.passUnretained(event)
        case .keyDown:
            return handleKeyDown(event)
        case .keyUp:
            return handleKeyUp(event)
        case .leftMouseDown, .rightMouseDown:
            endHold(.interrupted)
            return handleMouseDown(type == .leftMouseDown ? .left : .right, event)
        case .leftMouseDragged, .rightMouseDragged:
            guard let button = mouseButton, button == (type == .leftMouseDragged ? .left : .right) else { return Unmanaged.passUnretained(event) }
            onMouseDrag?(.moved(event.location))
            return nil
        case .leftMouseUp, .rightMouseUp:
            guard let button = mouseButton, button == (type == .leftMouseUp ? .left : .right) else { return Unmanaged.passUnretained(event) }
            mouseButton = nil
            onMouseDrag?(.ended)
            return nil
        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func handleFlagsChanged(_ event: CGEvent) {
        // While Caps Lock is a trigger key it arrives as F18, never as itself. If it does, the
        // remap has gone (a keyboard reconnected): ask for it back, once Caps Lock is off again
        // so the Mac isn't left typing capitals with no key to stop it.
        if config.capsLockEnabled, event.getIntegerValueField(.keyboardEventKeycode) == 0x39,
           !event.flags.contains(.maskAlphaShift) {
            onCapsLockLost?()
        }
        let raw = event.flags.rawValue
        let was = lastFlags
        lastFlags = raw
        let masks: [(UInt64, TriggerKey)] = [
            (DeviceModifier.rightCommand, .rightCommand), (DeviceModifier.leftCommand, .leftCommand),
            (DeviceModifier.rightOption, .rightOption), (DeviceModifier.leftOption, .leftOption),
        ]
        for (mask, trigger) in masks where was & mask != 0 && raw & mask == 0 { triggerReleased(trigger) }

        // Cheat sheet: a trigger pressed with nothing else held starts a "hold"; any other
        // modifier change ends it.
        if let held = holdingAlone {
            let stillOnly = isOnlyHeld(held, flags: event.flags)
            if !stillOnly {
                let mask = masks.first { $0.1 == held }?.0 ?? 0
                endHold(raw & mask == 0 ? .released : .interrupted)
            }
        } else if let pressed = masks.first(where: { was & $0.0 == 0 && raw & $0.0 != 0 })?.1,
                  !capsDown, !config.recording, isOnlyHeld(pressed, flags: event.flags) {
            holdingAlone = pressed
            onTriggerHold?(.pressed(pressed))
        }
    }

    private func triggerReleased(_ trigger: TriggerKey) {
        guard switchTrigger == trigger else { return }
        switchTrigger = nil
        forgetPendingSwitches()
        onTriggerReleased?(trigger)
    }

    private func handleKeyDown(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        lock.lock()
        let cfg = _config
        let switcherOpening = _switchesSent > _switchesClosed
        lock.unlock()
        let modifierBits = DeviceModifier.rightCommand | DeviceModifier.leftCommand | DeviceModifier.rightOption | DeviceModifier.leftOption
        if lastFlags & modifierBits != event.flags.rawValue & modifierBits { lastFlags = event.flags.rawValue }

        // Caps Lock arrives as F18 once remapped; treat it as a held modifier and hide it from apps.
        if keyCode == KeyCode.f18 && cfg.capsLockEnabled {
            if !capsDown && event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                endHold(.interrupted)   // Caps joining another trigger ends that hold
                let flags = event.flags
                if !cfg.recording && !flags.contains(.maskCommand) && !flags.contains(.maskAlternate)
                    && !flags.contains(.maskShift) && !flags.contains(.maskControl) {
                    holdingAlone = .capsLock
                    onTriggerHold?(.pressed(.capsLock))
                }
            }
            capsDown = true
            return nil
        }
        endHold(.interrupted)   // any real key press ends a cheat-sheet hold

        let candidates = activeCandidates(for: event, keyCode: keyCode, capsLockEnabled: cfg.capsLockEnabled)

        if cfg.recording {
            let recorded = candidates.first.map { RecordedKey(keyCode: keyCode, trigger: $0.trigger, extras: $0.extras) }
                ?? RecordedKey(keyCode: keyCode, trigger: nil, extras: Self.extras(from: event.flags))
            swallowedKeys.insert(keyCode)
            // Plain Escape cancels recording.
            let cancelled = keyCode == KeyCode.escape && recorded.trigger == nil
            onRecorded?(cancelled ? nil : recorded)
            return nil
        }

        guard !cfg.paused else { return Unmanaged.passUnretained(event) }

        // While the switcher HUD is open (or about to open) and its trigger is still held, the
        // keyboard belongs to it: arrows, Esc, Return and typing (Right ⌘ Q quits the *selected*
        // app, letters search). Only the trigger itself, alone or with Shift, counts as held,
        // so Left ⌘ Q, Right ⌘ ⌃ Q and plain typing are never taken. The switching shortcuts
        // keep their own path below, whatever keys they're bound to.
        if cfg.switcherActive || switcherOpening, let trigger = switchTrigger ?? cfg.switcherTrigger,
           let held = candidates.first(where: { $0.trigger == trigger && $0.extras.subtracting(.shift).isEmpty }),
           !(cfg.switchingEnabled && cfg.bindings[held]?.group == .switching),
           let key = SwitcherKey.from(keyCode: keyCode, shift: held.extras.contains(.shift)) {
            swallowedKeys.insert(keyCode)   // its key-up is swallowed too
            if key.repeats || event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { onSwitcherKey?(key) }
            return nil
        }

        // Snap Assist is showing. Esc on its own skips it, and a number picks one of the windows
        // it offers: by itself once the cards are on screen, or with the snapping trigger (often
        // still held from the snap), which also works a moment before they appear. The arrow
        // keys by themselves move a highlight across the cards, and after one of them Return
        // picks the highlighted card. Nothing else is taken: Return before any arrow, a digit past the last window, a digit that is someone's own shortcut, a
        // digit with ⌘, ⌃ or ⇧, and Esc with any modifier all carry on as usual.
        if cfg.assistCount > 0 || cfg.assistPending {
            let flags = event.flags
            let bare = !flags.contains(.maskCommand) && !flags.contains(.maskAlternate)
                && !flags.contains(.maskShift) && !flags.contains(.maskControl) && !capsDown
            var assistKey: AssistKey?
            if keyCode == KeyCode.escape && bare && cfg.assistCount > 0 {
                assistKey = .cancel   // only once there's a panel to skip
            } else if bare, cfg.assistCount > 0, let digit = AssistKey.digit(for: keyCode), digit <= cfg.assistCount {
                assistKey = .pick(digit)   // only once its number is on screen to be read
            } else if bare, cfg.assistCount > 0, let step = AssistKey.arrow(for: keyCode) {
                assistNavigated = cfg.assistGeneration
                assistKey = .move(step.dx, step.dy)
            } else if bare, cfg.assistCount > 0, keyCode == KeyCode.returnKey || keyCode == KeyCode.keypadEnter,
                      assistNavigated == cfg.assistGeneration {
                assistKey = .confirm   // only once an arrow has put a highlight on a card
            } else if let digit = AssistKey.digit(for: keyCode), cfg.assistPending || digit <= cfg.assistCount, let trigger = cfg.assistTrigger,
                      let held = candidates.first(where: { $0.trigger == trigger && $0.extras.isEmpty }), cfg.bindings[held] == nil {
                assistKey = .pick(digit)
            }
            if let assistKey {
                swallowedKeys.insert(keyCode)   // its key-up is swallowed too
                // A held arrow keeps moving the highlight; nothing else repeats.
                var repeats = false
                if case .move = assistKey { repeats = true }
                if repeats || event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { onAssistKey?(assistKey) }
                return nil
            }
        }

        for candidate in candidates {
            guard let action = cfg.bindings[candidate] else { continue }
            switch action.group {
            case .switching where !cfg.switchingEnabled: continue
            case .snapping where !cfg.snappingEnabled || cfg.frontmostExcluded: continue
            default: break
            }
            // A key that was already down when the trigger was pressed is the app's: it had
            // the press, so it keeps the repeats and gets the release. Taking a repeat here
            // would swallow the key-up too and leave the key stuck down in a game or a
            // remote-desktop window.
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0, !swallowedKeys.contains(keyCode) {
                return Unmanaged.passUnretained(event)
            }
            swallowedKeys.insert(keyCode)
            if action.group == .switching {
                switchTrigger = candidate.trigger
                lock.lock(); _switchesSent += 1; lock.unlock()
            }
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            onAction?(action, isRepeat)
            return nil   // consumed: the frontmost app never sees it
        }
        // A key whose press was Louver's keeps repeating after the trigger is let go (Right ⌥
        // released a moment before = or ⌫). Those repeats are Louver's too: passed on, they
        // would type into, or delete from, whatever app is in front.
        if event.getIntegerValueField(.keyboardEventAutorepeat) != 0, swallowedKeys.contains(keyCode) {
            return nil
        }
        // This key-down reaches the app, so its key-up must too (clears any stale entry).
        swallowedKeys.remove(keyCode)
        return Unmanaged.passUnretained(event)
    }

    /// Starts a move (left button) or resize (right button) when only the mouse trigger is held.
    /// The click is swallowed so the app underneath never sees it.
    private func handleMouseDown(_ button: CGMouseButton, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let cfg = config
        if mouseButton != nil {               // a stray second button during a gesture
            return Unmanaged.passUnretained(event)
        }
        guard !cfg.paused, !cfg.recording, let trigger = cfg.mouseTrigger,
              trigger != .capsLock || cfg.capsLockEnabled,
              isOnlyHeld(trigger, flags: event.flags),
              !(cfg.assistArea?.contains(event.location) ?? false),
              cfg.usableAreas.isEmpty || cfg.usableAreas.contains(where: { $0.contains(event.location) }),
              Self.isMovableWindow(at: event.location, excluding: cfg.excludedPIDs) else { return Unmanaged.passUnretained(event) }
        mouseButton = button
        onMouseDrag?(.began(button == .left ? .move : .resize, event.location))
        return nil
    }

    /// Whether the front-most thing under the cursor is an ordinary app window. Clicks on the
    /// Dock, the menu bar, the desktop, panels or ignored apps go through untouched, so
    /// Option-click keeps working there. One window-list query, only for trigger-held clicks.
    static func isMovableWindow(at point: CGPoint, excluding excluded: Set<pid_t>) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        // The Dock keeps a transparent window over each whole display (for Mission Control);
        // overlays like that sit above everything, so whole-display overlays are looked through.
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        CGGetActiveDisplayList(16, &ids, &count)
        let displays = ids.prefix(Int(count)).map(CGDisplayBounds)
        for info in list {   // front to back
            guard (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let b = info[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let rect = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            guard rect.contains(point) else { continue }
            let layer = info[kCGWindowLayer as String] as? Int ?? 0
            if layer != 0 && displays.contains(where: { $0 == rect }) { continue }
            // Louver's own overlays (cheat sheet, notices) are fading out; look through them.
            if (info[kCGWindowOwnerPID as String] as? pid_t) == ownPID { continue }
            guard layer == 0, let pid = info[kCGWindowOwnerPID as String] as? pid_t else { return false }
            return pid != ownPID && !excluded.contains(pid)
        }
        return false
    }

    /// True when `trigger` is down and no other modifier is.
    private func isOnlyHeld(_ trigger: TriggerKey, flags: CGEventFlags) -> Bool {
        // Which side's key it is: the event says so itself when it can (a click carries the
        // same left/right bits a key event does). That still works while a password field is
        // hiding the keyboard from Louver, when the last key event seen is out of date.
        let sides = DeviceModifier.leftCommand | DeviceModifier.rightCommand | DeviceModifier.leftOption | DeviceModifier.rightOption
        let raw = flags.rawValue & sides != 0 ? flags.rawValue : lastFlags
        if flags.contains(.maskShift) || flags.contains(.maskControl) { return false }
        let cmd = flags.contains(.maskCommand), opt = flags.contains(.maskAlternate)
        let rCmd = raw & DeviceModifier.rightCommand != 0, lCmd = raw & DeviceModifier.leftCommand != 0
        let rOpt = raw & DeviceModifier.rightOption != 0, lOpt = raw & DeviceModifier.leftOption != 0
        switch trigger {
        case .rightOption: return opt && !cmd && rOpt && !lOpt
        case .leftOption: return opt && !cmd && lOpt && !rOpt
        case .rightCommand: return cmd && !opt && rCmd && !lCmd
        case .leftCommand: return cmd && !opt && lCmd && !rCmd
        case .capsLock: return capsDown && !cmd && !opt
        }
    }

    private func resetKeyState() {
        if mouseButton != nil { mouseButton = nil; onMouseDrag?(.ended) }
        endHold(.interrupted)
        capsDown = false
        swallowedKeys.removeAll()
        switchTrigger = nil
        forgetPendingSwitches()
        lastFlags = 0   // re-learned from the next modifier event
    }

    private func handleKeyUp(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        if keyCode == KeyCode.f18 {
            capsDown = false
            if holdingAlone == .capsLock { endHold(.released) }
        }
        if keyCode == KeyCode.f18 && config.capsLockEnabled {
            triggerReleased(.capsLock)
            return nil
        }
        if swallowedKeys.remove(keyCode) != nil { return nil }
        return Unmanaged.passUnretained(event)
    }

    /// Every (trigger, extras, key) combination the current event could represent.
    ///
    /// The device-independent flags (.maskCommand, .maskAlternate) say *a* Command/Option key
    /// is down; the device-dependent bits say *which one*. A shortcut only matches when:
    ///   • its side's bit is set and the other side's bit is NOT — so with the default
    ///     right-side bindings, Left ⌘C / Left ⌥← are never intercepted (and vice versa
    ///     for anyone who moves their shortcuts to the left keys), and
    ///   • no other Command/Option is held, and Shift/Control exactly match the binding's
    ///     extras — so Right ⌘⌥← (e.g. switch tabs) still reaches the app.
    /// Arrow and function keys also carry .maskNumericPad / .maskSecondaryFn; those are ignored.
    private func activeCandidates(for event: CGEvent, keyCode: UInt16, capsLockEnabled: Bool) -> [KeyBinding] {
        let flags = event.flags
        let raw = flags.rawValue
        let hasCmd = flags.contains(.maskCommand), hasOpt = flags.contains(.maskAlternate)
        let extras = Self.extras(from: flags)
        var result: [KeyBinding] = []

        let rCmd = raw & DeviceModifier.rightCommand != 0, lCmd = raw & DeviceModifier.leftCommand != 0
        let rOpt = raw & DeviceModifier.rightOption != 0, lOpt = raw & DeviceModifier.leftOption != 0
        if hasCmd && !hasOpt && rCmd != lCmd {
            result.append(KeyBinding(trigger: rCmd ? .rightCommand : .leftCommand, keyCode: keyCode, extras: extras))
        }
        if hasOpt && !hasCmd && rOpt != lOpt {
            result.append(KeyBinding(trigger: rOpt ? .rightOption : .leftOption, keyCode: keyCode, extras: extras))
        }
        if capsLockEnabled && capsDown && !hasCmd && !hasOpt {
            result.append(KeyBinding(trigger: .capsLock, keyCode: keyCode, extras: extras))
        }
        return result
    }

    private static func extras(from flags: CGEventFlags) -> ExtraModifiers {
        var extras: ExtraModifiers = []
        if flags.contains(.maskShift) { extras.insert(.shift) }
        if flags.contains(.maskControl) { extras.insert(.control) }
        return extras
    }
}

/// C-compatible trampoline: recovers the engine from `userInfo` and forwards the event.
/// Returning nil swallows the event; returning it unchanged passes it through untouched.
private func eventTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                              userInfo: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let engine = Unmanaged<EventTapEngine>.fromOpaque(userInfo).takeUnretainedValue()
    return engine.handle(type: type, event: event)
}
