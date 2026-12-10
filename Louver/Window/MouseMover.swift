import AppKit
import ApplicationServices

/// Moves and resizes windows with the mouse while the snapping key is held:
/// drag anywhere in a window to move it, right-drag to resize it from the nearest corner.
/// A window moved this way snaps at the screen's edges and corners exactly as one dragged by
/// its title bar does (see DragSnapController).
///
/// The event tap reports the drag (and keeps those clicks from the app underneath); this
/// writes the new frame over Accessibility, at most once per display frame.
@MainActor
final class MouseMover {
    private let settings: AppSettings
    /// Drag to Snap, which shows the preview and snaps a moved window when it's let go.
    weak var dragSnap: DragSnapController?

    private struct Session {
        let window: AXWindow
        let gesture: MouseGesture
        /// Where the pointer was, and where the window was, when the drag began (or when a
        /// snapped window went back to its own size under the pointer).
        var start: CGPoint
        var frame: CGRect
        /// Resizing: which corner follows the cursor.
        let fromLeft: Bool, fromTop: Bool
        /// Moving: the pointer has really travelled, so Drag to Snap has been told.
        var carrying = false
    }
    /// How far the pointer travels before a press counts as a drag, as for a title-bar drag.
    private let carryThreshold: CGFloat = 8
    private var session: Session?
    private var pending: CGPoint?
    private var flushScheduled = false
    private var failures = 0
    private var lastWrite: TimeInterval = 0
    private let interval: TimeInterval = 1.0 / 60
    private let minimumSize = CGSize(width: 160, height: 100)

    init(settings: AppSettings) {
        self.settings = settings
    }

    func handle(_ drag: MouseDrag) {
        switch drag {
        case let .began(gesture, point):
            begin(gesture, at: point)
        case let .moved(point):
            pending = point
            scheduleFlush()
        case .ended:
            flush()
            if let session {
                Log.windows.info("Mouse \(session.gesture == .move ? "move" : "resize", privacy: .public) → \(session.window.bundleIdentifier ?? "?", privacy: .public)")
                // Let go at a screen edge or corner: it snaps there, as a title-bar drag would.
                if session.carrying { dragSnap?.carryEnded() }
            }
            session = nil
        }
    }

    private func begin(_ gesture: MouseGesture, at point: CGPoint) {
        session = nil
        pending = nil
        guard let window = AXWindow.at(axPoint: point), !AXWindow.isUnresponsive(window.pid),
              window.isStandardWindow, !window.isFullScreen,
              !settings.isExcluded(bundleID: window.bundleIdentifier), let frame = window.frame else {
            NSSound.beep()
            return
        }
        if gesture == .resize && !window.isResizable || gesture == .move && !window.isMovable {
            NSSound.beep()
            return
        }
        // Bring the window forward, as dragging it by its title bar would.
        AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
        failures = 0
        session = Session(window: window, gesture: gesture, start: point, frame: frame,
                          fromLeft: point.x < frame.midX, fromTop: point.y < frame.midY)
    }

    private func scheduleFlush() {
        guard !flushScheduled else { return }
        flushScheduled = true
        let wait = max(0, interval - (ProcessInfo.processInfo.systemUptime - lastWrite))
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            self?.flushScheduled = false
            self?.flush()
        }
    }

    private func flush() {
        guard var s = session, let point = pending else { return }
        pending = nil
        lastWrite = ProcessInfo.processInfo.systemUptime
        var dx = point.x - s.start.x, dy = point.y - s.start.y

        switch s.gesture {
        case .move:
            if !s.carrying, hypot(dx, dy) >= carryThreshold {
                // It's a drag, not a click with a slip: from here Drag to Snap follows along.
                s.carrying = true
                if dragSnap?.carryBegan(s.window, frame: s.frame, cursor: point) == true, let size = s.window.size {
                    // The window was one of Louver's snaps and has gone back to its own size.
                    // Keep the pointer on the same spot of it, across and down, and carry on from there.
                    let across = (s.start.x - s.frame.minX) / max(s.frame.width, 1)
                    let down = (s.start.y - s.frame.minY) / max(s.frame.height, 1)
                    s.frame = CGRect(x: (point.x - across * size.width).rounded(), y: (point.y - down * size.height).rounded(),
                                     width: size.width, height: size.height)
                    s.start = point
                    dx = 0; dy = 0
                }
                session = s
            }
            let moved = s.window.setPosition(CGPoint(x: (s.frame.minX + dx).rounded(), y: (s.frame.minY + dy).rounded()))
            if s.carrying { dragSnap?.carryMoved() }
            if moved {
                failures = 0
            } else {
                // The app stopped answering (three writes in a row): stop writing to it 60
                // times a second, and take the snap preview down with the drag.
                failures += 1
                if failures >= 3 {
                    AXWindow.markUnresponsive(s.window.pid)
                    if s.carrying { dragSnap?.carryAbandoned() }
                    session = nil
                }
            }
        case .resize:
            let target = s.frame.resizedFromCorner(dx: dx, dy: dy, fromLeft: s.fromLeft, fromTop: s.fromTop, minimum: minimumSize)
            guard s.fromLeft || s.fromTop else { s.window.setSize(target.size); break }
            // From the left/top: move and resize together so the far edge stays put. If the app
            // clamps the size (a minimum or maximum), re-anchor on the fixed corner.
            s.window.setPosition(target.origin)
            s.window.setSize(target.size)
            if let actual = s.window.size, !(abs(actual.width - target.width) <= 1 && abs(actual.height - target.height) <= 1) {
                s.window.setPosition(CGPoint(x: s.fromLeft ? s.frame.maxX - actual.width : s.frame.minX,
                                             y: s.fromTop ? s.frame.maxY - actual.height : s.frame.minY))
            }
        }
    }
}
