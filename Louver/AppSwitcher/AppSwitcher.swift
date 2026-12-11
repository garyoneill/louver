import AppKit
import ApplicationServices

/// Right ⌘ ← / → app and window switching.
///
/// Works like ⌘-Tab. A "session" starts on the first arrow press: the app list is
/// snapshotted so the order can't shift while the user taps through it. Each press only
/// moves the selection in the HUD (instant). Nothing is activated while the trigger key
/// (e.g. Right ⌘) is still held; the chosen app comes forward when it's released.
///
/// While the HUD is open, ↓ opens a row of the selected app's windows (release then raises
/// that one window), and typing narrows the apps and windows to what matches.

@MainActor
final class AppSwitcher {
    private let settings: AppSettings
    private let hud = AppSwitcherHUD()

    /// An app the HUD is showing: every app of the session while nothing is typed, otherwise
    /// the ones whose name, or one of whose window titles, matches.
    private struct Match {
        var item: SwitcherItem
        /// nil when only window titles matched. Then just those windows are listed, and the
        /// row opens by itself, because one of them is what was asked for.
        var nameScore: Int?
    }

    /// Every app of the session, in strip order.
    private var session: [SwitcherItem]?
    private var matches: [Match] = []
    /// The selected app, as an index into `matches`.
    private var index = 0
    private var query = ""
    /// Window lists, read over Accessibility at most once per app and session.
    private var windows: [pid_t: [SwitcherWindow]] = [:]
    /// How an app's windows are read (pid, app name). Replaceable, so the switcher's logic can
    /// be exercised without real windows. Called off the main thread too.
    var windowReader: @Sendable (pid_t, String) -> [SwitcherWindow] = { pid, name in
        AppSwitcher.readWindows(of: pid, appName: name)
    }
    /// true after ↓, false after ↑; nil leaves the row to open by itself for a title match.
    private var rowChoice: Bool?
    /// The selected window, as an index into `rowWindows`.
    private var windowIndex = 0
    /// The app that was frontmost when the session began.
    private var originPID: pid_t?
    private var sessionID = 0
    private var titlesRequested = false

    private var commitPending = false
    private var idleTimer: Timer?
    /// Activation is asynchronous, so remember what we just activated in case the next
    /// press arrives before NSWorkspace reports the new frontmost app.
    private var lastActivated: (pid: pid_t, at: Date)?
    /// Most-recently-used order, newest first.
    private var mru: [pid_t] = []
    private var activationObserver: NSObjectProtocol?
    private var terminationObserver: NSObjectProtocol?

    /// Safety net in case the trigger's key-up was missed (e.g. secure input swallowed it):
    /// after this long without a press, commit only if the trigger is physically up.
    private static let idleDelay: TimeInterval = 0.5

