import AppKit
import Combine

/// Main-thread façade over EventTapEngine: keeps the tap's config snapshot in sync with
/// settings, routes matched shortcuts to handlers, and drives the shortcut recorder.
@MainActor
final class HotkeyManager: ObservableObject {
    static let shared = HotkeyManager()

    var actionHandler: ((WindowAction, Bool) -> Void)?
    var triggerReleasedHandler: ((TriggerKey) -> Void)?
    var switcherKeyHandler: ((SwitcherKey) -> Void)?
    var mouseDragHandler: ((MouseDrag) -> Void)?
    var triggerHoldHandler: ((TriggerHold) -> Void)?
    var assistKeyHandler: ((AssistKey) -> Void)?
    var capsLockLostHandler: (() -> Void)?

    @Published private(set) var isRunning = false
    @Published private(set) var isRecording = false

    private let engine = EventTapEngine()
    private var settingsObserver: AnyCancellable?
    private var activationObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var watchdog: Timer?
    private var recordingHandler: ((RecordedKey?) -> Void)?
    private var switcherActive = false
    /// How many windows Snap Assist is offering right now (0 = it isn't showing).
    private var assistCount = 0
    private var assistArea: CGRect?
    private var assistPending = false
    private var assistGeneration = 0
    /// Switching shortcuts received from the tap so far (see EventTapEngine.switcherClosed).
    private var switchesHandled = 0

    private init() {
        let repeats = RepeatGate()
        engine.onAction = { action, isRepeat in
            // Holding Larger or Smaller repeats faster than a heavy window can resize. Skip a
            // repeat while the previous one is still waiting, or the window keeps resizing
            // for seconds after the key is let go. (App switching counts every press, so its
            // repeats always go through.)
            let gated = isRepeat && action.group != .switching
            if gated && !repeats.enter() { return }
            DispatchQueue.main.async {
                let manager = HotkeyManager.shared
                if action.group == .switching { manager.switchesHandled += 1 }
                manager.actionHandler?(action, isRepeat)
                if gated { repeats.leave() }
            }
        }
        engine.onTriggerReleased = { trigger in
            DispatchQueue.main.async { HotkeyManager.shared.triggerReleasedHandler?(trigger) }
        }
        engine.onSwitcherKey = { key in
            DispatchQueue.main.async { HotkeyManager.shared.switcherKeyHandler?(key) }
        }
        engine.onTriggerHold = { hold in
            DispatchQueue.main.async { HotkeyManager.shared.triggerHoldHandler?(hold) }
        }
        engine.onAssistKey = { key in
            DispatchQueue.main.async { HotkeyManager.shared.assistKeyHandler?(key) }
        }
        engine.onCapsLockLost = {
            DispatchQueue.main.async { HotkeyManager.shared.capsLockLostHandler?() }
        }
        engine.onMouseDrag = { drag in
            DispatchQueue.main.async { HotkeyManager.shared.mouseDragHandler?(drag) }
        }
        engine.onRecorded = { key in
            DispatchQueue.main.async { HotkeyManager.shared.finishRecording(key) }
        }
    }

