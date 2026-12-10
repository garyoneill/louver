import AppKit
import ApplicationServices

/// Thin wrapper around an AXUIElement that represents a window.
/// All frames are in AX coordinates (top-left origin; see ScreenGeometry).
struct AXWindow {
    let element: AXUIElement
    let pid: pid_t

    // MARK: Lookup

    /// The window shortcuts should act on: the frontmost app's focused window.
    ///
    /// Falls back to its main window, then to its topmost on-screen window. Electron apps
    /// (Discord, Slack, VS Code…) don't always report a focused window over Accessibility,
    /// but they do list their windows, and the window server knows which one is in front.
    static func focused() -> AXWindow? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, !isUnresponsive(pid) else { return nil }
        if let window = bestWindow(of: pid) { return window }
        // Louver itself in front with no window of its own (a link from Shortcuts or Raycast
        // activated it): act on the app that was in front before.
        if pid == ProcessInfo.processInfo.processIdentifier, let last = lastExternalPID, !isUnresponsive(last) {
            return bestWindow(of: last)
        }
        return nil
    }

    // MARK: Unresponsive apps

    /// Apps that recently failed to answer Accessibility at all (hung, or busy for longer than
    /// the timeout). Louver skips them for a few seconds instead of waiting on every call, so
    /// one frozen app can never make Louver itself feel frozen.
    private static var unresponsiveUntil: [pid_t: Date] = [:]

    static func isUnresponsive(_ pid: pid_t) -> Bool {
        guard let until = unresponsiveUntil[pid] else { return false }
        if until > Date() { return true }
        unresponsiveUntil[pid] = nil
        return false
    }

    /// Marks an app as hung, but only if the call really timed out. An app that has just
    /// launched also answers "cannot complete", straight away, because it isn't ready yet;
    /// shutting that one out for seconds would make its first shortcuts fail for no reason.
    static func markUnresponsive(_ pid: pid_t, askedAt: Date) {
        if Date().timeIntervalSince(askedAt) >= 1.0 { markUnresponsive(pid) }
    }

    static func markUnresponsive(_ pid: pid_t) {
        if unresponsiveUntil.count > 50 { unresponsiveUntil.removeAll() }
        unresponsiveUntil[pid] = Date().addingTimeInterval(4)
        Log.windows.error("App \(pid) isn't responding to Accessibility; skipping it for a few seconds")
    }

    /// Apps that were too busy to answer a *brief* question (a quarter of a second or so). Only
    /// the background questions skip them for a moment: Dim Other Windows' once-a-second look
    /// and the sweep of every window on screen. A shortcut still asks properly, with the full
    /// timeout, so a busy app is never shut out of snapping by something that ran behind it.
    private static var busyUntil: [pid_t: Date] = [:]

    private static func isBusy(_ pid: pid_t) -> Bool {
        guard let until = busyUntil[pid] else { return false }
        if until > Date() { return true }
        busyUntil[pid] = nil
        return false
    }

    /// Only when the wait really ran out: an app that has just launched answers "cannot
    /// complete" at once, and should be asked again next time.
    private static func markBusy(_ pid: pid_t, askedAt: Date, timeout: TimeInterval) {
        guard Date().timeIntervalSince(askedAt) >= timeout * 0.8 else { return }
        if busyUntil.count > 50 { busyUntil.removeAll() }
        busyUntil[pid] = Date().addingTimeInterval(3)
    }

    /// The window an app has focus on, asked briefly (for remembering which windows you've
    /// used, so it must never wait on a busy app).
    static func focusedWindow(of pid: pid_t) -> AXWindow? {
        guard !isUnresponsive(pid), pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, 0.25)
        guard let element: AXUIElement = axApp.value(kAXFocusedWindowAttribute) else { return nil }
        let window = AXWindow(element: element, pid: pid)
        return window.isStandardWindow ? window : nil
    }

    /// The frame of the window an app has focus on (a sheet counts as its window), asked
    /// briefly, and whether it's in full screen. For Dim Other Windows.
    static func focusedFrame(of pid: pid_t) -> (frame: CGRect, isFullScreen: Bool)? {
        guard !isUnresponsive(pid), !isBusy(pid) else { return nil }
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, 0.25)
        let asked = Date()
        var raw: CFTypeRef?
        var status = AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &raw)
        if status != .success || raw == nil {
            // No focused window reported (some apps): the main window is the next best answer.
            status = AXUIElementCopyAttributeValue(axApp, kAXMainWindowAttribute as CFString, &raw)
        }
        if status == .cannotComplete {
            // Busy for the whole quarter second: don't ask again (and wait again) for a few
            // seconds. Shortcuts are not affected: they ask for themselves.
            markBusy(pid, askedAt: asked, timeout: 0.25)
            return nil
        }
        guard status == .success, let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        var element = raw as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.25)
        if element.role == (kAXSheetRole as String), let parent: AXUIElement = element.value(kAXParentAttribute) {
            element = parent
            AXUIElementSetMessagingTimeout(element, 0.25)
        }
        let window = AXWindow(element: element, pid: pid)
        guard let frame = window.frame else { return nil }
        return (frame, window.isFullScreen)
    }

    private static func bestWindow(of pid: pid_t) -> AXWindow? {
        let axApp = AXUIElementCreateApplication(pid)
        // One cheap probe first: a hung app answers nothing, so don't make ten calls to find out.
        var probe: CFTypeRef?
        let asked = Date()
        switch AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &probe) {
        case .cannotComplete:
            markUnresponsive(pid, askedAt: asked)
            return nil
        case .success where probe != nil && CFGetTypeID(probe!) == AXUIElementGetTypeID():
            var element = probe as! AXUIElement
            // With a Save or Open sheet up, some apps report the sheet as the focused window.
            // The window to arrange is the one it's attached to.
            if element.role == (kAXSheetRole as String), let parent: AXUIElement = element.value(kAXParentAttribute) {
                element = parent
            }
            let window = AXWindow(element: element, pid: pid)
            if window.frame != nil { return window }
        default:
            break
        }
        for attribute in [kAXMainWindowAttribute] {
            if let element: AXUIElement = axApp.value(attribute) {
                let window = AXWindow(element: element, pid: pid)
                if window.frame != nil { return window }
            }
        }
        guard let elements: [AXUIElement] = axApp.value(kAXWindowsAttribute) else { return nil }
        // Read each frame once: it's a live call, and a window can close between two reads.
        let windows: [(window: AXWindow, frame: CGRect)] = elements.compactMap { element in
            let window = AXWindow(element: element, pid: pid)
            guard !window.isMinimized, let frame = window.frame else { return nil }
            return (window, frame)
        }
        // Window-server order is front to back; pick the first of this app's windows that
        // matches one of its Accessibility windows by frame.
        for bounds in onScreenBounds(of: pid) {
            if let match = windows.first(where: { $0.frame.isApproximately(bounds, tolerance: 2) }) { return match.window }
        }
        return windows.first { $0.window.isStandardWindow }?.window
    }

    /// This app's normal on-screen windows, front to back (AX coordinates).
    private static func onScreenBounds(of pid: pid_t) -> [CGRect] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return list.compactMap { info in
            guard (info[kCGWindowOwnerPID as String] as? pid_t) == pid, (info[kCGWindowLayer as String] as? Int) == 0,
                  !DimSheets.numbers.contains(info[kCGWindowNumber as String] as? Int ?? -1),
                  let b = info[kCGWindowBounds as String] as? [String: CGFloat] else { return nil }
            return CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
        }
    }

    /// The window under a screen point given in AX coordinates.
    static func at(axPoint point: CGPoint) -> AXWindow? {
        // Over a Dim Other Windows sheet, the window you see is the one beneath it.
        if !DimSheets.numbers.isEmpty, let topOwn = topWindowNumber(at: point, ownOnly: true),
           DimSheets.numbers.contains(topOwn) {
            return windowBeneathSheets(at: point)
        }
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success,
              var element = hit else { return nil }
        // The hit element is usually a button/text view deep inside the window; walk up to it.
        for _ in 0..<25 {
            if element.role == kAXWindowRole { return AXWindow(element: element, pid: element.pid) }
            if let window: AXUIElement = element.value(kAXWindowAttribute) { return AXWindow(element: window, pid: window.pid) }
            guard let parent: AXUIElement = element.value(kAXParentAttribute) else { return nil }
            element = parent
        }
        return nil
    }

    /// The topmost window at a point (AX coordinates): Louver's own, or anyone's.
    private static func topWindowNumber(at point: CGPoint, ownOnly: Bool) -> Int? {
        let own = ProcessInfo.processInfo.processIdentifier
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for info in list where (info[kCGWindowLayer as String] as? Int) == 0 {
            guard let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict), bounds.contains(point) else { continue }
            if ownOnly && (info[kCGWindowOwnerPID as String] as? pid_t) != own { return nil }   // someone else's is on top
            return info[kCGWindowNumber as String] as? Int
        }
        return nil
    }

    /// The first visible window under a point once the dim sheets are looked through, matched
    /// to its Accessibility window by frame. Nil if it's one of Louver's own windows.
    private static func windowBeneathSheets(at point: CGPoint) -> AXWindow? {
        let own = ProcessInfo.processInfo.processIdentifier
        let sheets = DimSheets.numbers
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for info in list where (info[kCGWindowLayer as String] as? Int) == 0 {
            guard (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict), bounds.contains(point) else { continue }
            if pid == own {
                if sheets.contains(info[kCGWindowNumber as String] as? Int ?? -1) { continue }
                return nil
            }
            guard !isUnresponsive(pid) else { return nil }
            return windows(of: pid).first { $0.frame?.isApproximately(bounds, tolerance: 4) ?? false }
        }
        return nil
    }

    // MARK: Attributes

    var position: CGPoint? {
        guard let value: AXValue = element.value(kAXPositionAttribute) else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value, .cgPoint, &point) ? point : nil
    }

    var size: CGSize? {
        guard let value: AXValue = element.value(kAXSizeAttribute) else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value, .cgSize, &size) ? size : nil
    }

    var frame: CGRect? {
        guard let position, let size else { return nil }
        return CGRect(origin: position, size: size)
    }

    @discardableResult
    func setPosition(_ point: CGPoint) -> Bool {
        var p = point
        guard let value = AXValueCreate(.cgPoint, &p) else { return false }
        return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value) == .success
    }

    @discardableResult
    func setSize(_ size: CGSize) -> Bool {
        var s = size
        guard let value = AXValueCreate(.cgSize, &s) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value) == .success
    }

    /// Non-resizable windows (e.g. many dialogs, System Settings) report a non-settable size.
    var isResizable: Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, kAXSizeAttribute as CFString, &settable) == .success && settable.boolValue
    }

    var isMovable: Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, kAXPositionAttribute as CFString, &settable) == .success && settable.boolValue
    }

    var subrole: String? { element.value(kAXSubroleAttribute) }

    /// Every normal window on screen right now, front to back, across all displays, with its
    /// frame. Order comes from the window server; each is matched to its Accessibility window
    /// by frame. Apps that don't answer quickly are skipped, so one busy app can't stall this.
    static func visibleWindows(excluding excludedBundleIDs: Set<String> = []) -> [(window: AXWindow, frame: CGRect)] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var byApp: [pid_t: [(window: AXWindow, frame: CGRect)]] = [:]
        var skipped = Set<pid_t>()
        var result: [(window: AXWindow, frame: CGRect)] = []

        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID, !skipped.contains(pid),
                  let b = info[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let bounds = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            guard bounds.width > 100, bounds.height > 100 else { continue }
            // Some apps keep a window "open" far off screen. Only windows you can actually see
            // (at least half of them on a display) count.
            guard NSScreen.screens.contains(where: {
                let overlap = ScreenGeometry.axFrame(of: $0).intersection(bounds)
                return !overlap.isNull && overlap.width * overlap.height >= bounds.width * bounds.height / 2
            }) else { continue }

            if byApp[pid] == nil {
                if isUnresponsive(pid) || isBusy(pid) || excludedBundleIDs.contains(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "") {
                    skipped.insert(pid)
                    continue
                }
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.35)
                let asked = Date()
                var raw: CFTypeRef?
                let status = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &raw)
                // The short timeout here is only for this sweep: an app that's merely busy is
                // skipped, not written off. One that used up the whole wait (hung, or stopped
                // in a debugger) is left out of the next few sweeps, so it costs that wait once
                // and not on every snap.
                guard status == .success, let elements = raw as? [AXUIElement] else {
                    if status == .cannotComplete { markBusy(pid, askedAt: asked, timeout: 0.35) }
                    skipped.insert(pid); continue
                }
                byApp[pid] = elements.compactMap { element in
                    let window = AXWindow(element: element, pid: pid)
                    guard window.isStandardWindow, !window.isMinimized, !window.isFullScreen, let frame = window.frame else { return nil }
                    return (window, frame)
                }
            }
            if let i = byApp[pid]?.firstIndex(where: { $0.frame.isApproximately(bounds, tolerance: 4) }) {
                result.append(byApp[pid]!.remove(at: i))
            }
        }
        return result
    }

    /// Brings this window (and its app) to the front.
    func focus() {
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        NSRunningApplication(processIdentifier: pid)?.activate()
    }

    /// All windows of an app.
    static func windows(of pid: pid_t) -> [AXWindow] {
        guard !isUnresponsive(pid) else { return [] }
        let app = AXUIElementCreateApplication(pid)
        var raw: CFTypeRef?
        let asked = Date()
        let status = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &raw)
        // A hung app: remember it, so callers that poll don't wait on it again and again.
        if status == .cannotComplete { markUnresponsive(pid, askedAt: asked) }
        guard status == .success, let elements = raw as? [AXUIElement] else { return [] }
        return elements.map { AXWindow(element: $0, pid: pid) }
    }

    /// The last app other than Louver that was in front, for louver:// links opened by a
    /// launcher that briefly brings Louver forward.
    static var lastExternalPID: pid_t?

    /// True for normal document/app windows; false for sheets, popovers, floating panels.
    var isStandardWindow: Bool { subrole == kAXStandardWindowSubrole }

    /// Native macOS full-screen windows live in their own Space and can't be moved.
    var isFullScreen: Bool { (element.value("AXFullScreen") as Bool?) ?? false }

    var isMinimized: Bool { (element.value(kAXMinimizedAttribute) as Bool?) ?? false }

    var title: String? { element.value(kAXTitleAttribute) }

    var bundleIdentifier: String? { NSRunningApplication(processIdentifier: pid)?.bundleIdentifier }
}

