import AppKit
import ApplicationServices
import Combine

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    // NSApplication.delegate is weak, so keep the delegate alive ourselves.
    private static var instance: AppDelegate?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        instance = delegate
        app.delegate = delegate
        app.run()
    }

    private let settings = AppSettings.shared
    private let permissions = PermissionsManager()
    private let hotkeys = HotkeyManager.shared
    private let capsLock = CapsLockRemapper()
    private lazy var windowManager = WindowManager(settings: settings)
    private lazy var appSwitcher = AppSwitcher(settings: settings)
    private lazy var dragSnap = DragSnapController(settings: settings, windowManager: windowManager)
    private lazy var dimmer = FocusDimmer(settings: settings)
    private lazy var mouseMover = MouseMover(settings: settings)
    private lazy var cheatSheet = CheatSheetController(settings: settings)
    private lazy var snapAssist = SnapAssistController(settings: settings, windowManager: windowManager)
    private lazy var onboarding = OnboardingWindowController(permissions: permissions)
    private lazy var settingsWindow = SettingsWindowController(settings: settings, permissions: permissions,
                                                               conflicts: conflicts, secureInput: secureInput)
    private let conflicts = ConflictDetector()
    private let secureInput = SecureInputMonitor()
    private var statusMenu: StatusMenuController?
    private let mainMenu = MainMenu()
    private var observers = Set<AnyCancellable>()
    private var servicesRunning = false
    private var retryPending = false

    /// Another running copy of Louver that started before this one, if any.
    private static func earlierCopy() -> NSRunningApplication? {
        guard let bundleID = Bundle.main.bundleIdentifier else { return nil }
        let me = NSRunningApplication.current
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first { other in
            guard other.processIdentifier != me.processIdentifier, !other.isTerminated else { return false }
            // Two started together: only the later one leaves, never both.
            if let theirs = other.launchDate, let mine = me.launchDate, theirs != mine { return theirs < mine }
            return other.processIdentifier < me.processIdentifier
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if DebugSnapshots.runIfRequested(settings: settings, permissions: permissions) { return }
        if DebugSnapshots.showDemoIfRequested(permissions: permissions) { return }
        if ProcessInfo.processInfo.environment["LOUVER_DEMO_SETTINGS"] != nil {
            // Debug only: Settings by itself, to check its size and position. Prints its frame.
            settingsWindow.show()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                for w in NSApp.windows where w.isVisible { print("SETTINGS_FRAME \(w.frame) screen \(w.screen?.visibleFrame ?? .zero)") }
                fflush(stdout)
                NSApp.terminate(nil)
            }
            return
        }
        if ProcessInfo.processInfo.environment["LOUVER_OPEN_SETTINGS"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.settingsWindow.show() }
        }
        #endif
        // One Louver at a time. A second copy (a newer download opened while the one in
        // Applications runs from login) would mean two menu bar icons and every shortcut
        // acting twice. The copy that started first stays; this one steps aside.
        if let earlier = Self.earlierCopy() {
            stepAside(for: earlier)
            return
        }
        // A Dock icon too, if wanted (Info.plist starts Louver as a menu bar app, so turning it
        // off never flashes an icon in the Dock at launch).
        applyDockPolicy()
        settings.$showInDock.dropFirst().removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.applyDockPolicy() } }
            .store(in: &observers)
        // Dim Other Windows runs only while Louver is running and not paused.
        settings.$isPaused.dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateDimmer(); self?.snapAssist.dismiss() } }
            .store(in: &observers)
        // Standard shortcuts (⌘V, ⌘W, ⌘Q, ⌘,) are menu items.
        mainMenu.openSettings = { [weak self] in self?.settingsWindow.show() }
        mainMenu.showWelcome = { [weak self] in self?.onboarding.show() }
        AppInfo.aboutHandler = { [weak self] in self?.settingsWindow.show(tab: .about) }
        AppInfo.welcomeTourHandler = { [weak self] in self?.onboarding.show(fromStart: true) }
        mainMenu.install()
        // Opened from the disk image: move to Applications first, and reopen from there.
        if MoveToApplications.offerIfNeeded() { return }
        restoreCapsLockOnSignals()
        UpdateChecker.shared.start()
        UpdateChecker.shared.announceIfUpdated()

        // Cap every Accessibility request (system-wide default). Long enough for a busy app —
        // e.g. an Electron app mid-render — to answer; short enough that a hung app can't stall Louver.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1.5)

        capsLock.recoverIfNeeded()
        // Caps Lock is only remapped while Louver is actually listening (running, not paused), so it never ends up as a dead key.
        settings.$capsLockRemapEnabled.combineLatest(settings.$isPaused).dropFirst()
            .sink { [weak self] _, _ in DispatchQueue.main.async { self?.updateCapsLock() } }
            .store(in: &observers)
        // Remember the last app in front that isn't Louver (see AXWindow.focused).
        AXWindow.lastExternalPID = NSWorkspace.shared.frontmostApplication.flatMap {
            $0.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : $0.processIdentifier
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            MainActor.assumeIsolated { AXWindow.lastExternalPID = app.processIdentifier }
            // Remember the window you've come to, once the app has settled on it.
            let pid = app.processIdentifier
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self, self.servicesRunning else { return }
                self.windowManager.noteFocused(AXWindow.focusedWindow(of: pid))
            }
        }
        // …and the window you've just left, which may be a different one of the same app.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated {
                guard let self, self.servicesRunning else { return }
                self.windowManager.noteFocused(AXWindow.focusedWindow(of: app.processIdentifier))
            }
        }
        // The Caps Lock remap is machine-wide: give the key back while another user has the
        // screen (fast user switching), and take it again on return.
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sessionActive = false; self?.updateCapsLock() }
        }
        workspace.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sessionActive = true; self?.updateCapsLock() }
        }
        // A keyboard that reconnects can come back without the remap: the tap notices the
        // real Caps Lock key and asks for it again.
        hotkeys.capsLockLostHandler = { [weak self] in
            guard let self, self.capsLockShouldBeOn else { return }
            self.capsLock.reapply()
        }
        // Keyboard mappings can be reset across sleep; put Caps Lock → F18 back on wake.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.capsLockShouldBeOn else { return }
                self.capsLock.reapply()
            }
        }

        let menu = StatusMenuController(settings: settings, permissions: permissions, conflicts: conflicts, secureInput: secureInput)
        menu.performAction = { [weak self] action in
            guard let self, self.servicesRunning else { NSSound.beep(); return }
            // A place picked in the panel is the same decision as its shortcut: Snap Assist
            // offers the free side afterwards, exactly as it would after the key press.
            self.perform(action, isRepeat: false, assist: true)
        }
        menu.showOnboarding = { [weak self] in self?.onboarding.show() }
        menu.showWelcomeTour = { [weak self] in self?.onboarding.show(fromStart: true) }
        menu.openSettings = { [weak self] in self?.settingsWindow.show() }
        onboarding.conflicts = conflicts
        statusMenu = menu

        hotkeys.actionHandler = { [weak self] action, isRepeat in self?.perform(action, isRepeat: isRepeat, assist: true) }
        // Snap a window to one side and the free side offers your other windows.
        windowManager.onSnap = { [weak self] event in self?.snapAssist.offer(after: event) }
        hotkeys.assistKeyHandler = { [weak self] key in self?.snapAssist.handle(key) }
        snapAssist.isActive = { [weak self] in
            guard let self else { return false }
            // Not during the welcome tour: picking a window would take you out of it.
            return self.servicesRunning && !self.settings.isPaused && !self.onboarding.isOpen
        }
        hotkeys.triggerReleasedHandler = { [weak self] _ in self?.appSwitcher.triggerReleased() }
        hotkeys.switcherKeyHandler = { [weak self] key in self?.appSwitcher.handle(key) }
        mouseMover.dragSnap = dragSnap
        hotkeys.mouseDragHandler = { [weak self] drag in
            // Whatever Snap Assist was offering no longer matches the screen.
            if case .began = drag { self?.snapAssist.dismiss() }
            self?.mouseMover.handle(drag)
        }
        hotkeys.triggerHoldHandler = { [weak self] hold in self?.cheatSheet.handle(hold) }
        cheatSheet.isActive = { [weak self] in
            guard let self else { return false }
            // Not over Snap Assist: holding the trigger there is how a window is picked by number.
            return self.servicesRunning && !self.settings.isPaused && !self.snapAssist.isOffering
        }

        permissions.onChange = { [weak self] _ in self?.refreshServices() }
        refreshServices()
        if !permissions.isTrusted {
            onboarding.show()
        }
        // Links that launched Louver (a Raycast or Shortcuts command while it wasn't running)
        // arrived before any of this was ready: run them now.
        launched = true
        if !pendingURLs.isEmpty {
            let urls = pendingURLs
            pendingURLs = []
            DispatchQueue.main.async { [weak self] in self?.application(NSApp, open: urls) }
        }
    }

    private var launched = false
    private var pendingURLs: [URL] = []
    /// Set while this copy is handing over to one that was already running.
    private var steppingAsideFor: URL?

    /// Hands over to the copy that is already running, then quits. Whatever launched this copy
    /// isn't lost: a link (a Raycast or Shortcuts command) is passed on, and a
    /// plain double-click opens the running copy's window, so something visibly happens.
    private func stepAside(for earlier: NSRunningApplication) {
        guard let running = earlier.bundleURL else { exit(0) }
        steppingAsideFor = running
        let urls = pendingURLs
        pendingURLs = []
        let configuration = NSWorkspace.OpenConfiguration()
        if urls.isEmpty {
            NSWorkspace.shared.openApplication(at: running, configuration: configuration) { _, _ in }
        } else {
            NSWorkspace.shared.open(urls, withApplicationAt: running, configuration: configuration) { _, _ in }
        }
        // A link can arrive a moment after launch: stay just long enough to pass it on.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { exit(0) }
    }

    /// Services run whenever Louver has Accessibility access.
    private func refreshServices() {
        if permissions.isTrusted {
            startServices()
        } else {
            stopServices()
        }
        updateCapsLock()
    }


    /// False while another user has the screen (fast user switching).
    private var sessionActive = true

    private var capsLockShouldBeOn: Bool {
        settings.capsLockRemapEnabled && servicesRunning && !settings.isPaused && sessionActive
    }

    private func updateCapsLock() {
        capsLock.setEnabled(capsLockShouldBeOn)
    }

    /// Clicking the Dock icon, or launching the app again from Finder or Spotlight, opens Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        permissions.isTrusted ? settingsWindow.show() : onboarding.show()
        return false
    }

    /// louver:// links (Raycast, Shortcuts, scripts).
    func application(_ application: NSApplication, open urls: [URL]) {
        if let running = steppingAsideFor {
            // This copy is leaving: the link belongs to the Louver that is staying.
            NSWorkspace.shared.open(urls, withApplicationAt: running, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
            return
        }
        guard launched else { pendingURLs += urls; return }
        for url in urls {
            #if DEBUG
            if handleDebugURL(url) { continue }
            #endif
            guard let route = URLRoute(url) else { NSSound.beep(); continue }
            switch route {
            case .perform(let action):
                guard servicesRunning, !settings.isPaused else { NSSound.beep(); continue }
                perform(action, isRepeat: false)
            case .pause: settings.isPaused = true
            case .resume: settings.isPaused = false
            case .toggle: settings.isPaused.toggle()
            case .settings: settingsWindow.show()
            }
        }
    }

    #if DEBUG
    /// Debug builds only, for testing without clicking through the UI (see the README).
    private func handleDebugURL(_ url: URL) -> Bool {
        guard url.scheme == "louver", url.host == "debug" else { return false }
        let key = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "key" }?.value
        Task { @MainActor in
                switch url.path {
                case "/settings": self.settingsWindow.show(tab: SettingsTab(rawValue: key ?? "") ?? .general)
                case "/about": AppInfo.showAbout()
                case "/dim": self.settings.dimInactiveWindows = key != "off"
                case "/panel": self.statusMenu?.openPanelForDebug()
                case "/dock": self.settings.showInDock = key != "off"
                case "/side": self.settings.normalShortcutSide = key == "right" ? .right : .left
                case "/welcome": self.onboarding.show(fromStart: true)
                // A snap as a key press would make it (Snap Assist included), and a pick from it.
                case "/snap": if let action = WindowAction(urlName: key ?? "") { self.perform(action, isRepeat: false, assist: true) }
                case "/assist":
                    switch key {
                    case "esc": self.snapAssist.handle(.cancel)
                    case "left": self.snapAssist.handle(.move(-1, 0))
                    case "right": self.snapAssist.handle(.move(1, 0))
                    case "up": self.snapAssist.handle(.move(0, -1))
                    case "down": self.snapAssist.handle(.move(0, 1))
                    case "return": self.snapAssist.handle(.confirm)
                    default: self.snapAssist.handle(.pick(Int(key ?? "") ?? 1))
                    }
                case "/assist-click": self.snapAssist.clickForDebug(Int(key ?? "") ?? 1)
                // A real key press, by itself, sent the way a keyboard sends it, so it goes
                // through the event tap: "1"…"9", "left", "right", "up", "down", "return".
                // Only while Snap Assist is showing, so it can never type into someone's app.
                case "/assist-key":
                    let codes: [String: CGKeyCode] = ["left": 0x7B, "right": 0x7C, "down": 0x7D, "up": 0x7E, "return": 0x24,
                                                      "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "5": 0x17]
                    guard self.snapAssist.isOffering, let code = codes[key ?? ""] else {
                        Log.app.error("Debug assist-key: Snap Assist isn't showing; nothing sent"); break
                    }
                    let source = CGEventSource(stateID: .hidSystemState)
                    for down in [true, false] {
                        guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { continue }
                        e.flags = []
                        e.post(tap: .cghidEventTap)
                    }
                    Log.app.notice("Debug assist-key: sent \(key ?? "", privacy: .public)")
                case "/cheatsheet": self.cheatSheet.handle(key == "off" ? .released : .pressed(TriggerKey(rawValue: key ?? "") ?? .rightOption))
                // A real Right ⌥ drag on a named app's front window: "move:Dictionary", "resize:Dictionary".
                case "/drag": self.debugDrag(key ?? "")
                // Puts a named app's window with the given size back at a position, without
                // needing it in front: "Brave Browser:1512x872:0:33".
                case "/place":
                    let parts = (key ?? "").split(separator: ":").map(String.init)
                    if parts.count == 4, let x = Double(parts[2]), let y = Double(parts[3]),
                       let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == parts[0] }) {
                        for window in AXWindow.windows(of: app.processIdentifier) {
                            guard let frame = window.frame, "\(Int(frame.width))x\(Int(frame.height))" == parts[1] else { continue }
                            _ = window.setPosition(CGPoint(x: x, y: y))
                            Log.app.notice("Debug place \(parts[0], privacy: .public): from \(String(describing: frame), privacy: .public)")
                            break
                        }
                    }
                default: break
                }
                Log.app.notice("Debug link \(url.path, privacy: .public)")
        }
        return true
    }

    /// Holds Right ⌥ and drags inside the front window of the named app, with real events, so
    /// the whole path is exercised: the listener, the window check and the mover. It does
    /// nothing unless that window is the top one under the point (so it can't move anything
    /// else), and it puts the pointer back afterwards. The result is logged.
    private func debugDrag(_ spec: String) {
        let parts = spec.split(separator: ":").map(String.init)
        guard parts.count >= 2 else { return }
        let resize = parts[0] == "resize", owner = parts[1]
        /// Optional: how long the key is held before the button goes down (long enough and
        /// the keyboard picture is up first), and how far to drag, in steps of 90 × 60 pt.
        let hold = parts.count > 2 ? Double(parts[2]) ?? 0.08 : 0.08
        let scale = parts.count > 3 ? CGFloat(Double(parts[3]) ?? 1) : 1
        /// Optional: "nokey" sends no key event at all (as when a password field hides the
        /// keyboard: only the button events say Right ⌥ is down); "edge" drags to the left
        /// edge of the screen, where Drag to Snap takes the window.
        let mode = parts.count > 4 ? parts[4] : ""
        func frontWindows() -> [(owner: String, layer: Int, rect: CGRect)] {
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            return list.compactMap { info in
                guard let b = info[kCGWindowBounds as String] as? [String: CGFloat] else { return nil }
                return (info[kCGWindowOwnerName as String] as? String ?? "?", info[kCGWindowLayer as String] as? Int ?? 0,
                        CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0))
            }
        }
        guard let target = frontWindows().first(where: { $0.owner == owner && $0.layer == 0 }) else {
            Log.app.error("Debug drag: no window of \(owner, privacy: .public)"); return
        }
        let start = CGPoint(x: target.rect.minX + target.rect.width * 0.3, y: target.rect.minY + target.rect.height * 0.3)
        guard let top = frontWindows().first(where: { $0.layer == 0 && $0.rect.contains(start) }), top.owner == owner else {
            Log.app.error("Debug drag: \(owner, privacy: .public) isn't on top at the test point"); return
        }
        let before = target.rect
        let home = CGEvent(source: nil)?.location ?? start
        let source = CGEventSource(stateID: .hidSystemState)
        let held = CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | 0x40 | 0x100)   // Right ⌥
        func key(down: Bool) {
            guard mode != "nokey" else { return }
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0x3D, keyDown: down) else { return }
            e.type = .flagsChanged
            e.flags = down ? held : CGEventFlags(rawValue: 0x100)
            e.post(tap: .cghidEventTap)
        }
        func mouse(_ type: CGEventType, _ point: CGPoint) {
            guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: resize ? .right : .left) else { return }
            e.flags = held
            e.post(tap: .cghidEventTap)
        }
        let down: CGEventType = resize ? .rightMouseDown : .leftMouseDown
        let dragged: CGEventType = resize ? .rightMouseDragged : .leftMouseDragged
        let up: CGEventType = resize ? .rightMouseUp : .leftMouseUp
        key(down: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.08, hold)) {
            // Checked again at the last moment: another window may have come forward meanwhile.
            guard let top = frontWindows().first(where: { $0.layer == 0 && $0.rect.contains(start) }), top.owner == owner else {
                key(down: false)
                Log.app.error("Debug drag: \(owner, privacy: .public) was covered before the drag began; nothing done"); return
            }
            mouse(down, start)
            for step in 1...6 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 * Double(step)) {
                    mouse(dragged, mode == "edge" ? CGPoint(x: start.x * (1 - CGFloat(step) / 6) + 1, y: start.y)
                                                  : CGPoint(x: start.x + CGFloat(step) * 15 * scale, y: start.y + CGFloat(step) * 10 * scale))
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) {
                mouse(up, mode == "edge" ? CGPoint(x: 1, y: start.y) : CGPoint(x: start.x + 90 * scale, y: start.y + 60 * scale))
                key(down: false)
                CGWarpMouseCursorPosition(home)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    let after = frontWindows().first(where: { $0.owner == owner && $0.layer == 0 })?.rect ?? .zero
                    Log.app.notice("Debug drag \(spec, privacy: .public): before \(String(describing: before), privacy: .public) after \(String(describing: after), privacy: .public)")
                }
            }
        }
    }
    #endif

    private var signalSources: [DispatchSourceSignal] = []

    /// `killall Louver`, an uninstaller or a logout ends the app with a signal, which skips
    /// applicationWillTerminate. Caps Lock would then stay remapped with nothing listening
    /// until the next launch or a restart, so undo it here too. (A crash can't be caught;
    /// the next launch recovers from that.)
    private func restoreCapsLockOnSignals() {
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)   // hand it to the dispatch source instead of the default action
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    self?.capsLock.disable()
                    self?.hotkeys.stop()
                    exit(0)
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        capsLock.disable()          // always give the user their Caps Lock back
        hotkeys.stop()
    }

    // MARK: Services

    private func startServices(retry: Int = 0) {
        // A fresh call waits for a pending retry; the retry itself (retry > 0) proceeds.
        guard !servicesRunning, retry > 0 || !retryPending else { return }
        // Right after permission is granted the tap can still fail for a moment. Keep retrying
        // (gently) for as long as access is granted, so shortcuts always come back.
        guard hotkeys.start(settings: settings) else {
            Log.app.error("Couldn't start the shortcut listener (attempt \(retry + 1)); trusted=\(AXIsProcessTrusted())")
            guard permissions.isTrusted, !retryPending else { return }
            retryPending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + (retry < 5 ? 1 : 3)) { [weak self] in
                self?.retryPending = false
                self?.startServices(retry: retry + 1)
            }
            return
        }
        Log.app.notice("Louver is running: shortcuts and drag to snap are on")
        secureInput.start()
        dragSnap.start()
        servicesRunning = true
        updateCapsLock()
        updateDimmer()
    }

    private func stopServices() {
        guard servicesRunning else { return }
        Log.app.notice("Louver stopped (no Accessibility access)")
        hotkeys.stop()
        secureInput.stop()
        dragSnap.stop()
        servicesRunning = false
        cheatSheet.dismiss()
        snapAssist.dismiss()
        updateCapsLock()
        updateDimmer()
    }

    private func updateDimmer() {
        dimmer.isAllowed = servicesRunning && !settings.isPaused
    }

    /// Shows or hides Louver's Dock icon.
    ///
    /// Going back to menu bar only, macOS deactivates Louver and hides its windows, so the
    /// Settings window you clicked the switch in used to vanish, come back, vanish and come
    /// back again (seen frame by frame: four flips in about 180 ms). Now, for the moment of
    /// the switch, the windows are marked as ones that don't hide and are held above other
    /// apps' windows, so they stay exactly where they are while Louver is briefly not the
    /// front app; then Louver takes the front again, once.
    private func applyDockPolicy() {
        let wanted: NSApplication.ActivationPolicy = settings.showInDock ? .regular : .accessory
        guard NSApp.activationPolicy() != wanted else { return }
        let visible = NSApp.windows.filter { $0.isVisible && $0.styleMask.contains(.titled) }
        guard wanted == .accessory, !visible.isEmpty else {
            NSApp.setActivationPolicy(wanted)
            return
        }
        let wasActive = NSApp.isActive
        let key = NSApp.keyWindow.flatMap { visible.contains($0) ? $0 : nil } ?? visible.first
        let couldHide = visible.map(\.canHide), levels = visible.map(\.level)
        visible.forEach { $0.canHide = false }
        // Held on top only if Louver is in front: a window sitting behind another app stays there.
        if wasActive { visible.forEach { $0.level = .floating } }
        NSApp.setActivationPolicy(.accessory)
        // Only if Louver was the app in front: changed from a script or a link while you're
        // in another app, it must not take the front from you.
        // Straight away, and once more a moment later in case the first ask came too early
        // to count (asking twice doesn't blink: the window is on top either way).
        if wasActive, let key {
            NSApp.activateCompat()
            key.makeKeyAndOrderFront(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            if wasActive, let key, !(NSApp.isActive && key.isKeyWindow) {
                NSApp.activateCompat()
                key.makeKeyAndOrderFront(nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                for (i, window) in visible.enumerated() {
                    window.canHide = couldHide[i]
                    window.level = levels[i]
                }
            }
        }
    }

    /// Right-click on the Dock icon.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        // The same order and symbols as the menu bar icon's right-click menu.
        let menu = NSMenu()
        func item(_ title: String, symbol: String, action: Selector) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(item)
            return item
        }
        _ = item(settings.isPaused ? "Resume Louver" : "Pause Louver", symbol: settings.isPaused ? "play.fill" : "pause.fill", action: #selector(dockTogglePause))
        item("Dim Other Windows", symbol: "circle.lefthalf.filled", action: #selector(dockToggleDim)).state = settings.dimInactiveWindows ? .on : .off
        menu.addItem(.separator())
        _ = item("Settings…", symbol: "gearshape", action: #selector(dockOpenSettings))
        return menu
    }

    @objc private func dockOpenSettings() { settingsWindow.show() }
    @objc private func dockToggleDim() { settings.dimInactiveWindows.toggle() }
    @objc private func dockTogglePause() { settings.isPaused.toggle() }

    // MARK: Actions

    /// Runs a shortcut's action: window actions on the front window, app switching in the switcher.
    /// `assist` is set when a person chose the place (a key press, a click in the panel): after
    /// a snap that leaves a side free, Snap Assist may offer the other windows for it. (Not
    /// for links, which scripts run unattended.)
    private func perform(_ action: WindowAction, isRepeat: Bool, assist: Bool = false) {
        if !isRepeat {
            // Whatever Snap Assist was offering, this is a new decision.
            snapAssist.dismiss()
            Log.keys.info("\(action.rawValue, privacy: .public) in \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?", privacy: .public)")
            NotificationCenter.default.post(name: .louverDidPerformAction, object: action.rawValue)
        }
        switch action.group {
        case .snapping:
            // Ignore key auto-repeat so holding the keys doesn't re-snap repeatedly
            // (except Larger/Smaller, which keep growing or shrinking while held).
            guard !isRepeat || action == .larger || action == .smaller else { return }
            // During the welcome tour its tasks are about its own window: if another app has
            // the focus (a click elsewhere), bring the tour back and move it.
            if onboarding.isOpen, NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                onboarding.bringForward()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    self?.windowManager.perform(action, isRepeat: false, assist: false)
                }
                return
            }
            // A number can follow a snap faster than the window lands: it's Snap Assist's from now.
            if assist && !isRepeat { snapAssist.expectOffer(after: action) }
            windowManager.perform(action, isRepeat: isRepeat, assist: assist)
        case .switching:
            // Key repeat is allowed here: holding Right ⌘ + → glides through the apps.
            appSwitcher.step(action == .nextApp ? 1 : -1)
        }
    }
}