    /// Starts the tap. Returns false if Accessibility permission is missing.
    @discardableResult
    func start(settings: AppSettings) -> Bool {
        if settingsObserver == nil {
            // objectWillChange fires *before* the new value is stored, so read it on the next turn.
            settingsObserver = settings.objectWillChange.sink { [weak self] _ in
                DispatchQueue.main.async { self?.pushConfig(settings) }
            }
            activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.pushConfig(settings) }
            }
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.pushConfig(settings) }
            }
        }
        pushConfig(settings)
        isRunning = engine.start()
        if isRunning && watchdog == nil {
            watchdog = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                self?.engine.ensureEnabled()
            }
        }
        return isRunning
    }

    /// Whether a trigger key is held right now (tracked by the event tap).
    func isTriggerHeld(_ trigger: TriggerKey) -> Bool { engine.isHeld(trigger) }

    func stop() {
        engine.stop()
        watchdog?.invalidate()
        watchdog = nil
        isRunning = false
    }

    private func pushConfig(_ settings: AppSettings) {
        var bindings: [KeyBinding: WindowAction] = [:]
        // Iterate in declaration order so duplicate bindings resolve deterministically.
        for action in WindowAction.allCases {
            if let b = settings.binding(for: action), bindings[b] == nil { bindings[b] = action }
        }
        engine.config = HotkeyConfig(
            bindings: bindings,
            paused: settings.isPaused,
            snappingEnabled: settings.keyboardSnappingEnabled,
            switchingEnabled: settings.appSwitchingEnabled,
            capsLockEnabled: settings.capsLockRemapEnabled,
            frontmostExcluded: settings.isExcluded(bundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier),
            recording: isRecording,
            switcherActive: switcherActive,
            switcherTrigger: settings.binding(for: .nextApp)?.trigger ?? settings.binding(for: .previousApp)?.trigger,
            mouseTrigger: settings.mouseMoveEnabled ? settings.mouseTrigger : nil,
            excludedPIDs: Set(NSWorkspace.shared.runningApplications
                .filter { settings.isExcluded(bundleID: $0.bundleIdentifier) }.map(\.processIdentifier)),
            usableAreas: NSScreen.screens.map(ScreenGeometry.axVisibleFrame(of:)),
            assistCount: assistCount,
            assistTrigger: settings.mouseTrigger,
            assistArea: assistArea,
            assistPending: assistPending,
            assistGeneration: assistGeneration)
    }

    /// Tells the tap how many windows Snap Assist is offering (0 once it has gone), so that Esc
    /// and the snapping trigger with a digit go to it for exactly as long as it's on screen.
    /// `area` is where its panel is (AX coordinates), nil once it has gone: clicks there go to
    /// the panel even while the trigger is held.
    /// `pending` is the moment between a snap and the panel appearing (see HotkeyConfig).
    func setAssist(count: Int, area: CGRect?, pending: Bool = false) {
        guard count != assistCount || area != assistArea || pending != assistPending else { return }
        if count > 0 && assistCount == 0 { assistGeneration += 1 }   // a new offer
        assistCount = count
        assistArea = area
        assistPending = pending
        var cfg = engine.config
        cfg.assistCount = count
        cfg.assistArea = area
        cfg.assistPending = pending
        cfg.assistGeneration = assistGeneration
        engine.config = cfg
    }

    /// Tells the tap whether the switcher HUD is open, so that the keyboard goes to it while its
    /// trigger is held. Call with false whenever a switching shortcut didn't open the switcher
    /// too: the tap holds typed keys back for a switcher it believes is about to open.
    func setSwitcherActive(_ active: Bool) {
        if !active { engine.switcherClosed(afterHandling: switchesHandled) }
        guard active != switcherActive else { return }
        switcherActive = active
        var cfg = engine.config
        cfg.switcherActive = active
        engine.config = cfg
    }

    // MARK: Recording

    /// Captures the next key press system-wide (via the tap, so right-side modifiers and
    /// Caps Lock are recognised) and hands it to `handler`. nil means cancelled.
    func beginRecording(_ handler: @escaping (RecordedKey?) -> Void) {
        recordingHandler?(nil)
        recordingHandler = handler
        isRecording = true
        var cfg = engine.config
        cfg.recording = true
        engine.config = cfg
    }

    func cancelRecording() { finishRecording(nil) }

    private func finishRecording(_ key: RecordedKey?) {
        guard isRecording else { return }
        isRecording = false
        var cfg = engine.config
        cfg.recording = false
        engine.config = cfg
        let handler = recordingHandler
        recordingHandler = nil
        handler?(key)
    }
}

/// Lets one key-repeat through at a time (written on the tap thread, cleared on the main thread).
private final class RepeatGate: @unchecked Sendable {
    private let lock = NSLock()
    private var busy = false

    /// False if a repeat is already on its way.
    func enter() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if busy { return false }
        busy = true
        return true
    }

    func leave() {
        lock.lock(); busy = false; lock.unlock()
    }
}
