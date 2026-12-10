import AppKit

/// Screen regions that trigger a snap when a window is dropped there.
enum SnapZone: Equatable {
    case left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight
    /// The bottom edge of a landscape display, split in three (as in Magnet).
    case bottomLeftThird, bottomCenterThird, bottomRightThird

    var action: WindowAction {
        switch self {
        case .left: return .leftHalf
        case .right: return .rightHalf
        case .top: return .fill          // top edge fills the visible screen (not macOS full screen)
        case .bottom: return .bottomHalf
        case .bottomLeftThird: return .leftThird
        case .bottomCenterThird: return .centerThird
        case .bottomRightThird: return .rightThird
        case .topLeft: return .topLeft
        case .topRight: return .topRight
        case .bottomLeft: return .bottomLeft
        case .bottomRight: return .bottomRight
        }
    }

    /// Size of the corner hot area along each edge. Corners are easy targets for the mouse,
    /// but a little slack along the edge makes them forgiving.
    static let cornerLength: CGFloat = 30

    /// Which zone (if any) a Cocoa-space point is in. `margin` is how close to an edge counts.
    static func zone(at p: CGPoint, in frame: CGRect, margin: CGFloat) -> SnapZone? {
        let corner = max(cornerLength, margin)
        // The cursor can rest on the last pixel row/column, i.e. maxX - 1 / maxY - 1.
        let nearLeft = p.x <= frame.minX + margin
        let nearRight = p.x >= frame.maxX - 1 - margin
        let nearBottom = p.y <= frame.minY + margin
        let nearTop = p.y >= frame.maxY - 1 - margin
        let inLeftCorner = p.x <= frame.minX + corner
        let inRightCorner = p.x >= frame.maxX - 1 - corner
        let inBottomCorner = p.y <= frame.minY + corner
        let inTopCorner = p.y >= frame.maxY - 1 - corner

        if (nearLeft && inTopCorner) || (nearTop && inLeftCorner) { return .topLeft }
        if (nearRight && inTopCorner) || (nearTop && inRightCorner) { return .topRight }
        if (nearLeft && inBottomCorner) || (nearBottom && inLeftCorner) { return .bottomLeft }
        if (nearRight && inBottomCorner) || (nearBottom && inRightCorner) { return .bottomRight }
        if nearLeft { return .left }
        if nearRight { return .right }
        if nearTop { return .top }
        if nearBottom {
            // Landscape displays: the bottom edge snaps to thirds. Portrait displays stack
            // thirds vertically, so their bottom edge keeps the bottom half.
            guard frame.width >= frame.height else { return .bottom }
            let third = frame.width / 3
            if p.x < frame.minX + third { return .bottomLeftThird }
            if p.x < frame.minX + 2 * third { return .bottomCenterThird }
            return .bottomRightThird
        }
        return nil
    }
}

/// Watches global mouse events to detect a window being dragged by its title bar, shows a
/// preview when the cursor reaches a screen edge, and snaps the window on release.
///
/// Detection asks the *window server* where the window is (CGWindowList), not the app:
/// Chromium/Electron apps (Brave, Discord, Slack…) often don't update their Accessibility
/// position until a drag ends, but the window server always knows the live position.
///  • mouse down: note the window under the cursor (one cheap window-list query);
///  • first drag events: if that window's origin moves while its size stays the same, it's
///    a title-bar drag; if its size changes it's a resize; if it never moves (selecting
///    text, dragging a file) nothing happens;
///  • while dragging: only cheap mouse-position math runs.
@MainActor
final class DragSnapController {
    private let settings: AppSettings
    private let windowManager: WindowManager
    private let preview = SnapPreviewWindow()
    private var monitor: Any?

    /// The window under the mouse at mouse-down, as the window server sees it.
    private struct Grabbed {
        let windowID: CGWindowID
        let pid: pid_t
        let bounds: CGRect   // AX/CG coordinates (top-left origin)
    }

    private enum State {
        case idle
        case pending(start: CGPoint, grabbed: Grabbed, lastCheck: TimeInterval)
        case dragging(window: AXWindow, initialFrame: CGRect)
        case ignoring
    }
    private var state: State = .idle
    private var currentZone: SnapZone?
    private var currentScreen: NSScreen?

    private let checkInterval: TimeInterval = 0.015
    /// Stop checking a drag that hasn't moved its window after this much mouse travel.
    private let giveUpDistance: CGFloat = 400

    init(settings: AppSettings, windowManager: WindowManager) {
        self.settings = settings
        self.windowManager = windowManager
    }

    func start() {
        guard monitor == nil else { return }
        // Global monitors receive events destined for other apps (our own windows are
        // excluded, which is what we want). They observe only; they can't block events.
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        reset()
    }

