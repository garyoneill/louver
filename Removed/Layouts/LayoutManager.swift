import AppKit
import ApplicationServices

/// Saves and restores arrangements of windows across apps and displays, and re-applies a
/// layout automatically when the displays it was saved for are connected again.
@MainActor
final class LayoutManager: ObservableObject {
    private let settings: AppSettings
    private let windowManager: WindowManager
    private var screenObserver: NSObjectProtocol?
    private var lastSignature = ""
    private var pendingCheck: DispatchWorkItem?
    /// Bumped on every apply, so a newer layout cancels the wait for an older one's apps.
    private var applyGeneration = 0
    /// Off while Louver isn't running (no license or no Accessibility access).
    @Published var isEnabled = false

    init(settings: AppSettings, windowManager: WindowManager) {
        self.settings = settings
        self.windowManager = windowManager
    }

    /// The connected displays, order-independent. Two layouts saved on the same desk match.
    static func displaySignature() -> String {
        NSScreen.screens.map(ScreenGeometry.id(of:)).sorted().joined(separator: "+")
    }

    func start() {
        assignSlots()
        normalizeNames()   // a name left empty or duplicated when Louver last quit mid-edit
        lastSignature = Self.displaySignature()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
    }

    func stop() {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        pendingCheck?.cancel()
    }

    // MARK: Saving