/// Hashable identity for a window, so we can remember per-window state (restore frames, cycling).
struct WindowKey: Hashable {
    let element: AXUIElement
    static func == (lhs: WindowKey, rhs: WindowKey) -> Bool { CFEqual(lhs.element, rhs.element) }
    func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
}

extension AXUIElement {
    /// Typed attribute read. Returns nil on any AX error or type mismatch.
    func value<T>(_ attribute: String) -> T? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, attribute as CFString, &raw) == .success, let raw else { return nil }
        // CF types (AXUIElement, AXValue) can't be conditionally cast with `as?`; check the type ID.
        if T.self == AXUIElement.self {
            return CFGetTypeID(raw) == AXUIElementGetTypeID() ? (raw as! T) : nil
        }
        if T.self == AXValue.self {
            return CFGetTypeID(raw) == AXValueGetTypeID() ? (raw as! T) : nil
        }
        return raw as? T
    }

    var role: String? { value(kAXRoleAttribute) }

    var pid: pid_t {
        var pid: pid_t = 0
        AXUIElementGetPid(self, &pid)
        return pid
    }
}

/// The window numbers of Dim Other Windows' sheets (see FocusDimmer), so lookups "under the
/// pointer" can see through them. Safe to read from any thread.
enum DimSheets {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var current: Set<Int> = []

    static var numbers: Set<Int> {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    static func set(_ numbers: Set<Int>) {
        lock.lock(); current = numbers; lock.unlock()
    }
}