    private func reset() {
        state = .idle
        cancelDwell()
        currentZone = nil
        currentScreen = nil
        preview.hide()
    }

    private func handle(_ event: NSEvent) {
        guard settings.dragSnapEnabled, !settings.isPaused else {
            if case .idle = state {} else { reset() }
            return
        }
        switch event.type {
        case .leftMouseDown:
            reset()
            let start = NSEvent.mouseLocation
            if let grabbed = Self.windowUnder(ScreenGeometry.flip(start)) {
                state = .pending(start: start, grabbed: grabbed, lastCheck: 0)
            } else {
                state = .ignoring
            }
        case .leftMouseDragged:
            dragged()
        case .leftMouseUp:
            released()
        default:
            break
        }
    }

    private func dragged() {
        let mouse = NSEvent.mouseLocation
        switch state {
        case .idle, .ignoring:
            return

        case let .pending(start, grabbed, lastCheck):
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastCheck >= checkInterval else { return }
            guard let bounds = Self.bounds(of: grabbed.windowID) else { state = .ignoring; return }

            let moved = abs(bounds.minX - grabbed.bounds.minX) > 1 || abs(bounds.minY - grabbed.bounds.minY) > 1
            let resized = abs(bounds.width - grabbed.bounds.width) > 1 || abs(bounds.height - grabbed.bounds.height) > 1
            // A click with a slight slip moves a window a pixel or two. That isn't a drag yet:
            // wait until the pointer has really travelled, or a snapped window would pop back
            // to its old size just from being clicked.
            let travelled = hypot(mouse.x - start.x, mouse.y - start.y)
            if resized {
                state = .ignoring                              // edge/corner resize, not a move
            } else if moved && travelled >= 8 {
                guard let window = axWindow(for: grabbed, at: mouse, live: bounds) else {
                    Log.windows.debug("Drag: moving window has no usable Accessibility window; ignored")
                    state = .ignoring
                    return
                }
                Log.windows.debug("Drag: \(window.bundleIdentifier ?? "?", privacy: .public) window is being dragged")
                // A window Louver snapped returns to its own size as it's pulled away, under
                // the cursor, the way macOS tiling does. Restore then still knows that size.
                let restored = windowManager.unsnapForDrag(window, snappedFrame: grabbed.bounds, liveFrame: bounds,
                                                           cursor: ScreenGeometry.flip(mouse))
                state = .dragging(window: window, initialFrame: restored ?? grabbed.bounds)
                updateZone(at: mouse)
            } else if !moved && travelled > giveUpDistance {
                state = .ignoring                              // dragging inside the window's content
            } else {
                state = .pending(start: start, grabbed: grabbed, lastCheck: now)
            }

        case .dragging:
            updateZone(at: mouse)
        }
    }

    /// The Accessibility window for the grabbed window, checked as snappable.
    ///
    /// Looked up under the pointer *now* (it's in the title bar being dragged) and checked
    /// against where the window server says the dragged window is. Looking under the point
    /// where the drag began finds whatever has since been uncovered there, which on a fast
    /// drag is the window behind.
    private func axWindow(for grabbed: Grabbed, at mouse: CGPoint, live: CGRect) -> AXWindow? {
        guard !AXWindow.isUnresponsive(grabbed.pid) else { return nil }
        func isIt(_ window: AXWindow) -> Bool {
            guard let frame = window.frame else { return false }
            return frame.isApproximately(live, tolerance: 8) || frame.isApproximately(grabbed.bounds, tolerance: 4)
        }
        let candidate: AXWindow? = {
            if let hit = AXWindow.at(axPoint: ScreenGeometry.flip(mouse)), hit.pid == grabbed.pid, isIt(hit) { return hit }
            // Fall back to the app's window whose frame matches what the window server reported.
            return AXWindow.windows(of: grabbed.pid).first(where: isIt)
        }()
        guard let window = candidate, !settings.isExcluded(bundleID: window.bundleIdentifier),
              window.isStandardWindow, !window.isFullScreen, window.isMovable else { return nil }
        return window
    }

    /// A zone waiting out its pause on an edge shared with another display.
    private var dwell: (zone: SnapZone, screen: NSScreen)?
    private var dwellGeneration = 0

    private func cancelDwell() {
        dwell = nil
        dwellGeneration += 1
    }

    /// Whether the pointer is at an edge with another display on the far side of it.
    private func isAtSeam(_ p: CGPoint, on screen: NSScreen) -> Bool {
        let reach = CGFloat(settings.edgeMargin) + 4
        let probes = [CGPoint(x: p.x - reach, y: p.y), CGPoint(x: p.x + reach, y: p.y),
                      CGPoint(x: p.x, y: p.y - reach), CGPoint(x: p.x, y: p.y + reach)]
        return probes.contains { probe in NSScreen.screens.contains { $0 != screen && $0.frame.contains(probe) } }
    }