    init(settings: AppSettings) {
        self.settings = settings
        // A command key that is still waiting belongs to the app that was selected when it
        // was pressed: settle it before the pointer moves the selection.
        hud.onHover = { [weak self] i in self?.flushPendingCommand(); self?.select(i) }
        hud.onClick = { [weak self] i in
            guard let self else { return }
            self.flushPendingCommand()
            guard self.session != nil else { return }
            self.select(i)
            self.rowChoice = false   // a click on an app means the app, not a window in its row
            self.commitPending = true
            self.triggerReleased()
        }
        hud.onHoverWindow = { [weak self] i in self?.flushPendingCommand(); self?.selectWindow(i) }
        hud.onClickWindow = { [weak self] i in
            self?.flushPendingCommand()
            self?.selectWindow(i)
            self?.triggerReleased()
        }
        if let front = NSWorkspace.shared.frontmostApplication { mru = [front.processIdentifier] }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.activationPolicy == .regular else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated {
                self?.mru.removeAll { $0 == pid }
                self?.mru.insert(pid, at: 0)
            }
        }
        terminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier else { return }
            MainActor.assumeIsolated { self?.mru.removeAll { $0 == pid } }   // a reused pid starts fresh
        }
    }

    // MARK: Input

    /// delta = -1 for previous (←), +1 for next (→).
    func step(_ delta: Int) {
        // "W, →": the W was for the app selected when it was pressed, not the one → moves to.
        // (← and → arrive here as shortcuts, not through handle(_:).)
        if pendingCommand != nil {
            flushPendingCommand()
            guard session != nil else { return }   // Q on the last app closed the switcher
        }
        if session == nil {
            let counts = Self.openWindowCounts()
            let apps = orderedApps(windowCounts: counts)
            guard !apps.isEmpty else {
                Log.keys.info("Switcher: no other app has a window open")
                NSSound.beep()
                HotkeyManager.shared.setSwitcherActive(false)   // nothing opened: release held-back keys
                return
            }
            let items = apps.map { SwitcherItem(app: $0, windowCount: counts[$0.processIdentifier] ?? 0) }
            let currentPID: pid_t? = {
                if let last = lastActivated, Date().timeIntervalSince(last.at) < 1 { return last.pid }
                return NSWorkspace.shared.frontmostApplication?.processIdentifier
            }()
            resetSessionState()
            session = items
            matches = items.map { Match(item: $0, nameScore: 0) }
            originPID = currentPID
            if let current = currentPID, let i = apps.firstIndex(where: { $0.processIdentifier == current }) {
                index = Self.wrap(i + delta, apps.count)
            } else {
                // Frontmost app isn't in the list (e.g. Finder with no windows): start at an end.
                index = delta > 0 ? 0 : apps.count - 1
            }
        } else {
            move(delta)
        }

        commitPending = !matches.isEmpty
        refreshHUD()
        HotkeyManager.shared.setSwitcherActive(true)

        scheduleIdleCheck(after: Self.idleDelay)
    }

    /// ← / →: through the apps, or through the open window row. Past either end of the row,
    /// on to the neighbouring app's windows, so every window is reachable with one key.
    private func move(_ delta: Int) {
        guard !matches.isEmpty else { return }
        if isRowShown {
            let next = windowIndex + delta
            if rowWindows.indices.contains(next) { windowIndex = next; return }
            index = Self.wrap(index + delta, matches.count)
            windowIndex = delta > 0 ? 0 : max(rowWindows.count - 1, 0)
        } else {
            index = Self.wrap(index + delta, matches.count)
            windowIndex = isRowShown ? startingWindowIndex() : 0
        }
    }

    /// The trigger key (e.g. Right ⌘) was released: switch now and hide the HUD.
    func triggerReleased() {
        if session != nil { Log.keys.debug("Switcher: trigger released") }
        idleTimer?.invalidate()
        flushPendingCommand()   // "W, let go" still closes the window
        commit()
        endHUD()
    }

    /// A key pressed while the HUD is open and the trigger is held.
    func handle(_ key: SwitcherKey) {
        guard session != nil else {
            // No switcher after all (the shortcut didn't open one): let the tap know, so it
            // stops holding keys for it.
            HotkeyManager.shared.setSwitcherActive(false)
            return
        }
        // A command key that was waiting to see whether it began a search: any key that isn't
        // typing settles it. Esc and ⌫ take it back; anything else means it was a command.
        switch key {
        case .character: break
        case .cancel, .backspace:
            if pendingCommand != nil { dropPendingCommand(); return }
        default: flushPendingCommand()
        }
        switch key {
        case .cancel:
            if query.isEmpty { cancel() } else { setQuery("") }
        case .commit:
            triggerReleased()
        case .previous:
            step(-1)
        case .next:
            step(1)
        case .expand:
            guard !matches.isEmpty, !isRowShown else { return }
            rowChoice = true
            windowIndex = startingWindowIndex()
            commitPending = true
            refreshHUD()
        case .collapse:
            guard isRowShown else { return }
            rowChoice = false
            commitPending = true
            refreshHUD()
        case .backspace:
            if !query.isEmpty { setQuery(String(query.dropLast())) }
        case .character(let keyCode, let shift):
            let text = SwitcherKeyboard.text(keyCode: keyCode, shift: shift)
            if let pending = pendingCommand,
               !shift, SwitcherCommand(keyCode: keyCode, keyName: KeyNames.name(for: keyCode)) == pending.command {
                // The same command key again (Q, Q to quit two apps, as in ⌘-Tab): the first
                // one acts now and the second waits its turn. No app's name starts "qq".
                flushPendingCommand()
                guard session != nil else { return }
                startPendingCommand(pending.command, text: text)
                return
            }
            if let pending = pendingCommand {
                // A second key straight after Q, H, W or M: the two were the start of a search
                // ("mail", "word", "quicktime"), not a command.
                dropPendingCommand()
                typedThisSession = true
                let typed = (pending.text ?? "") + (text ?? "")
                if !typed.trimmingCharacters(in: .whitespaces).isEmpty { setQuery(typed) }
                return
            }
            // Nothing typed yet: Q, H, W, M and 1–9 are commands. Shift types the letter
            // instead. Once a search has been typed in this session, letters stay letters,
            // even after the search is deleted again.
            if query.isEmpty, !shift, !typedThisSession,
               let command = SwitcherCommand(keyCode: keyCode, keyName: KeyNames.name(for: keyCode)) {
                // Jumping is harmless and happens at once. Quit, Hide, Close and Minimize wait a
                // beat, so that typing an app's name never does one of them by accident.
                if case .jump = command { perform(command); return }
                startPendingCommand(command, text: text)
            } else if let text, !(query.isEmpty && text == " ") {
                typedThisSession = true
                setQuery(query + text)
            }
        }
    }

    /// How long Q, H, W or M waits for a second key before it counts as a command. Longer
    /// than the gap between two typed letters, short enough not to feel like a delay.
    static var commandDelay: TimeInterval = 0.4
    private var pendingCommand: (command: SwitcherCommand, text: String?)?
    private var commandGeneration = 0
    /// Something has been typed into the search since the switcher opened.
    private var typedThisSession = false

    private func dropPendingCommand() {
        pendingCommand = nil
        commandGeneration += 1
    }

    private func startPendingCommand(_ command: SwitcherCommand, text: String?) {
        commandGeneration += 1
        let generation = commandGeneration
        pendingCommand = (command, text)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.commandDelay) { [weak self] in
            guard let self, self.commandGeneration == generation else { return }
            self.flushPendingCommand()
        }
    }

    private func flushPendingCommand() {
        guard let pending = pendingCommand else { return }
        dropPendingCommand()
        guard session != nil else { return }
        if let commandPerformer { commandPerformer(pending.command, matches.indices.contains(index) ? matches[index].item.app.processIdentifier : nil) } else { perform(pending.command) }
    }

    /// For tests: receives a command and the app it is for, instead of it being carried out.
    var commandPerformer: ((SwitcherCommand, pid_t?) -> Void)?

    private func perform(_ command: SwitcherCommand) {
        guard matches.indices.contains(index), let all = session,
              let position = all.firstIndex(where: { $0.app.processIdentifier == matches[index].item.app.processIdentifier })
        else { return }
        let app = all[position].app
        switch command {
        case .jump(let i):
            select(i)
        case .hide:
            app.hide()
            // Keep it in the strip (faded) so the order doesn't jump around, and don't switch
            // to it on release: that would just unhide it again.
            session?[position] = SwitcherItem(app: app, windowCount: 0)
            rebuildMatches(reselect: false)
            commitPending = false
            refreshHUD()
        case .quit:
            // Finder can't be quit from the Dock or ⌘-Tab either: without it the desktop goes blank.
            guard app.bundleIdentifier != "com.apple.finder" else { NSSound.beep(); return }
            app.terminate()
            session?.remove(at: position)
            windows[app.processIdentifier] = nil
            guard let remaining = session, !remaining.isEmpty else { cancel(); return }
            rebuildMatches(reselect: false)
            refreshHUD()
        case .closeWindow:
            guard let window = targetWindow(),
                  let button: AXUIElement = window.element.value(kAXCloseButtonAttribute),
                  AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else { NSSound.beep(); return }
            windows[app.processIdentifier]?.removeAll { CFEqual($0.element, window.element) }
            windowsChanged(of: app, at: position)
        case .minimizeWindow:
            // On a window that is already minimized (only reachable in the row), M brings it back.
            guard let window = targetWindow() else { NSSound.beep(); return }
            let minimize = !window.isMinimized
            guard AXUIElementSetAttributeValue(window.element, kAXMinimizedAttribute as CFString,
                                               minimize ? kCFBooleanTrue : kCFBooleanFalse) == .success else { NSSound.beep(); return }
            if let i = windows[app.processIdentifier]?.firstIndex(where: { CFEqual($0.element, window.element) }) {
                windows[app.processIdentifier]?[i].isMinimized = minimize
            }
            windowsChanged(of: app, at: position)
            // Don't switch to a window that was just put away: that would only bring it back.
            if minimize { commitPending = false }
        }
    }

    /// The window W and M act on: the one selected in the row, or the app's front window.
    private func targetWindow() -> SwitcherWindow? {
        let row = rowWindows
        if isRowShown { return row.indices.contains(windowIndex) ? row[windowIndex] : nil }
        return row.first { !$0.isMinimized }
    }

    /// After W or M: fade the app's icon once no window of it is left on screen, and don't
    /// switch to an app (or an emptied row) that has nothing left to show.
    private func windowsChanged(of app: NSRunningApplication, at position: Int) {
        let left = windows[app.processIdentifier] ?? []
        let open = left.filter { !$0.isMinimized }.count
        session?[position] = SwitcherItem(app: app, windowCount: open)
        rebuildMatches(reselect: false)
        if isRowShown ? left.isEmpty : open == 0 { commitPending = false }
        refreshHUD()
    }

    private func cancel() {
        idleTimer?.invalidate()
        commitPending = false
        resetSessionState()
        endHUD()
    }

    private func select(_ i: Int) {
        guard matches.indices.contains(i), i != index || !commitPending else { return }
        index = i
        windowIndex = isRowShown ? startingWindowIndex() : 0
        commitPending = true
        refreshHUD()
    }

    private func selectWindow(_ i: Int) {
        guard isRowShown, rowWindows.indices.contains(i), i != windowIndex || !commitPending else { return }
        windowIndex = i
        commitPending = true
        refreshHUD()
    }

    // MARK: Windows and search

    /// Whether the selected app's windows are listed under the strip.
    private var isRowShown: Bool {
        guard matches.indices.contains(index) else { return false }
        return rowChoice ?? (matches[index].nameScore == nil)
    }

    /// The selected app's windows: all of them, or the ones matching the search when the app
    /// is only shown because of them.
    private var rowWindows: [SwitcherWindow] {
        guard matches.indices.contains(index) else { return [] }
        let match = matches[index]
        let all = windows(of: match.item.app)
        guard match.nameScore == nil else { return all }
        let words = SwitcherSearch.words(in: query)
        let name = match.item.app.localizedName ?? ""
        return all.filter { SwitcherSearch.windowMatches(appName: name, title: $0.title, words: words) }
    }

    /// Where the selection starts in a row: on the front window, or on the next one for the
    /// app you're already in (its front window is where you are; like ⌘`).
    private func startingWindowIndex() -> Int {
        guard query.isEmpty, matches.indices.contains(index),
              matches[index].item.app.processIdentifier == originPID, rowWindows.count > 1 else { return 0 }
        return 1
    }

    private func windows(of app: NSRunningApplication) -> [SwitcherWindow] {
        let pid = app.processIdentifier
        if let known = windows[pid] { return known }
        let list = AXWindow.isUnresponsive(pid) ? [] : windowReader(pid, app.localizedName ?? "")
        windows[pid] = list
        return list
    }

    /// An app's real windows (no sheets, popovers or panels), front to back, minimized ones
    /// included. Accessibility only lists windows on the current desktop. Safe off the main thread.
    nonisolated static func readWindows(of pid: pid_t, appName: String) -> [SwitcherWindow] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let elements: [AXUIElement] = app.value(kAXWindowsAttribute) else { return [] }
        return elements.compactMap { element in
            let subrole: String? = element.value(kAXSubroleAttribute)
            guard subrole == kAXStandardWindowSubrole || subrole == kAXDialogSubrole else { return nil }
            let title = ((element.value(kAXTitleAttribute) as String?) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return SwitcherWindow(element: element, title: title.isEmpty ? appName : title,
                                  isMinimized: (element.value(kAXMinimizedAttribute) as Bool?) ?? false)
        }
    }

    private func setQuery(_ text: String) {
        query = text
        if rowChoice == false { rowChoice = nil }   // a new search may open the row again
        if !SwitcherSearch.words(in: text).isEmpty { requestTitles() }
        rebuildMatches(reselect: true)
        commitPending = !matches.isEmpty
        refreshHUD()
    }

    /// Recomputes what the HUD shows from the session and the search. `reselect` moves the
    /// selection to the best match (after typing); otherwise the selected app is kept.
    private func rebuildMatches(reselect: Bool) {
        guard let items = session else { return }
        let previous = matches.indices.contains(index) ? matches[index].item.app.processIdentifier : nil
        let words = SwitcherSearch.words(in: query)
        if words.isEmpty {
            matches = items.map { Match(item: $0, nameScore: 0) }
        } else {
            matches = items.compactMap { item in
                let name = item.app.localizedName ?? ""
                if let score = SwitcherSearch.score(name: name, words: words) { return Match(item: item, nameScore: score) }
                // Titles are matched once they've been read (see requestTitles).
                let titleMatch = (windows[item.app.processIdentifier] ?? []).contains {
                    SwitcherSearch.windowMatches(appName: name, title: $0.title, words: words)
                }
                return titleMatch ? Match(item: item, nameScore: nil) : nil
            }
        }
        if reselect, !words.isEmpty {
            // Best first: a name that starts with what was typed, then other name matches,
            // then apps found through a window title. Ties keep the strip's order.
            let best = matches.map { $0.nameScore ?? -1 }.max() ?? 0
            index = matches.firstIndex { ($0.nameScore ?? -1) == best } ?? 0
            windowIndex = 0
        } else if let kept = matches.firstIndex(where: { $0.item.app.processIdentifier == previous }) {
            index = kept
        } else {
            index = min(index, max(matches.count - 1, 0))
            windowIndex = 0
        }
    }

    /// Reads every app's window titles in the background, the first time something is typed,
    /// so a slow app can't hold up typing. Names match straight away; titles a moment later.
    private func requestTitles() {
        guard !titlesRequested, let items = session else { return }
        titlesRequested = true
        let id = sessionID
        let targets = items.filter { windows[$0.app.processIdentifier] == nil && !AXWindow.isUnresponsive($0.app.processIdentifier) }
            .map { (pid: $0.app.processIdentifier, name: $0.app.localizedName ?? "") }
        guard !targets.isEmpty else { return }
        let reader = windowReader
        DispatchQueue.global(qos: .userInitiated).async {
            let read = targets.map { ($0.pid, reader($0.pid, $0.name)) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard self.sessionID == id, self.session != nil else { return }
                    for (pid, list) in read where self.windows[pid] == nil { self.windows[pid] = list }
                    guard !SwitcherSearch.words(in: self.query).isEmpty else { return }
                    let hadMatches = !self.matches.isEmpty
                    self.rebuildMatches(reselect: !hadMatches)
                    if !hadMatches { self.commitPending = !self.matches.isEmpty }
                    self.refreshHUD()
                }
            }
        }
    }

    private func refreshHUD() {
        guard let items = session else { return }
        let row = isRowShown ? rowWindows : nil
        if let row { windowIndex = min(max(windowIndex, 0), max(row.count - 1, 0)) }
        hud.show(SwitcherHUDContent(items: matches.map(\.item), selected: index, windows: row,
                                    selectedWindow: windowIndex, query: query, sessionCount: items.count))
    }

    private func resetSessionState() {
        session = nil
        matches = []
        index = 0
        query = ""
        windows = [:]
        rowChoice = nil
        windowIndex = 0
        originPID = nil
        titlesRequested = false
        dropPendingCommand()
        typedThisSession = false
        sessionID += 1
    }

    private func endHUD() {
        hud.fadeOut()
        HotkeyManager.shared.setSwitcherActive(false)
    }

    private func scheduleIdleCheck(after delay: TimeInterval) {
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.session != nil || self.commitPending else { return }
                if self.isSwitchTriggerHeld() {
                    // Still browsing: keep the HUD up and wait for the release.
                    self.scheduleIdleCheck(after: 0.2)
                } else {
                    Log.keys.info("Switcher: trigger no longer held (release not seen); switching")
                    self.triggerReleased()
                }
            }
        }
    }

    /// Whether the app-switching trigger is still held, as tracked by the event tap.
    private func isSwitchTriggerHeld() -> Bool {
        let triggers = Set([WindowAction.previousApp, .nextApp].compactMap { settings.binding(for: $0)?.trigger })
        // Cross-check with the system's own modifier state, in case the tap missed the release
        // itself. (Caps Lock arrives as F18, which the system doesn't report as a modifier.)
        let flags = NSEvent.modifierFlags
        return triggers.contains { trigger in
            guard HotkeyManager.shared.isTriggerHeld(trigger) else { return false }
            if trigger.isCommand { return flags.contains(.command) }
            if trigger.isOption { return flags.contains(.option) }
            return true
        }
    }

    // MARK: Activation

    /// For the automated tests only: letting go logs the app it would switch to instead of
    /// switching, so a test run never changes what's in front.
    static var dryRun = false
    /// While the welcome tour is open, Louver stays in front: the switcher opens and you can
    /// pick an app, but letting go keeps you in the tour (its task says so). Set by the tour.
    static var tourIsOpen: () -> Bool = { false }
    static var bringTourForward: () -> Void = {}

    private func commit() {
        if commitPending, matches.indices.contains(index) {
            commitPending = false
            let app = matches[index].item.app
            let row = isRowShown ? rowWindows : []
            let window = row.indices.contains(windowIndex) ? row[windowIndex] : nil
            if Self.dryRun {
                Log.keys.info("Switcher (dry run): would switch to \(app.bundleIdentifier ?? "?", privacy: .public)")
            } else if Self.tourIsOpen() {
                Log.keys.info("Switcher (welcome tour): stays in Louver rather than switching to \(app.bundleIdentifier ?? "?", privacy: .public)")
                Self.bringTourForward()
            } else {
                Log.keys.info("Switcher: switching to \(window == nil ? "" : "a window of ", privacy: .public)\(app.bundleIdentifier ?? "?", privacy: .public)")
                // Update the recent order now: a quick second tap must go back to the app you
                // just left, before macOS reports the activation.
                mru.removeAll { $0 == app.processIdentifier }
                mru.insert(app.processIdentifier, at: 0)
                if let window { raise(window, of: app) } else { activate(app) }
            }
        }
        resetSessionState()
    }

    /// Brings one window forward, and its app with it (but not the app's other windows).
    func raise(_ window: SwitcherWindow, of app: NSRunningApplication) {
        guard !app.isTerminated else { return }
        lastActivated = (app.processIdentifier, Date())
        if app.isHidden { app.unhide() }

        let element = window.element
        if (element.value(kAXMinimizedAttribute) as Bool?) == true {
            AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        // Raise and make it the app's main window first, so it's the one the app comes
        // forward with; then activate the app (see activate(_:) for why AXFrontmost).
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        bringForward(app, axApp: axApp, options: [])
        // Some apps put the window they last used back on top as they activate.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        }
    }

    func activate(_ app: NSRunningApplication) {
        guard !app.isTerminated else { return }
        lastActivated = (app.processIdentifier, Date())
        // A hidden app has nothing on screen until its unhide lands, which is a moment from
        // now: that mustn't be mistaken for "every window is minimised" below.
        let wasHidden = app.isHidden
        if wasHidden { app.unhide() }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)

        // Nothing of it on this desktop (every window minimised, or on another desktop): open
        // it the way a click on its Dock icon does. macOS always lets that come forward, brings
        // a minimised window back, and moves to the desktop the app is on. Asking an app with
        // nothing on screen to come forward through Accessibility is often refused.
        if !wasHidden, !Self.pidsWithOnScreenWindows().contains(app.processIdentifier), let url = app.bundleURL {
            reopen(app, at: url)
            return
        }

        bringForward(app, axApp: axApp, options: [.activateAllWindows])
    }

    /// Opens a running app as a click on its Dock icon would.
    private func reopen(_ app: NSRunningApplication, at url: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.addsToRecentItems = false
        let pid = app.processIdentifier
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error {
                Log.keys.error("Switcher: couldn't open \(app.bundleIdentifier ?? "?", privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
            // Most apps bring a minimised window back when opened like this. For one that
            // doesn't, bring its first window back from the Dock here.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                guard !app.isTerminated, !Self.pidsWithOnScreenWindows().contains(pid) else { return }
                let axApp = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(axApp, 0.25)
                guard let windows: [AXUIElement] = axApp.value(kAXWindowsAttribute), !windows.isEmpty,
                      windows.allSatisfy({ ($0.value(kAXMinimizedAttribute) as Bool?) == true }),
                      let window = windows.first else { return }
                Log.keys.info("Switcher: bringing a window of \(app.bundleIdentifier ?? "?", privacy: .public) back from the Dock")
                AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            }
        }
    }

    /// Setting AXFrontmost through Accessibility is the most reliable way for a background
    /// agent to bring another app forward (macOS 14+ may ignore activate() requests from apps
    /// that aren't active themselves). It's checked again a moment later: an app whose window
    /// is still on its way back from the Dock can lose the focus to the app you left.
    private func bringForward(_ app: NSRunningApplication, axApp: AXUIElement, options: NSApplication.ActivationOptions) {
        func request() {
            AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            if #available(macOS 14.0, *) {
                app.activate(options: options)
            } else {
                app.activate(options: options.union(.activateIgnoringOtherApps))
            }
        }
        let pid = app.processIdentifier
        let left = NSWorkspace.shared.frontmostApplication?.processIdentifier
        request()
        for delay in [0.3, 0.7] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                // Only while the app you left is still the one in front: a click somewhere else
                // or another switch in the meantime wins.
                guard let self, self.lastActivated?.pid == pid, self.session == nil, !app.isTerminated,
                      let left, left != pid, NSWorkspace.shared.frontmostApplication?.processIdentifier == left else { return }
                Log.keys.info("Switcher: \(app.bundleIdentifier ?? "?", privacy: .public) didn't come forward; opening it")
                if let url = app.bundleURL { self.reopen(app, at: url) } else { request() }
            }
        }
    }

    // MARK: App list

    /// Regular (Dock-visible) apps in a stable left-to-right order.
    func orderedApps(windowCounts: [pid_t: Int]) -> [NSRunningApplication] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != ownPID
        }

        if !settings.includeHiddenApps {
            apps = apps.filter { !$0.isHidden && (windowCounts[$0.processIdentifier] ?? 0) > 0 }
        }

        let launchSorted = apps.sorted {
            let a = $0.launchDate ?? .distantPast, b = $1.launchDate ?? .distantPast
            return a == b ? $0.processIdentifier < $1.processIdentifier : a < b
        }
        switch settings.appOrder {
        case .launch:
            return launchSorted
        case .recent:
            let rank = Dictionary(mru.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            // Apps never activated since we launched go after the MRU ones, in launch order.
            return launchSorted.enumerated().sorted { lhs, rhs in
                let l = rank[lhs.element.processIdentifier] ?? Int.max
                let r = rank[rhs.element.processIdentifier] ?? Int.max
                return l == r ? lhs.offset < rhs.offset : l < r
            }.map(\.element)
        }
    }

    /// Number of normal, on-screen windows per PID on the current Space. Uses CGWindowList
    /// (fast, no AX round-trips, and owner/bounds/layer need no Screen Recording permission).
    /// Minimized and hidden windows are not "on screen".
    static func onScreenWindowCounts() -> [pid_t: Int] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [:] }
        var counts: [pid_t: Int] = [:]
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
                  (bounds["Width"] ?? 0) > 40, (bounds["Height"] ?? 0) > 40 else { continue }
            counts[pid, default: 0] += 1
        }
        return counts
    }

    static func pidsWithOnScreenWindows() -> Set<pid_t> { Set(onScreenWindowCounts().keys) }

    /// Normal windows per PID on every Space, including full-screen apps, so an app on another
    /// desktop is still one tap away.
    static func windowCounts() -> [pid_t: Int] {
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return onScreenWindowCounts() }
        var counts: [pid_t: Int] = [:]
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  (bounds["Width"] ?? 0) > 100, (bounds["Height"] ?? 0) > 100 else { continue }
            counts[pid, default: 0] += 1
        }
        return counts
    }

    /// Windows per app for the switcher: everything on screen, plus minimised windows and
    /// windows on other desktops or in full screen. Plenty of people keep every window but one
    /// minimised, and the switcher is how they get back to them. The window list also keeps
    /// windows an app has closed but not yet let go of; those belong to no desktop at all,
    /// which is how they're told apart.
    static func openWindowCounts() -> [pid_t: Int] {
        var counts = onScreenWindowCounts()
        // Dock-visible apps only: background agents own off-screen windows too.
        let own = ProcessInfo.processInfo.processIdentifier
        let regular = Set(NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != own }.map(\.processIdentifier))
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return counts }
        var offScreen: [pid_t: [CGWindowID]] = [:]
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  counts[pid] == nil, regular.contains(pid),
                  (info[kCGWindowIsOnscreen as String] as? Bool) != true,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
                  (bounds["Width"] ?? 0) > 100, (bounds["Height"] ?? 0) > 100,
                  let number = info[kCGWindowNumber as String] as? Int else { continue }
            offScreen[pid, default: []].append(CGWindowID(number))
        }
        for (pid, ids) in offScreen where !AXWindow.isUnresponsive(pid) {
            if let onADesktop = Desktops.windowsOnADesktop(ids) {
                if onADesktop > 0 { counts[pid] = onADesktop }
            } else {
                // Without the desktop lookup, ask the app itself. Accessibility lists its
                // windows on this desktop, minimised ones included.
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.25)
                if let windows: [AXUIElement] = app.value(kAXWindowsAttribute), !windows.isEmpty {
                    counts[pid] = min(ids.count, windows.count)
                }
            }
        }
        return counts
    }

    private static func wrap(_ i: Int, _ n: Int) -> Int { ((i % n) + n) % n }
}

/// Which desktop (Space) a window is on, from the window server. There's no public call for
/// this; the one used here has been stable for many macOS versions and is looked up at run
/// time, so if a future macOS drops it the switcher simply falls back to Accessibility.
enum Desktops {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SpacesForWindows = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private static let functions: (MainConnection, SpacesForWindows)? = {
        guard let handle = dlopen(nil, RTLD_NOW),
              let connection = dlsym(handle, "CGSMainConnectionID"),
              let spaces = dlsym(handle, "CGSCopySpacesForWindows") else { return nil }
        return (unsafeBitCast(connection, to: MainConnection.self), unsafeBitCast(spaces, to: SpacesForWindows.self))
    }()

    /// How many of these windows sit on a desktop (any desktop, full screen included,
    /// minimised windows too), or nil if the window server can't be asked.
    static func windowsOnADesktop(_ windows: [CGWindowID]) -> Int? {
        guard let (connection, spaces) = functions else { return nil }
        let cid = connection()
        return windows.filter { window in
            let found = spaces(cid, 7, [window] as CFArray)?.takeRetainedValue() as? [Any] ?? []
            return !found.isEmpty
        }.count
    }
}