    /// Captures every visible standard window of every regular app, front-most first, so that
    /// applying the layout can stack them the way they were.
    func capture(named name: String) -> WindowLayout {
        var windows: [SavedWindow] = []
        var depths: [Int] = []
        var stack = Self.onScreenStack()
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isHidden && $0.bundleIdentifier != nil
                && $0.bundleIdentifier != Bundle.main.bundleIdentifier && !settings.isExcluded(bundleID: $0.bundleIdentifier)
        }
        for app in apps {
            for window in AXWindow.windows(of: app.processIdentifier)
            where window.isStandardWindow && !window.isMinimized && !window.isFullScreen {
                guard let frame = window.frame, let screen = ScreenGeometry.screen(containingMostOf: frame) else { continue }
                let visible = ScreenGeometry.axVisibleFrame(of: screen)
                let relative = CGRect(x: (frame.minX - visible.minX) / visible.width,
                                      y: (frame.minY - visible.minY) / visible.height,
                                      width: frame.width / visible.width,
                                      height: frame.height / visible.height)
                windows.append(SavedWindow(bundleID: app.bundleIdentifier!, title: window.title,
                                           frame: relative, displayID: ScreenGeometry.id(of: screen)))
                // Its place in the window server's front-to-back order (each entry used once,
                // so two windows of one app with the same frame keep their own places).
                if let i = stack.firstIndex(where: { !$0.used && $0.pid == app.processIdentifier && $0.frame.isApproximately(frame, tolerance: 2) }) {
                    stack[i].used = true
                    depths.append(i)
                } else {
                    depths.append(Int.max)   // not found (e.g. on another desktop): behind the rest
                }
            }
        }
        let ordered = zip(depths, windows).enumerated()
            .sorted { $0.element.0 == $1.element.0 ? $0.offset < $1.offset : $0.element.0 < $1.element.0 }
            .map(\.element.1)
        var layout = WindowLayout(name: name, windows: ordered, displaySignature: Self.displaySignature())
        layout.savedFrontToBack = true
        return layout
    }

    /// Normal on-screen windows, front to back, in Accessibility coordinates.
    private static func onScreenStack() -> [(pid: pid_t, frame: CGRect, used: Bool)] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0, let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let b = info[kCGWindowBounds as String] as? [String: CGFloat] else { return nil }
            return (pid, CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0), false)
        }
    }

    /// Saves the current arrangement. A name that's already taken updates that layout
    /// (keeping its shortcut and options) instead of making a near-duplicate.
    @discardableResult
    func saveCurrent(named name: String) -> WindowLayout? {
        guard isEnabled else { NSSound.beep(); return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = layout(named: trimmed) {
            update(existing)
            return settings.layouts.first { $0.id == existing.id }
        }
        var layout = capture(named: trimmed.isEmpty ? nextName() : trimmed)
        guard !layout.windows.isEmpty else {
            Toast.show("No windows to save", symbol: "rectangle.3.group")
            return nil
        }
        layout.slot = freeSlot()
        settings.layouts.append(layout)
        Log.windows.info("Saved layout with \(layout.windows.count) windows")
        Toast.show("Saved “\(layout.name)”", symbol: "rectangle.3.group")
        return layout
    }

    func layout(named name: String) -> WindowLayout? {
        guard !name.isEmpty else { return nil }
        return settings.layouts.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Replaces a layout's windows with the current arrangement. Its name, shortcut and options
    /// stay; the previous version is kept so the update can be reverted.
    @discardableResult
    func update(_ layout: WindowLayout) -> Bool {
        guard isEnabled else { NSSound.beep(); return false }
        guard let index = settings.layouts.firstIndex(where: { $0.id == layout.id }) else { return false }
        let fresh = capture(named: layout.name)
        guard !fresh.windows.isEmpty else {
            Toast.show("No windows to save", symbol: "rectangle.3.group")
            return false
        }
        previousVersions[layout.id] = settings.layouts[index]
        settings.layouts[index].windows = fresh.windows
        settings.layouts[index].displaySignature = fresh.displaySignature
        settings.layouts[index].savedFrontToBack = fresh.savedFrontToBack
        Log.windows.info("Updated layout with \(fresh.windows.count) windows")
        Toast.show("Updated “\(layout.name)”", symbol: "arrow.triangle.2.circlepath")
        return true
    }

    /// The version of each layout from before its last update this session.
    @Published private(set) var previousVersions: [UUID: WindowLayout] = [:]

    func canRevert(_ layout: WindowLayout) -> Bool { previousVersions[layout.id] != nil }

    /// Puts back the windows a layout had before its last update.
    func revert(_ layout: WindowLayout) {
        guard let previous = previousVersions[layout.id],
              let index = settings.layouts.firstIndex(where: { $0.id == layout.id }) else { return }
        settings.layouts[index].windows = previous.windows
        settings.layouts[index].displaySignature = previous.displaySignature
        settings.layouts[index].savedFrontToBack = previous.savedFrontToBack
        previousVersions[layout.id] = nil
        Toast.show("Reverted “\(layout.name)”", symbol: "arrow.uturn.backward")
    }

    /// Deletes a layout and frees its shortcut.
    func delete(_ layout: WindowLayout) {
        // The copy passed in may be stale (a second click on a card that's already going):
        // act on the layout as it is now, and not at all if it's gone.
        guard let layout = settings.layouts.first(where: { $0.id == layout.id }) else { return }
        settings.layouts.removeAll { $0.id == layout.id }
        previousVersions[layout.id] = nil
        if let slot = layout.slot, WindowAction.layoutSlots.indices.contains(slot - 1) {
            settings.setBinding(nil, for: WindowAction.layoutSlots[slot - 1])
        }
        assignSlots()   // a layout that had no slot (more than nine) takes the freed one
        Toast.show("Deleted “\(layout.name)”", symbol: "trash")
    }

    /// The lowest shortcut slot (1–9) no layout uses, if any.
    private func freeSlot() -> Int? {
        let used = Set(settings.layouts.compactMap(\.slot))
        return (1...9).first { !used.contains($0) }
    }

    /// Gives layouts saved before shortcuts existed a slot.
    private func assignSlots() {
        for index in settings.layouts.indices where settings.layouts[index].slot == nil {
            guard let slot = freeSlot() else { break }
            settings.layouts[index].slot = slot
        }
    }

    /// "Desk", or "Desk 2" if a layout is already called Desk (links need unique names).
    func uniqueName(_ name: String, excluding id: UUID? = nil) -> String {
        let taken = Set(settings.layouts.filter { $0.id != id }.map { $0.name.lowercased() })
        guard taken.contains(name.lowercased()) else { return name }
        var n = 2
        while taken.contains("\(name) \(n)".lowercased()) { n += 1 }
        return "\(name) \(n)"
    }

    /// Fixes empty or duplicate names after editing. When two layouts share a name, the one
    /// just renamed (`edited`) gets the number, so the other keeps its name and its link.
    func normalizeNames(edited: UUID? = nil) {
        let edited = edited ?? lastRenamed
        lastRenamed = nil
        let all = settings.layouts
        let order = all.filter { $0.id != edited } + all.filter { $0.id == edited }
        var taken = Set<String>()
        for layout in order {
            let trimmed = layout.name.trimmingCharacters(in: .whitespacesAndNewlines)
            var name = trimmed.isEmpty ? nextName() : trimmed
            if taken.contains(name.lowercased()) {
                let others = Set(settings.layouts.filter { $0.id != layout.id }.map { $0.name.lowercased() })
                var n = 2
                while taken.contains("\(name) \(n)".lowercased()) || others.contains("\(name) \(n)".lowercased()) { n += 1 }
                name = "\(name) \(n)"
            }
            taken.insert(name.lowercased())
            if name != layout.name, let i = settings.layouts.firstIndex(where: { $0.id == layout.id }) {
                settings.layouts[i].name = name
            }
        }
    }

    /// The layout whose name was last edited in Settings, until names are next tidied up
    /// (clicking away or closing the window tidies them without saying which one it was).
    var lastRenamed: UUID?

    func nextName() -> String {
        // Compared without case, as saving is: "layout 3" must not be overwritten by "Layout 3".
        let names = Set(settings.layouts.map { $0.name.lowercased() })
        var n = settings.layouts.count + 1
        while names.contains("layout \(n)") { n += 1 }
        return "Layout \(n)"
    }

    // MARK: Applying

    /// Puts every window back where the layout saved it, then brings those windows in front of
    /// everything else, stacked as they were saved, with the layout's front window active.
    /// Apps that aren't running are opened (in the background) and placed as their windows
    /// appear. A running app whose windows were closed is asked for them back: with none
    /// left, the way a click on its Dock icon would; with some left, through its own New
    /// Window command. Windows are matched by title first, then by position.
    /// `automatic` (displays reconnected) only moves windows: it never opens, hides, raises
    /// or activates anything.
    func apply(_ layout: WindowLayout, automatic: Bool = false) {
        guard isEnabled else { NSSound.beep(); return }
        let opensApps = layout.opensApps && !automatic
        var missing: [String] = []
        applyGeneration += 1
        let generation = applyGeneration
        var placed = 0
        var raised: [Placed] = []
        var waiting: [String: [SavedWindow]] = [:]
        var launching = 0, reopening = 0
        let byApp = Dictionary(grouping: layout.windows, by: \.bundleID)
        let stack = layout.stackOrder
        // Apps a previous apply opened that are still starting up stay marked as such.
        launchedByApply = launchedByApply.filter { id in
            NSRunningApplication.runningApplications(withBundleIdentifier: id).first.map { !$0.isFinishedLaunching } ?? true
        }
        askedForWindow = Set(askedForWindow.filter(askedRecently))
        // Arranging windows is the user's doing: an app rule's delayed second pass must not
        // then pull one of them somewhere else.
        if !automatic { windowManager.noteUserAction() }

        for (bundleID, saved) in byApp where !settings.isExcluded(bundleID: bundleID) {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
                guard !AXWindow.isUnresponsive(app.processIdentifier) else { continue }
                // An automatic apply only moves what's already showing.
                if automatic && app.isHidden { continue }
                if app.isHidden { app.unhide() }
                let pairs = placeWindows(of: app.processIdentifier, saved: saved, unminimize: !automatic)
                raised += pairs.map { Placed(depth: stack.firstIndex(of: $0.0) ?? 0, window: $0.1, app: app) }
                placed += pairs.count
                // Fewer windows than were saved: some have been closed since. The app is still
                // running, so ask it for them back and place them as they appear. (Their
                // contents are the app's to restore; Louver puts the windows where they were.)
                // Not for an app that is in full screen on another space: its window isn't
                // placed, but it exists, and asking for one would pull you into that space
                // and leave an extra, empty window behind.
                let short = saved.count - pairs.count
                if short > 0 && !automatic && !ownsFullScreenWindow(app.processIdentifier) {
                    // Asked only once when a layout is applied twice in a row, and never for
                    // an app Louver itself has just opened and that is still starting up. Its
                    // window is still waited for and placed either way.
                    if !askedRecently(bundleID) && !launchedByApply.contains(bundleID) {
                        lastAsked[bundleID] = Date()
                        if pairs.isEmpty {
                            reopen(app)
                        } else {
                            requestNewWindows(of: app, count: short)
                        }
                    }
                    waiting[bundleID] = saved
                    reopening += short
                }
            } else if opensApps {
                if open(bundleID) {
                    waiting[bundleID] = saved
                    launchedByApply.insert(bundleID)
                    launching += 1
                } else {
                    missing.append(bundleID)
                }
            }
        }
        applied = Applied(generation: generation, at: Date(), stack: stack, placed: raised)

        // Only when the layout has something to show: with none of its apps open (and none
        // being opened), hiding everything else would just leave an empty desktop.
        if layout.hidesOthers && !automatic && (placed > 0 || !waiting.isEmpty) {
            let wanted = Set(byApp.keys)
            for app in NSWorkspace.shared.runningApplications
            where app.activationPolicy == .regular && !app.isHidden && app.bundleIdentifier != Bundle.main.bundleIdentifier
                && !wanted.contains(app.bundleIdentifier ?? "") && !settings.isExcluded(bundleID: app.bundleIdentifier) {
                app.hide()
            }
        }
        if !automatic { bringForward(raised, generation: generation) }
        Log.windows.info("Applied layout: \(placed) windows placed, waiting for \(waiting.count) apps to open")
        if !missing.isEmpty {
            Toast.show(missing.count == 1 ? "An app in “\(layout.name)” isn't installed" : "\(missing.count) apps in “\(layout.name)” aren't installed",
                       symbol: "exclamationmark.triangle")
        } else if placed > 0 || !waiting.isEmpty {
            let opening = launching > 0 ? " · opening \(launching) app\(launching == 1 ? "" : "s")"
                : reopening > 0 ? " · reopening \(reopening) window\(reopening == 1 ? "" : "s")" : ""
            Toast.show("Arranged “\(layout.name)”\(opening)", symbol: "rectangle.3.group")
        }
        if waiting.isEmpty {
            if placed == 0 && !automatic && missing.isEmpty {
                Toast.show("None of “\(layout.name)”'s windows are open", symbol: "rectangle.3.group")
            }
        } else {
            // Long enough for a heavy app to launch cold (an IDE, a design tool).
            waitForWindows(waiting, generation: generation, deadline: Date().addingTimeInterval(60), lastCounts: [:])
        }
    }

    /// The layout being applied right now: what has been placed so far, so that windows which
    /// turn up a moment later (reopened, or from an app still launching) can be stacked in
    /// with the rest.
    private struct Applied {
        var generation: Int
        var at: Date
        var stack: [SavedWindow]
        var placed: [Placed]
    }
    private var applied: Applied?
    /// Apps already asked, through their New Window command, for a window that didn't come.
    private var askedForWindow: Set<String> = []
    /// Apps this apply opened itself. They make their own first window as they launch, however
    /// long that takes, and are never sent a New Window command on top of it.
    private var launchedByApply: Set<String> = []
    /// When each app was last asked for a window, so applying twice in a row asks only once.
    private var lastAsked: [String: Date] = [:]

    private func askedRecently(_ bundleID: String) -> Bool {
        lastAsked[bundleID].map { Date().timeIntervalSince($0) < 5 } ?? false
    }

    /// Whether an app has a window in full screen on a space other than the one in view.
    /// Accessibility only hands over the windows of the current space, so this comes from the
    /// window server's list (which needs no permission): a window exactly the size of a
    /// display that isn't on screen.
    private func ownsFullScreenWindow(_ pid: pid_t) -> Bool {
        // On a display with a camera housing, a full-screen window starts below it.
        let screens = NSScreen.screens.flatMap { screen -> [CGRect] in
            let frame = ScreenGeometry.axFrame(of: screen), top = screen.safeAreaInsets.top
            return top > 0 ? [frame, CGRect(x: frame.minX, y: frame.minY + top, width: frame.width, height: frame.height - top)] : [frame]
        }
        let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { info in
            guard (info[kCGWindowOwnerPID as String] as? pid_t) == pid, (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowIsOnscreen as String] as? Bool) != true,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict) else { return false }
            return screens.contains { $0.isApproximately(bounds, tolerance: 1) }
        }
    }

    /// Asks a running app that has no window to show one, exactly as a click on its Dock icon
    /// does (a "reopen" with activation). Every Mac app answers this, where a quiet reopen in
    /// the background is ignored by many.
    private func reopen(_ app: NSRunningApplication) {
        guard let url = app.bundleURL else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let name = app.bundleIdentifier ?? "?"
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error { Log.windows.error("Couldn't reopen \(name, privacy: .public): \(error.localizedDescription, privacy: .public)") }
        }
        Log.windows.info("Layout: asked \(name, privacy: .public) to reopen its window")
    }

    /// Asks a running app for more windows by pressing its own New Window menu command over
    /// Accessibility (never a keystroke, and never a plain "New", which in a notes or mail app
    /// would create a note or a message). False if the app has no such command.
    @discardableResult
    private func requestNewWindows(of app: NSRunningApplication, count: Int) -> Bool {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        guard let bar: AXUIElement = axApp.value(kAXMenuBarAttribute),
              let menus: [AXUIElement] = bar.value(kAXChildrenAttribute) else { return false }
        // Skip the Apple menu; New Window lives in File (or, rarely, the app or Window menu).
        var candidates: [(title: String, item: AXUIElement)] = []
        for menu in menus.dropFirst() {
            guard let submenu = (menu.value(kAXChildrenAttribute) as [AXUIElement]?)?.first,
                  let items: [AXUIElement] = submenu.value(kAXChildrenAttribute) else { continue }
            for item in items {
                guard let title: String = item.value(kAXTitleAttribute), WindowLayout.isNewWindowCommand(title),
                      (item.value(kAXEnabledAttribute) as Bool?) != false,
                      ((item.value(kAXChildrenAttribute) as [AXUIElement]?) ?? []).isEmpty else { continue }   // not a submenu
                candidates.append((title, item))
            }
        }
        // "New Window" itself if there is one, else the shortest match ("New Finder Window").
        guard let item = candidates.first(where: { $0.title == "New Window" })?.item
                ?? candidates.min(by: { $0.title.count < $1.title.count })?.item else {
            Log.windows.info("Layout: \(app.bundleIdentifier ?? "?", privacy: .public) has no New Window command")
            return false
        }
        for _ in 0..<min(count, 4) { AXUIElementPerformAction(item, kAXPressAction as CFString) }
        Log.windows.info("Layout: asked \(app.bundleIdentifier ?? "?", privacy: .public) for \(min(count, 4)) new window(s)")
        return true
    }

    /// A window the layout placed, with how deep it sits in the saved stack (0 = front).
    private struct Placed {
        var depth: Int
        var window: AXWindow
        var app: NSRunningApplication
    }

    /// Brings placed windows in front of everything else, stacked the way they were saved.
    /// Moving a window doesn't raise it, so without this a layout's windows can end up exactly
    /// in place and still hidden behind whatever was already on top.
    ///
    /// Apps come forward one after another, back to front, each with its own windows raised
    /// in order. The app holding the layout's front window goes last and ends up active.
    private func bringForward(_ placed: [Placed], generation: Int) {
        guard !placed.isEmpty else { return }
        let apps = Dictionary(grouping: placed, by: { $0.app.processIdentifier }).values
            .sorted { ($0.map(\.depth).min() ?? 0) > ($1.map(\.depth).min() ?? 0) }
        for (step, group) in apps.enumerated() {
            // A short beat between apps: activation is asynchronous, and macOS drops requests
            // that arrive on top of one another.
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(step) * 0.09) { [weak self] in
                guard let self, generation == self.applyGeneration, let app = group.first?.app, !app.isTerminated,
                      !AXWindow.isUnresponsive(app.processIdentifier) else { return }
                let windows = group.sorted { $0.depth > $1.depth }.map(\.window)   // back to front
                self.raise(windows)
                // AXFrontmost is the reliable way for a background agent to bring an app
                // forward (macOS 14+ may ignore activate() from an app that isn't active).
                AXUIElementSetAttributeValue(AXUIElementCreateApplication(app.processIdentifier),
                                             kAXFrontmostAttribute as CFString, kCFBooleanTrue)
                if #available(macOS 14.0, *) {
                    app.activate(options: [])
                } else {
                    app.activate(options: [.activateIgnoringOtherApps])
                }
            }
        }
        Log.windows.info("Layout: bringing \(placed.count) window(s) of \(apps.count) app(s) forward")
    }

    /// Raises windows in the order given (the last one ends up on top, as its app's main window).
    private func raise(_ windows: [AXWindow]) {
        for window in windows { AXUIElementPerformAction(window.element, kAXRaiseAction as CFString) }
        if let front = windows.last {
            AXUIElementSetAttributeValue(front.element, kAXMainAttribute as CFString, kCFBooleanTrue)
        }
    }

    /// Opens (or reopens) an app without bringing it to the front. False if it isn't installed.
    @discardableResult
    private func open(_ bundleID: String) -> Bool {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error { Log.windows.error("Couldn't open \(bundleID, privacy: .public): \(error.localizedDescription, privacy: .public)") }
        }
        return true
    }

    /// Polls launching apps until their windows settle (all saved windows exist, or the count
    /// stops changing), places them, then places them once more a moment later: many apps
    /// restore their own saved size just after launch.
    private func waitForWindows(_ waiting: [String: [SavedWindow]], generation: Int, deadline: Date, lastCounts: [String: Int]) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.isEnabled, generation == self.applyGeneration else { return }
            var remaining = waiting
            var counts = lastCounts
            let timedOut = Date() > deadline
            for (bundleID, saved) in waiting {
                guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
                      app.isFinishedLaunching, !AXWindow.isUnresponsive(app.processIdentifier) else {
                    if timedOut { remaining[bundleID] = nil }
                    continue
                }
                let windows = AXWindow.windows(of: app.processIdentifier).filter { $0.isStandardWindow && !$0.isFullScreen }
                // Settled: every saved window exists, or the count has held steady for ~1.2 s.
                let key = "\(bundleID)#\(windows.count)"
                let steady = (counts[key] ?? 0) + 1
                counts = counts.filter { !$0.key.hasPrefix(bundleID + "#") }
                counts[key] = steady
                // Still no window about a second after asking: try the app's New Window command,
                // once. (Some apps answer a reopen by coming forward without making a window.)
                if windows.isEmpty && steady >= 3 && !self.askedForWindow.contains(bundleID)
                    && !self.launchedByApply.contains(bundleID) && !self.ownsFullScreenWindow(app.processIdentifier) {
                    self.askedForWindow.insert(bundleID)
                    self.lastAsked[bundleID] = Date()
                    self.requestNewWindows(of: app, count: 1)
                }
                let settled = !windows.isEmpty && (windows.count >= saved.count || steady >= 3)
                guard settled || (timedOut && !windows.isEmpty) else {
                    if timedOut { remaining[bundleID] = nil }
                    continue
                }
                let pid = app.processIdentifier
                let pairs = self.placeWindows(of: pid, saved: saved)
                if var applied = self.applied, applied.generation == generation {
                    applied.placed.removeAll { $0.app.processIdentifier == pid }
                    applied.placed += pairs.map { Placed(depth: applied.stack.firstIndex(of: $0.0) ?? 0, window: $0.1, app: app) }
                    self.applied = applied
                    if Date().timeIntervalSince(applied.at) < 3 {
                        // Soon enough to still be part of the same gesture: stack everything
                        // again, so the late windows sit where they belong and the layout's
                        // front window is the active one.
                        self.bringForward(applied.placed, generation: generation)
                    } else {
                        // Seconds later (an app that had to launch): its windows come to the
                        // front too, but without taking focus; the user may be typing by now.
                        self.raise(pairs.map(\.1).reversed())
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                    guard let self, generation == self.applyGeneration else { return }
                    self.placeWindows(of: pid, saved: saved)
                }
                remaining[bundleID] = nil
            }
            if !remaining.isEmpty {
                self.waitForWindows(remaining, generation: generation, deadline: deadline, lastCounts: counts)
            }
        }
    }

    /// Matches an app's current windows to its saved ones and places them. Returns what was
    /// placed, each with the saved window it stands for (in the saved, front-first order).
    @discardableResult
    private func placeWindows(of pid: pid_t, saved: [SavedWindow], unminimize: Bool = true) -> [(SavedWindow, AXWindow)] {
        var available = AXWindow.windows(of: pid).filter { $0.isStandardWindow && !$0.isFullScreen && (unminimize || !$0.isMinimized) }
        var pairs: [(SavedWindow, AXWindow)] = []
        var unmatched: [SavedWindow] = []
        // How far a window is from where a saved one belongs. A minimized window still reports
        // its old frame, so it only wins when no visible window is left to take the place.
        func cost(_ window: AXWindow, _ target: CGRect) -> CGFloat {
            distance(window.frame, target) + (window.isMinimized ? 1_000_000 : 0)
        }
        for window in saved {
            // Same title: of several (two Terminal windows both called "zsh"), the nearest
            // one, so windows that are already in place don't trade sides.
            let target = absoluteFrame(of: window)
            if let title = window.title, !title.isEmpty,
               let i = available.indices.filter({ available[$0].title == title }).min(by: { cost(available[$0], target) < cost(available[$1], target) }) {
                pairs.append((window, available.remove(at: i)))
            } else {
                unmatched.append(window)
            }
        }
        // Titles change (browser tabs, documents), so pair the rest by whichever window
        // is closest to where the saved one belongs.
        for saved in unmatched where !available.isEmpty {
            let target = absoluteFrame(of: saved)
            let index = available.indices.min { a, b in cost(available[a], target) < cost(available[b], target) }!
            pairs.append((saved, available.remove(at: index)))
        }
        for (savedWindow, window) in pairs {
            if unminimize && window.isMinimized { window.unminimize() }
            windowManager.place(window, relativeFrame: savedWindow.frame, displayID: savedWindow.displayID)
        }
        if !pairs.isEmpty {
            let name = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "?"
            Log.windows.info("Layout: placed \(pairs.count) window(s) of \(name, privacy: .public)")
        }
        return pairs
    }

    private func absoluteFrame(of saved: SavedWindow) -> CGRect {
        guard let screen = ScreenGeometry.screen(withID: saved.displayID) ?? NSScreen.main else { return .zero }
        let v = ScreenGeometry.axVisibleFrame(of: screen)
        return CGRect(x: v.minX + saved.frame.minX * v.width, y: v.minY + saved.frame.minY * v.height,
                      width: saved.frame.width * v.width, height: saved.frame.height * v.height)
    }

    private func distance(_ frame: CGRect?, _ target: CGRect) -> CGFloat {
        guard let f = frame else { return .greatestFiniteMagnitude }
        return abs(f.minX - target.minX) + abs(f.minY - target.minY) + abs(f.width - target.width) + abs(f.height - target.height)
    }

    /// For louver://layout/<name>. Case-insensitive.
    @discardableResult
    func apply(named name: String) -> Bool {
        guard let layout = settings.layouts.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return false }
        apply(layout)
        return true
    }

    // MARK: Displays

    private func screensChanged() {
        // Displays report in stages as they connect; wait for things to settle.
        pendingCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.applyForCurrentDisplays() }
        pendingCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    private func applyForCurrentDisplays() {
        let signature = Self.displaySignature()
        guard signature != lastSignature else { return }
        lastSignature = signature
        guard !settings.isPaused,
              let layout = settings.layouts.first(where: { $0.autoApply && $0.displaySignature == signature }) else { return }
        Log.windows.info("Displays changed: applying a saved layout automatically")
        apply(layout, automatic: true)
    }
}