    private func updateZone(at mouse: CGPoint) {
        guard case .dragging = state else { return }
        let screen = ScreenGeometry.screen(containingCocoaPoint: mouse)
        let zone = screen.flatMap { SnapZone.zone(at: mouse, in: $0.frame, margin: CGFloat(settings.edgeMargin)) }
        // The edge between two displays is crossed every time a window is carried from one to
        // the other. There, a zone only counts once the pointer has rested on it for a moment,
        // so passing through shows nothing and letting go mid-crossing doesn't snap.
        if let zone, let screen, !(zone == currentZone && screen == currentScreen), isAtSeam(mouse, on: screen) {
            if let dwell, dwell.zone == zone, dwell.screen == screen { return }   // still resting there
            cancelDwell()
            dwell = (zone, screen)
            let generation = dwellGeneration
            if currentZone != nil { show(nil, on: nil) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.dwellGeneration == generation, let rested = self.dwell else { return }
                self.dwell = nil
                self.show(rested.zone, on: rested.screen)
            }
            return
        }
        cancelDwell()
        guard zone != currentZone || screen != currentScreen else { return }
        show(zone, on: screen)
    }

    private func show(_ zone: SnapZone?, on screen: NSScreen?) {
        guard case let .dragging(window, _) = state else { return }
        currentZone = zone
        currentScreen = screen

        if let zone, let screen, let axFrame = windowManager.previewFrame(for: zone.action, window: window, on: screen) {
            // A light tick on Force Touch trackpads as the window finds a spot.
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            preview.show(cocoaFrame: ScreenGeometry.flip(axFrame))
        } else {
            preview.hide()
        }
    }

    private func released() {
        defer { reset() }
        guard case let .dragging(window, initialFrame) = state, let zone = currentZone, let screen = currentScreen else { return }
        preview.hide(animated: false)
        Log.windows.info("Drag to snap: \(zone.action.rawValue, privacy: .public) → \(window.bundleIdentifier ?? "?", privacy: .public)")
        // Let the app finish processing its own mouse-up (ending the drag) before we move it.
        let snapAction = zone.action
        DispatchQueue.main.async { [windowManager] in
            windowManager.perform(snapAction, on: window, screen: screen, allowCycling: false, originalFrame: initialFrame, assist: true)
        }
    }

    // MARK: Carried with the mouse trigger held (MouseMover)

    /// A window picked up with the mouse trigger held is treated like one dragged by its title
    /// bar: the same zones, the same preview, the same snap when it's let go. (Those drags
    /// never reach the monitor above: the listener keeps them from the app underneath.)
    /// Returns true if the window was one of Louver's snaps and has gone back to its own size.
    func carryBegan(_ window: AXWindow, frame: CGRect, cursor: CGPoint) -> Bool {
        reset()
        guard settings.dragSnapEnabled, !settings.isPaused else { return false }
        let restored = windowManager.unsnapForDrag(window, snappedFrame: frame, liveFrame: frame, cursor: cursor)
        state = .dragging(window: window, initialFrame: restored ?? frame)
        updateZone(at: NSEvent.mouseLocation)
        return restored != nil
    }

    func carryMoved() {
        guard settings.dragSnapEnabled, !settings.isPaused else { reset(); return }
        updateZone(at: NSEvent.mouseLocation)
    }

    /// The drag stopped without a release (its app stopped answering): nothing snaps.
    func carryAbandoned() { reset() }

    func carryEnded() {
        released()
    }

    // MARK: Window server queries

    /// The front-most normal window under a point (AX coordinates), excluding Louver's own.
    private static func windowUnder(_ point: CGPoint) -> Grabbed? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        for info in list {   // front to back
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let rect = bounds(from: info), rect.contains(point) else { continue }
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let number = info[kCGWindowNumber as String] as? Int else { return nil }
            if pid == ownPID && DimSheets.numbers.contains(number) { continue }   // look through Dim Other Windows
            guard pid != ownPID else { return nil }
            return Grabbed(windowID: CGWindowID(number), pid: pid, bounds: rect)
        }
        return nil
    }

    /// Live bounds of one window from the window server (AX coordinates).
    private static func bounds(of windowID: CGWindowID) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]],
              let info = list.first else { return nil }
        return bounds(from: info)
    }

    private static func bounds(from info: [String: Any]) -> CGRect? {
        guard let b = info[kCGWindowBounds as String] as? [String: CGFloat] else { return nil }
        return CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
    }
}
