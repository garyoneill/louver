import AppKit
import ApplicationServices
import Combine

/// Dim Other Windows: everything except the window you're in fades back a little, so the one
/// you're working in stands out.
///
/// How it works: one dark, see-through sheet per display, kept directly *below* the window you
/// are in. Anything under the sheet (other windows, the desktop) looks dimmed; the menu bar,
/// the Dock and the window you're in sit above it. The sheet ignores the mouse, so a click on
/// a dimmed window goes straight to that window, which comes forward, and the sheet follows.
@MainActor
final class FocusDimmer {
    private let settings: AppSettings
    private var sheets: [NSWindow] = []
    private var running = false
    private var subscriptions = Set<AnyCancellable>()
    private var workspaceObservers: [NSObjectProtocol] = []
    private var screenObserver: NSObjectProtocol?
    private var ownWindowObservers: [NSObjectProtocol] = []
    private var axObserver: AXObserver?
    private var observedPID: pid_t?
    private var safetyTimer: Timer?
    private var pendingRefresh = false
    /// The window the sheets were last placed under, and whether they were showing.
    private var placedUnder: Int?

    init(settings: AppSettings) {
        self.settings = settings
        settings.$dimInactiveWindows.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.update() }
        }.store(in: &subscriptions)
        settings.$dimAmount.dropFirst().sink { [weak self] amount in
            DispatchQueue.main.async { self?.applyAmount(amount, animated: false) }
        }.store(in: &subscriptions)
    }

    /// Louver's services are on (allowed, not paused): dim if the setting is on.
    var isAllowed = false { didSet { update() } }

    private func update() {
        if isAllowed && settings.dimInactiveWindows { start() } else { stop() }
    }

    // MARK: Start and stop

    private func start() {
        guard !running else { return }
        running = true
        buildSheets()
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.frontAppChanged() }
            },
            center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleRefresh() }
            },
            center.addObserver(forName: NSWorkspace.didHideApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleRefresh() }
            },
            center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleRefresh() }
            },
        ]
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.running else { return }
                self.buildSheets()
                self.refresh()
            }
        }
        // Louver's own windows (Settings, About, the welcome tour) opening, closing or taking
        // focus: no Accessibility notification covers those.
        ownWindowObservers = [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification,
                              NSWindow.didMiniaturizeNotification, NSWindow.didResignKeyNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, let window = note.object as? NSWindow, !self.sheets.contains(window) else { return }
                    self.scheduleRefresh()
                }
            }
        }
        // A safety net for anything the notifications miss (a window closed in the background,
        // an app that doesn't announce focus changes). Cheap: one window-list read a second.
        safetyTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        frontAppChanged()
        Log.windows.info("Dim Other Windows on")
    }

    private func stop() {
        guard running else { return }
        running = false
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceObservers = []
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        ownWindowObservers.forEach { NotificationCenter.default.removeObserver($0) }
        ownWindowObservers = []
        safetyTimer?.invalidate()
        safetyTimer = nil
        stopObservingApp()
        placedUnder = nil
        let leaving = sheets
        sheets = []
        DimSheets.set([])
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            leaving.forEach { $0.animator().alphaValue = 0 }
        }, completionHandler: {
            leaving.forEach { $0.orderOut(nil) }
        })
        Log.windows.info("Dim Other Windows off")
    }

    // MARK: Sheets

    private func buildSheets() {
        sheets.forEach { $0.orderOut(nil) }
        sheets = NSScreen.screens.map { screen in
            let sheet = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            sheet.isOpaque = false
            sheet.backgroundColor = .black
            sheet.alphaValue = 0
            sheet.hasShadow = false
            sheet.ignoresMouseEvents = true
            sheet.isReleasedWhenClosed = false
            sheet.animationBehavior = .none
            sheet.level = .normal
            // On every desktop, out of Mission Control, the window cycle and the Window menu.
            sheet.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenNone]
            sheet.isExcludedFromWindowsMenu = true
            // Not hidden by Hide Others (⌥⌘H) or Louver › Hide, or dimming would quietly stop.
            sheet.canHide = false
            // Kept out of screen sharing and window captures where macOS allows it.
            sheet.sharingType = .none
            sheet.setAccessibilityElement(false)
            sheet.setFrame(screen.frame, display: false)
            return sheet
        }
        DimSheets.set(Set(sheets.map(\.windowNumber)))
        placedUnder = nil
    }

    private func applyAmount(_ amount: Double, animated: Bool) {
        guard running, placedUnder != nil else { return }
        let alpha = CGFloat(min(max(amount, 0.05), 0.8))
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.2 : 0
            sheets.forEach { $0.animator().alphaValue = alpha }
        }
    }

    // MARK: Following focus

    private func frontAppChanged() {
        guard running else { return }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        observe(front)
        // Louver itself coming forward lifts the sheets above everything: put them back at
        // once, not after the usual short wait, so the screen never blinks dark.
        if front == ProcessInfo.processInfo.processIdentifier { refresh() } else { scheduleRefresh() }
    }

    /// Coalesces bursts of notifications (an app activating sends several) into one refresh.
    private func scheduleRefresh() {
        guard running, !pendingRefresh else { return }
        pendingRefresh = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self else { return }
            self.pendingRefresh = false
            self.refresh()
        }
    }

    /// Puts the sheets directly under the window you're in, or fades them out when there's
    /// nothing to focus on (the desktop, a full-screen window, an app with no window).
    private func refresh() {
        guard running else { return }
        // An app that wasn't ready to be observed when it came forward (it was still launching)
        // is tried again here.
        if let front = NSWorkspace.shared.frontmostApplication?.processIdentifier, front != observedPID {
            observe(front)
        }
        guard let target = Self.focusedWindowNumber() else {
            if placedUnder != nil {
                placedUnder = nil
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.2
                    sheets.forEach { $0.animator().alphaValue = 0 }
                }
            }
            return
        }
        let wasHidden = placedUnder == nil
        // Re-placing every time is cheap and also fixes the order if something else moved it.
        for sheet in sheets { sheet.order(.below, relativeTo: target) }
        placedUnder = target
        if wasHidden { applyAmount(settings.dimAmount, animated: true) }
    }

    /// The window-server number of the window you're in: the frontmost app's focused window
    /// (a sheet or dialog counts as the window it belongs to, so that window isn't dimmed).
    private static func focusedWindowNumber() -> Int? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        let own = ProcessInfo.processInfo.processIdentifier
        func candidates(of pid: pid_t) -> [(number: Int, bounds: CGRect)] {
            list.compactMap { info in
                guard (info[kCGWindowOwnerPID as String] as? pid_t) == pid, (info[kCGWindowLayer as String] as? Int) == 0,
                      (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                      let number = info[kCGWindowNumber as String] as? Int, !DimSheets.numbers.contains(number),
                      let dict = info[kCGWindowBounds as String] as? NSDictionary,
                      let bounds = CGRect(dictionaryRepresentation: dict), bounds.width > 60, bounds.height > 60 else { return nil }
                return (number, bounds)
            }
        }
        var pid = app.processIdentifier
        var found = candidates(of: pid)
        if pid == own {
            // Louver in front with a window of its own (Settings, About): that's the one.
            if let key = NSApp.keyWindow, found.contains(where: { $0.number == key.windowNumber }) { return key.windowNumber }
            if let first = found.first { return first.number }
            // In front with no window (its Dock icon, a link): keep the focus on the app you
            // were using.
            guard let last = AXWindow.lastExternalPID else { return nil }
            pid = last
            found = candidates(of: pid)
        }
        guard let top = found.first else { return nil }
        guard let focus = AXWindow.focusedFrame(of: pid) else {
            // Accessibility can't say: of the app's top few windows, the biggest is the real
            // one (small ones on top are floating controls and overlays).
            return found.prefix(3).max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }?.number
        }
        if focus.isFullScreen { return nil }
        return found.first(where: { $0.bounds.isApproximately(focus.frame, tolerance: 4) })?.number
            ?? found.prefix(3).max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }?.number
            ?? top.number
    }

    // MARK: Accessibility notifications from the front app

    private func observe(_ pid: pid_t?) {
        guard pid != observedPID else { return }
        stopObservingApp()
        guard let pid, pid != ProcessInfo.processInfo.processIdentifier, !AXWindow.isUnresponsive(pid) else { return }
        var observer: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let dimmer = Unmanaged<FocusDimmer>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { dimmer.scheduleRefresh() }
        }
        guard AXObserverCreate(pid, callback, &observer) == .success, let observer else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        var added = 0
        for name in [kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification, kAXWindowCreatedNotification,
                     kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification, kAXApplicationHiddenNotification] {
            let status = AXObserverAddNotification(observer, app, name as CFString, refcon)
            if status == .success || status == .notificationAlreadyRegistered { added += 1 }
            if status == .cannotComplete { break }   // busy or still launching: try again on a later refresh
        }
        // Nothing registered: the app isn't ready yet. Leave observedPID unset so it's retried.
        guard added > 0 else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        axObserver = observer
        observedPID = pid
    }

    private func stopObservingApp() {
        if let axObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(axObserver), .defaultMode)
        }
        axObserver = nil
        observedPID = nil
    }
}
