import AppKit
import ApplicationServices

/// Moves and resizes windows through the Accessibility API: snapping, size cycling,
/// Restore, and moving between displays.
@MainActor
final class WindowManager {
    private let settings: AppSettings

    /// Frame a window had before Louver first snapped it (for Restore).
    private var restoreFrames: [WindowKey: CGRect] = [:]
    /// Every frame Louver moved each window away from, newest last (up to 10), so Restore can
    /// step back one move at a time — like Undo for window positions.
    private var history: [WindowKey: [CGRect]] = [:]
    private static let historyLimit = 10
    /// One Split or Tile press, for Undo: every window it arranged, and the ones it actually
    /// moved (a window already in its place has nothing of its own to undo).
    private struct UndoGroup {
        var members: Set<WindowKey>
        var moved: [AXWindow]
        /// A Larger or Smaller press that took the window beside it along (linked resizing).
        var linked = false
    }
    /// Split and Tile presses that Undo can take back as one, newest last: Tile, then a
    /// rotate, then Undo, Undo walks every window back through both.
    private var groupUndo: [UndoGroup] = []

    /// A window no longer belongs to any Split or Tile it was part of (it was moved or undone
    /// on its own since), so a later group Undo leaves it alone.
    private func dropFromGroups(_ key: WindowKey) {
        groupUndo = groupUndo.compactMap { group in
            var group = group
            group.members.remove(key)
            group.moved.removeAll { WindowKey(element: $0.element) == key }
            return group.members.isEmpty ? nil : group
        }
    }

    /// Windows in the order you last used them, newest first. The window server's stacking
    /// order isn't enough: switching to an app brings all its windows forward, so its other
    /// windows would look more recent than the app you just came from.
    private var focusOrder: [WindowKey] = []

    /// Notes that a window has just been in use (an app came forward, an app was left, or
    /// Louver arranged it).
    func noteFocused(_ window: AXWindow?) {
        guard let window else { return }
        let key = WindowKey(element: window.element)
        focusOrder.removeAll { $0 == key }
        focusOrder.insert(key, at: 0)
        if focusOrder.count > 40 { focusOrder.removeLast(focusOrder.count - 40) }
    }

    /// Windows sorted by when you last used them; ones Louver hasn't seen used keep their
    /// stacking order, after the rest.
    private func byRecency(_ entries: [(window: AXWindow, frame: CGRect)]) -> [(window: AXWindow, frame: CGRect)] {
        let rank = Dictionary(focusOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        return entries.enumerated().sorted { a, b in
            let ra = rank[WindowKey(element: a.element.window.element)] ?? Int.max
            let rb = rank[WindowKey(element: b.element.window.element)] ?? Int.max
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }
    /// The last snap applied to each window: drives size cycling, display moves and un-snapping on drag.
    private var lastSnaps: [WindowKey: SnapRecord] = [:]
    /// The frame Louver last gave each window. A window still there hasn't been moved by the
    /// user, so its Restore frame is kept; anywhere else, its current frame becomes the new one.
    private var lastFrames: [WindowKey: CGRect] = [:]
    /// Bumped on every frame change per window, so a late retry of an older snap is dropped.
    private var generations: [WindowKey: Int] = [:]

    struct SnapRecord {
        var action: WindowAction
        var cycle: Int
        var target: CGRect
        var actual: CGRect
        /// True if the window still sits where we put it (i.e. the user hasn't moved it since).
        func matches(_ frame: CGRect) -> Bool { frame.isApproximately(actual) || frame.isApproximately(target) }
    }

    init(settings: AppSettings) {
        self.settings = settings
    }

    /// A window has just been put in a place by a shortcut or a drag (not by a rule, a link or
    /// the panel). Snap Assist listens, to offer the other windows for the side left free.
    struct SnapEvent {
        let window: AXWindow
        let action: WindowAction
        let cycle: Int
        /// Where the window really ended up (AX coordinates).
        let frame: CGRect
        let screen: NSScreen
    }
    var onSnap: ((SnapEvent) -> Void)?

    /// How many sizes a half cycles through when pressed again (1 = cycling is off).
    var cycleSteps: Int { settings.repeatBehavior == .cycleSizes ? WindowAction.cycleFractions.count : 1 }

    /// The frame an action gives on a display at a size step (AX coordinates).
    func frame(for action: WindowAction, cycle: Int, on screen: NSScreen) -> CGRect? {
        let visible = ScreenGeometry.axVisibleFrame(of: screen)
        let fractions = settings.repeatBehavior == .cycleSizes ? WindowAction.cycleFractions : [0.5]
        return action.targetFrame(visible: visible, current: visible, gap: CGFloat(settings.windowGap), cycle: cycle, fractions: fractions)?.0
    }

    /// Puts a window in an exact frame on a display (AX coordinates), with Undo. For the one
    /// case no named place covers: Snap Assist filling what's left beside a window that came
    /// out bigger than the place it was given (its app has a minimum size).
    func place(_ window: AXWindow, in frame: CGRect, on screen: NSScreen) {
        guard !window.isFullScreen, let current = window.frame else {
            Toast.show(window.isFullScreen ? "Full-screen windows can’t be arranged" : "This window can’t be arranged", symbol: "macwindow")
            return
        }
        let key = WindowKey(element: window.element)
        let visible = ScreenGeometry.axVisibleFrame(of: screen)
        rememberUserFrame(current, for: key)
        lastSnaps[key] = nil
        pruneIfNeeded()
        apply(frame, anchor: WindowAction.anchor(for: frame, in: visible), bounds: visible, to: window) { _ in }
    }

    /// Every other window on screen that could be put somewhere, in the order you last used them.
    func otherWindows(than window: AXWindow) -> [(window: AXWindow, frame: CGRect)] {
        let key = WindowKey(element: window.element)
        return byRecency(AXWindow.visibleWindows(excluding: ignoredBundleIDs)
            .filter { WindowKey(element: $0.window.element) != key && $0.window.isResizable })
    }

    // MARK: Actions

    /// Runs an action on the frontmost window (keyboard shortcuts, panel, louver:// links).
    /// `isRepeat` is key auto-repeat (holding Larger/Smaller): it never beeps.
    /// `assist` is set for shortcuts: Snap Assist may offer the free side afterwards.
    func perform(_ action: WindowAction, isRepeat: Bool = false, assist: Bool = false) {
        let focused = AXWindow.focused()
        noteFocused(focused)
        // Focus and Tile still make sense when the front app has no window.
        if focused == nil {
            if let direction = action.focusDirection { focus(from: nil, dx: direction.dx, dy: direction.dy); return }
            if action == .tileAll { tileAll(front: nil); return }
        }
        guard let window = focused else {
            let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "unknown"
            Log.windows.error("\(action.rawValue, privacy: .public): no window found for \(app, privacy: .public)")
            if !isRepeat { Toast.show("No window to arrange", symbol: "macwindow") }
            return
        }
        if settings.isExcluded(bundleID: window.bundleIdentifier) {
            Log.windows.info("\(action.rawValue, privacy: .public): skipped, \(window.bundleIdentifier ?? "?", privacy: .public) is ignored")
            return
        }
        if action == .sideBySide { sideBySide(front: window); return }
        if action == .tileAll { tileAll(front: window); return }
        if let direction = action.focusDirection { focus(from: window, dx: direction.dx, dy: direction.dy); return }
        if action == .larger || action == .smaller {
            guard !window.isFullScreen, let frame = window.frame else {
                if !isRepeat { Toast.show(window.isFullScreen ? "Full-screen windows can’t be arranged" : "This window can’t be arranged", symbol: "macwindow") }
                return
            }
            resize(window, frame: frame, grow: action == .larger, quiet: isRepeat)
            return
        }
        perform(action, on: window, assist: assist)
    }

    /// Runs an action on a specific window. `screen` forces the target display (drag to snap
    /// uses the cursor's display; display moves pick one); otherwise the display
    /// holding most of the window is used. `originalFrame` is the pre-drag frame for Restore.
    func perform(_ action: WindowAction, on window: AXWindow, screen forcedScreen: NSScreen? = nil,
                 allowCycling: Bool = true, originalFrame: CGRect? = nil, keepCycle: Int? = nil, quiet: Bool = false,
                 assist: Bool = false) {
        guard !window.isFullScreen, let current = window.frame else {
            Log.windows.error("\(action.rawValue, privacy: .public): window is full screen or has no frame (\(window.bundleIdentifier ?? "?", privacy: .public))")
            if !quiet { Toast.show(window.isFullScreen ? "Full-screen windows can’t be arranged" : "This window can’t be arranged", symbol: "macwindow") }
            return
        }
        let key = WindowKey(element: window.element)
        let previous = lastSnaps[key]
        // For drags, compare the pre-drag frame: the window has been moved since.
        let stillSnapped = previous?.matches(originalFrame ?? current) ?? false

        switch action {
        case .restore:
            // Undoing a Split or Tile puts every window it moved back. (Not for the other
            // windows of a group being undone: `quiet` marks those.)
            var undidGroup = false
            // (The newest press this window took part in: a Tile on another display since
            // then is someone else's, and must not strand the windows that moved with this one.)
            if !quiet, let index = groupUndo.lastIndex(where: { $0.members.contains(key) }) {
                let group = groupUndo.remove(at: index)
                undidGroup = true
                // Quietly: one of them may have been closed since, and a notice about that
                // window would contradict the undo that just worked.
                for member in group.moved where WindowKey(element: member.element) != key {
                    perform(.restore, on: member, allowCycling: false, quiet: true)
                }
                // This window was already in its place: the press moved nothing of its own,
                // so don't step it back past it.
                guard group.moved.contains(where: { WindowKey(element: $0.element) == key }) else { return }
            } else if !quiet {
                // Undone on its own: it no longer takes part in an earlier group's Undo.
                dropFromGroups(key)
            }
            // Step back one move. Skip entries that match where the window already is.
            var stack = history[key] ?? []
            var previousFrame: CGRect?
            while let last = stack.popLast() {
                if !last.isApproximately(current) { previousFrame = last; break }
            }
            history[key] = stack.isEmpty ? nil : stack
            guard let target = previousFrame ?? restoreFrames[key], !target.isApproximately(current) else {
                restoreFrames[key] = nil
                if !quiet && !undidGroup { Toast.show("Nothing to undo for this window", symbol: "arrow.uturn.backward") }
                return
            }
            if stack.isEmpty { restoreFrames[key] = nil }
            lastSnaps[key] = nil
            let bounds = ScreenGeometry.screen(containingMostOf: target).map(ScreenGeometry.axVisibleFrame(of:)) ?? target
            // The frame may be on a display that's since been unplugged: bring it onto the
            // nearest one rather than sending the window where it can't be seen.
            var destination = target
            let reachable = NSScreen.screens.contains { screen in
                let overlap = ScreenGeometry.axFrame(of: screen).intersection(target)
                return !overlap.isNull && overlap.width > 80 && overlap.height > 40
            }
            if !reachable {
                let size = CGSize(width: min(target.width, bounds.width), height: min(target.height, bounds.height))
                destination = CGRect(origin: SnapAnchor.topLeft.origin(for: size, in: target, clampedTo: bounds), size: size)
            }
            Log.windows.info("restore (\(stack.count) more steps) → \(window.bundleIdentifier ?? "?", privacy: .public)")
            apply(destination, anchor: .topLeft, bounds: bounds, to: window) { [weak self] actual in
                // Remember where this landed: a further Restore keeps stepping back from here.
                self?.lastFrames[key] = stack.isEmpty ? nil : actual
            }
            return
        case .nextDisplay, .previousDisplay:
            moveToDisplay(window, frame: current, step: action == .nextDisplay ? 1 : -1)
            return
        case .larger, .smaller:
            resize(window, frame: current, grow: action == .larger, quiet: false)
            return
        case .previousApp, .nextApp:
            return
        default:
            break
        }

        guard let screen = forcedScreen ?? ScreenGeometry.screen(containingMostOf: current) else { return }
        let visible = ScreenGeometry.axVisibleFrame(of: screen)

        // The same shortcut again, on a window still where that shortcut put it.
        let isRepeat = allowCycling && stillSnapped && previous?.action == action
        var cycle = keepCycle ?? 0
        if isRepeat, let previous {
            switch settings.repeatBehavior {
            case .nothing:
                break
            case .cycleSizes:
                if action.cycles { cycle = previous.cycle + 1 }
            case .nextDisplay:
                if let hop = action.displayHop {
                    if let next = adjacentScreen(to: screen, step: hop.step) {
                        perform(hop.arrival, on: window, screen: next, allowCycling: false, assist: assist)
                    } else {
                        NSSound.beep()   // already on the last display that way
                    }
                    return
                }
            }
        }
        let fractions = settings.repeatBehavior == .cycleSizes ? WindowAction.cycleFractions : [0.5]
        guard let (target, anchor) = action.targetFrame(visible: visible, current: current,
                                                       gap: CGFloat(settings.windowGap), cycle: cycle,
                                                       fractions: fractions) else { return }

        // Remember the pre-snap frame only when the window isn't already one of our snaps,
        // so Restore returns to the user's own size even after several snaps in a row.
        rememberUserFrame(originalFrame ?? current, for: key)
        pruneIfNeeded()

        Log.windows.info("\(action.rawValue, privacy: .public) → \(window.bundleIdentifier ?? "?", privacy: .public)")
        apply(target, anchor: anchor, bounds: visible, to: window) { [weak self] actual in
            self?.lastSnaps[key] = SnapRecord(action: action, cycle: cycle, target: target, actual: actual)
            if assist { self?.onSnap?(SnapEvent(window: window, action: action, cycle: cycle, frame: actual, screen: screen)) }
        }
    }

    /// Called when the user starts dragging a window. If Louver snapped it and it hasn't been
    /// moved since, it goes back to its pre-snap size, positioned so the cursor keeps its
    /// relative spot along the title bar. Returns the pre-snap frame (for Restore), or nil
    /// if the window wasn't one of Louver's snaps.
    func unsnapForDrag(_ window: AXWindow, snappedFrame: CGRect, liveFrame: CGRect, cursor: CGPoint) -> CGRect? {
        let key = WindowKey(element: window.element)
        guard let record = lastSnaps[key], record.matches(snappedFrame),
              let original = restoreFrames[key] else { return nil }
        lastSnaps[key] = nil
        restoreFrames[key] = nil
        lastFrames[key] = nil
        history[key] = nil   // pulled out of the snap: a fresh start
        guard window.isResizable, !original.size.isApproximately(liveFrame.size) else { return original }

        let size = original.size
        let along = min(max((cursor.x - liveFrame.minX) / max(liveFrame.width, 1), 0), 1)
        let origin = CGPoint(x: (cursor.x - along * size.width).rounded(), y: liveFrame.minY.rounded())
        generations[key] = (generations[key] ?? 0) + 1   // cancel any pending retry
        withEnhancedUIDisabled(pid: window.pid) {
            _ = window.setSize(size)
            _ = window.setPosition(origin)
        }
        Log.windows.info("Drag: restored \(window.bundleIdentifier ?? "?", privacy: .public) to its own size")
        return original
    }

    /// The frame an action would produce on a screen, in AX coordinates (drag preview).
    func previewFrame(for action: WindowAction, window: AXWindow?, on screen: NSScreen) -> CGRect? {
        let visible = ScreenGeometry.axVisibleFrame(of: screen)
        return action.targetFrame(visible: visible, current: window?.frame ?? visible, gap: CGFloat(settings.windowGap))?.0
    }

    // MARK: Several windows

    private var ignoredBundleIDs: Set<String> { Set(settings.excludedBundleIDs) }

    /// Windows mostly on a display, front to back.
    private func windows(on screen: NSScreen) -> [(window: AXWindow, frame: CGRect)] {
        AXWindow.visibleWindows(excluding: ignoredBundleIDs).filter {
            ScreenGeometry.screen(containingMostOf: $0.frame) == screen
        }
    }

    /// Split: the window you're in and the one you used just before it, side by side (one
    /// above the other on a portrait display). The second window can come from another
    /// display: it's the last one you were in, wherever it was. Pressed again, they swap.
    private func sideBySide(front: AXWindow) {
        guard !front.isFullScreen, let frame = front.frame, let screen = ScreenGeometry.screen(containingMostOf: frame) else {
            Toast.show(front.isFullScreen ? "Full-screen windows can’t be arranged" : "This window can’t be arranged", symbol: "macwindow")
            return
        }
        guard front.isResizable else {
            Toast.show("\(Self.appName(of: front)) can’t be resized", symbol: "macwindow")
            return
        }
        let frontKey = WindowKey(element: front.element)
        noteFocused(front)
        // The window you used just before this one, wherever it is.
        let candidates = AXWindow.visibleWindows(excluding: ignoredBundleIDs)
            .filter { WindowKey(element: $0.window.element) != frontKey && $0.window.isResizable }
        guard let other = byRecency(candidates).first else {
            Toast.show("Open another window to place beside this one", symbol: "rectangle.split.2x1")
            return
        }
        arrange([(front, frame), other], on: screen)
        // These two are now the pair: a second press finds the same partner and swaps them.
        noteFocused(other.window)
        noteFocused(front)
        // Brought over from another display: say which, so it's never a mystery where it went.
        if ScreenGeometry.screen(containingMostOf: other.frame) != screen {
            Toast.show("Brought \(Self.appName(of: other.window)) over from your other display", symbol: "rectangle.split.2x1")
        }
    }

    /// Tile: your most recently used windows on this display, sharing it equally. Two sit side
    /// by side, three in thirds, four or more as a 2 × 2 grid of the four you used last. The
    /// window you're in takes the first place. Pressed again, they rotate one place.
    private func tileAll(front: AXWindow?) {
        let screen = front?.frame.flatMap(ScreenGeometry.screen(containingMostOf:))
            ?? ScreenGeometry.screen(containingCocoaPoint: NSEvent.mouseLocation) ?? NSScreen.main
        guard let screen else { NSSound.beep(); return }
        if let front, front.isFullScreen {
            Toast.show("Full-screen windows can’t be arranged", symbol: "macwindow")
            return
        }
        // Windows that can't be resized would overlap their neighbours: they're left alone.
        var recent = byRecency(windows(on: screen).filter { $0.window.isResizable })
        // The window you're in comes first, even if the two lists briefly disagree.
        if let front, let frontFrame = front.frame, front.isResizable {
            let frontKey = WindowKey(element: front.element)
            recent.removeAll { WindowKey(element: $0.window.element) == frontKey }
            if ScreenGeometry.screen(containingMostOf: frontFrame) == screen { recent.insert((front, frontFrame), at: 0) }
        }
        let frontLeftOut = front.map { !$0.isResizable } ?? false
        guard !recent.isEmpty else {
            Toast.show("No windows to tile on this display", symbol: "rectangle.split.2x2")
            return
        }
        let chosen = Array(recent.prefix(4))
        let rotated = arrange(chosen, on: screen)
        Log.windows.info("tileAll: \(chosen.count) of \(recent.count) windows\(rotated ? ", rotated" : "", privacy: .public)")
        guard !rotated else { return }
        if frontLeftOut, let front {
            Toast.show("\(Self.appName(of: front)) can’t be resized, so it was left as it is", symbol: "rectangle.split.2x2")
            return
        }
        switch chosen.count {
        case 1: Toast.show("Only one window here, so it fills the screen", symbol: "rectangle.split.2x2")
        case recent.count: Toast.show("Tiled \(chosen.count) windows · press again to rotate", symbol: "rectangle.split.2x2")
        default: Toast.show("Tiled your \(chosen.count) most recent windows", symbol: "rectangle.split.2x2")
        }
    }

    /// The windows Split or Tile arranged last, to know a second press when it comes.
    private var lastArranged: Set<WindowKey> = []

    /// Puts windows in their places (most recent first). If these same windows are already
    /// sitting in those places from the last press, each moves one place along instead.
    /// Returns whether it rotated. One Undo puts every window back.
    @discardableResult
    private func arrange(_ entries: [(window: AXWindow, frame: CGRect)], on screen: NSScreen) -> Bool {
        let visible = ScreenGeometry.axVisibleFrame(of: screen)
        let slots = WindowAction.arrangement(count: entries.count, visible: visible, gap: CGFloat(settings.windowGap))
        let keys = entries.map { WindowKey(element: $0.window.element) }
        var places: [Int]
        var rotated = false
        if entries.count > 1, Set(keys) == lastArranged,
           let occupied = WindowAction.occupiedSlots(of: entries.map(\.frame), in: slots) {
            places = occupied.map { WindowAction.nextSlot(after: $0, count: entries.count, visible: visible) }
            rotated = true
        } else {
            places = WindowAction.stablePlaces(of: entries.map(\.frame), in: slots)
        }
        var moved: [AXWindow] = []
        for (i, entry) in entries.enumerated() where slots.indices.contains(places[i]) {
            let target = slots[places[i]]
            guard !entry.frame.isApproximately(target) else { continue }
            pushHistory(entry.frame, for: keys[i])
            lastSnaps[keys[i]] = nil
            apply(target, anchor: WindowAction.anchor(for: target, in: visible), bounds: visible, to: entry.window) { _ in }
            moved.append(entry.window)
        }
        pruneIfNeeded()
        if !moved.isEmpty {
            groupUndo.append(UndoGroup(members: Set(keys), moved: moved))
            if groupUndo.count > 10 { groupUndo.removeFirst(groupUndo.count - 10) }
        }
        lastArranged = Set(keys)
        return rotated
    }

    private static func appName(of window: AXWindow) -> String {
        NSRunningApplication(processIdentifier: window.pid)?.localizedName ?? "This window"
    }

    /// Moves keyboard focus to the nearest window in a direction, on any display.
    private func focus(from window: AXWindow?, dx: Int, dy: Int) {
        let origin: CGRect = window?.frame ?? {
            let p = ScreenGeometry.flip(NSEvent.mouseLocation)
            return CGRect(x: p.x, y: p.y, width: 1, height: 1)
        }()
        let fromKey = window.map { WindowKey(element: $0.element) }
        let candidates = AXWindow.visibleWindows(excluding: ignoredBundleIDs).filter { WindowKey(element: $0.window.element) != fromKey }
        guard let index = WindowAction.nearestWindow(from: origin, to: candidates.map(\.frame), dx: dx, dy: dy) else {
            NSSound.beep()
            return
        }
        candidates[index].window.focus()
    }

    // MARK: Larger / smaller

    /// Grows or shrinks a window by a step of the screen. Edges that touch the screen's
    /// edge stay put (a left-half window grows to the right); a free-floating window
    /// grows and shrinks around its centre.
    private func resize(_ window: AXWindow, frame: CGRect, grow: Bool, quiet: Bool) {
        guard window.isResizable, let screen = ScreenGeometry.screen(containingMostOf: frame) else {
            if !quiet { NSSound.beep() }
            return
        }
        let key = WindowKey(element: window.element)
        let gap = CGFloat(settings.windowGap)
        let area = ScreenGeometry.axVisibleFrame(of: screen).insetBy(dx: gap, dy: gap)
        let next = WindowAction.resized(frame, in: area, grow: grow)
        // Already found to be as small as its app allows: say so, rather than nudging the
        // window out of place and back on every press.
        // (Trusted for a few seconds only: an app's minimum changes, e.g. when a sidebar closes.)
        let atFloor = !grow && (shrinkFloors[key].map { $0.size.isApproximately(frame.size) && Date().timeIntervalSince($0.at) < 8 } ?? false)
        if grow { shrinkFloors[key] = nil }
        guard !next.isApproximately(frame), !atFloor else {
            if !quiet {   // already as large (or small) as it goes
                let app = NSRunningApplication(processIdentifier: window.pid)?.localizedName ?? "This window"
                Toast.show(grow ? "\(app) already fills the screen" : "\(app) can’t get any smaller",
                           symbol: grow ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
            }
            return
        }

        // Windows Louver put right against an edge that's about to move (the other half, the
        // tile beside this one) follow that edge, so the pair never overlaps or gaps.
        //
        // A held key is one gesture. Its repeats reuse the neighbours found at the first press
        // and measure from where everything stood then, so the neighbour always ends up
        // against the window's final edge, even if an app applied a step late or a repeat's
        // own follow-up was overtaken by the next repeat.
        var link: LinkSession
        if quiet, let held = linkSession, held.key == key, Date().timeIntervalSince(held.lastUsed) < 2 {
            link = held
        } else {
            linkGeneration += 1
            link = LinkSession(id: linkGeneration, key: key, origin: frame,
                               neighbours: linkedNeighbours(of: key, from: frame, to: next, gap: gap), lastUsed: Date())
        }
        link.lastUsed = Date()
        linkSession = link
        let linkID = link.id
        // One Undo step for a held key, not one per repeat.
        if !quiet {
            // Resized together with the window beside it, this one hasn't moved "on its own":
            // it stays in the pair's earlier steps, so each Undo keeps putting both back. The
            // same goes for a press where the neighbour can no longer follow (it's as narrow
            // as it may get): the earlier steps they took together must stay undoable as one.
            let paired = !link.neighbours.isEmpty || groupUndo.contains { $0.linked && $0.members.contains(key) }
            if paired { pushHistory(frame, for: key) } else { rememberUserFrame(frame, for: key) }
            link.recordsUndo = paired
            linkSession = link
        }
        lastSnaps[key] = nil
        pruneIfNeeded()
        let visible = ScreenGeometry.axVisibleFrame(of: screen)
        Log.windows.info("\(grow ? "larger" : "smaller", privacy: .public) → \(window.bundleIdentifier ?? "?", privacy: .public)\(link.neighbours.isEmpty ? "" : ", \(link.neighbours.count) beside it", privacy: .public)")
        apply(next, anchor: .center, bounds: visible, to: window) { [weak self] actual in
            guard let self else { return }
            var landed = actual
            // (Only when a smaller size was really asked for: a window that is merely moved
            // back inside the screen keeps its size by design.)
            if !grow, !next.size.isApproximately(frame.size), actual.size.isApproximately(frame.size) {
                // The app refused to go smaller: put the window back exactly where it was.
                if self.shrinkFloors.count > 300 { self.shrinkFloors = [:] }
                self.shrinkFloors[key] = (actual.size, Date())
                if abs(actual.minX - frame.minX) > 1 || abs(actual.minY - frame.minY) > 1 {
                    window.setPosition(frame.origin)
                    self.lastFrames[key] = frame
                }
                landed = frame
            }
            // Still the same gesture? (A newer press on another window has its own.)
            guard var session = self.linkSession, session.id == linkID else { return }
            // The neighbours go to where the edge really ended up, which an app with a
            // minimum or maximum size can make different from what was asked for: measured
            // from where the pair stood when the key went down.
            let follow = WindowAction.linkedFrames(from: session.origin, to: landed, neighbours: session.neighbours.map(\.frame), gap: gap)
            var moved: [AXWindow] = []
            for (index, target) in follow.sorted(by: { $0.key < $1.key }) {
                let neighbour = session.neighbours[index]
                let neighbourKey = WindowKey(element: neighbour.window.element)
                // Its place before this gesture, once, for Undo.
                if !session.recorded { self.pushHistory(neighbour.frame, for: neighbourKey) }
                self.lastSnaps[neighbourKey] = nil
                self.apply(target, anchor: WindowAction.anchor(for: target, in: visible), bounds: visible, to: neighbour.window) { _ in }
                moved.append(neighbour.window)
            }
            // One Undo puts the pair back together: one step for the whole gesture, recorded
            // the first time something really moved.
            let movedItself = !landed.isApproximately(session.origin)
            if session.recordsUndo, !session.recorded, movedItself || !moved.isEmpty {
                session.recorded = true
                self.linkSession = session
                self.groupUndo.append(UndoGroup(members: Set([key] + moved.map { WindowKey(element: $0.element) }),
                                                moved: [window] + moved, linked: true))
                if self.groupUndo.count > 10 { self.groupUndo.removeFirst(self.groupUndo.count - 10) }
            }
        }
    }

    /// One Larger or Smaller gesture (a press and its repeats) and the windows that follow it.
    private struct LinkSession {
        let id: Int
        let key: WindowKey
        /// Where the window stood when the key went down.
        let origin: CGRect
        /// The windows against its moving edge, and where they stood then.
        let neighbours: [(window: AXWindow, frame: CGRect)]
        var lastUsed: Date
        /// Whether this gesture is undone as a group (it has, or has had, a neighbour).
        var recordsUndo = false
        /// Whether its Undo step has been written.
        var recorded = false
    }
    private var linkSession: LinkSession?
    private var linkGeneration = 0

    /// The windows that share the edge of `frame` that is about to move: ones Louver placed,
    /// still where it put them, resizable, and on screen on this desktop.
    private func linkedNeighbours(of key: WindowKey, from frame: CGRect, to next: CGRect, gap: CGFloat) -> [(window: AXWindow, frame: CGRect)] {
        // Chosen from what Louver remembers first (no questions asked of any app), then each
        // of those few is checked for real.
        let placed = lastFrames.filter { $0.key != key }
        let keys = Array(placed.keys)
        let adjacent = WindowAction.linkedFrames(from: frame, to: next, neighbours: keys.map { placed[$0]! }, gap: gap)
        guard !adjacent.isEmpty else { return [] }
        let onScreen = Self.onScreenWindowBounds()
        return adjacent.keys.sorted().compactMap { index in
            let element = keys[index].element
            let window = AXWindow(element: element, pid: element.pid)
            guard !AXWindow.isUnresponsive(window.pid), let live = window.frame, live.isApproximately(placed[keys[index]]!),
                  window.isResizable, !window.isMinimized, !window.isFullScreen,
                  !settings.isExcluded(bundleID: window.bundleIdentifier),
                  // A window on another desktop keeps its frame, and must be left alone.
                  onScreen.contains(where: { $0.pid == window.pid && $0.bounds.isApproximately(live, tolerance: 4) }) else { return nil }
            return (window, live)
        }
    }

    /// Every normal window on this desktop, as the window server sees it (AX coordinates).
    private static func onScreenWindowBounds() -> [(pid: pid_t, bounds: CGRect)] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0, let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary, let bounds = CGRect(dictionaryRepresentation: dict) else { return nil }
            return (pid, bounds)
        }
    }

    /// Sizes at which a window turned out to be as small as its app allows.
    private var shrinkFloors: [WindowKey: (size: CGSize, at: Date)] = [:]

    // MARK: Displays

    /// The nearest display to the left (step −1) or right (+1) of a screen, if any.
    private func adjacentScreen(to screen: NSScreen, step: Int) -> NSScreen? {
        let frame = screen.frame
        let candidates = NSScreen.screens.filter { other in
            other != screen && (step < 0 ? other.frame.midX < frame.midX : other.frame.midX > frame.midX)
        }
        // Prefer screens that overlap vertically, then the closest one.
        func score(_ other: NSScreen) -> (Int, CGFloat) {
            let overlaps = other.frame.maxY > frame.minY && other.frame.minY < frame.maxY
            return (overlaps ? 0 : 1, abs(other.frame.midX - frame.midX))
        }
        if let side = candidates.min(by: { score($0) < score($1) }) { return side }
        // Displays stacked one above the other have nothing to the left or right: with exactly
        // two displays, "the next display" can only mean the other one.
        let others = NSScreen.screens.filter { $0 != screen }
        guard others.count == 1, others[0].frame.maxX > frame.minX, others[0].frame.minX < frame.maxX else { return nil }
        return others[0]
    }

    /// Moves a window to the next/previous display (left to right). A snapped window keeps
    /// its layout (left half stays left half); any other window keeps its relative position,
    /// shrinking only if it doesn't fit.
    private func moveToDisplay(_ window: AXWindow, frame: CGRect, step: Int) {
        let screens = NSScreen.screens.sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
        guard screens.count > 1, let source = ScreenGeometry.screen(containingMostOf: frame) else {
            Toast.show("There’s only one display", symbol: "display")
            return
        }
        let index = screens.firstIndex(of: source) ?? 0
        let destination = screens[((index + step) % screens.count + screens.count) % screens.count]
        let key = WindowKey(element: window.element)

        if let record = lastSnaps[key], record.matches(frame) {
            // Same layout and the same size step (a ⅔ window stays ⅔).
            perform(record.action, on: window, screen: destination, allowCycling: false, keepCycle: record.cycle)
            return
        }

        let src = ScreenGeometry.axVisibleFrame(of: source), dst = ScreenGeometry.axVisibleFrame(of: destination)
        let size = CGSize(width: min(frame.width, dst.width), height: min(frame.height, dst.height))
        let rx = (frame.midX - src.minX) / max(src.width, 1), ry = (frame.midY - src.minY) / max(src.height, 1)
        let proposed = CGRect(x: dst.minX + rx * dst.width - size.width / 2, y: dst.minY + ry * dst.height - size.height / 2,
                              width: size.width, height: size.height)
        let origin = SnapAnchor.topLeft.origin(for: size, in: proposed, clampedTo: dst)
        rememberUserFrame(frame, for: key)
        apply(CGRect(origin: origin, size: size).rounded, anchor: .topLeft, bounds: dst, to: window) { _ in }
    }

    // MARK: Applying frames

    /// Sets a window's frame, coping with apps that clamp sizes or apply them late.
    ///
    /// Order matters: size → position → size. The first resize makes the window small enough
    /// to fit at its new position (macOS refuses to place a window partly off-screen when it
    /// is moved to a smaller display); the second one applies the final size, which some
    /// apps only accept once the window is on the destination screen.
    ///
    /// If the size didn't take, it's requested again after 80 ms, then the frame is read
    /// once more after another 80 ms before re-anchoring — Electron and Java apps can apply
    /// a resize late, and re-anchoring on a stale size would put the window on the wrong side.
    private func apply(_ target: CGRect, anchor: SnapAnchor, bounds: CGRect, to window: AXWindow,
                       completion: @escaping (CGRect) -> Void) {
        let key = WindowKey(element: window.element)
        let generation = (generations[key] ?? 0) + 1
        generations[key] = generation
        if generations.count > 300 { generations = [key: generation] }
        if !window.isMovable {
            Log.windows.error("Window of \(window.bundleIdentifier ?? "?", privacy: .public) can't be moved over Accessibility")
        }
        let resizable = window.isResizable
        lastFrames[key] = target   // provisional; replaced by the real frame below
        let completion: (CGRect) -> Void = { [weak self] actual in
            self?.lastFrames[key] = actual
            completion(actual)
        }

        let sizeBefore = window.size
        var wrote = true
        withEnhancedUIDisabled(pid: window.pid) {
            if resizable {
                let sized = window.setSize(target.size)
                let moved = window.setPosition(target.origin)
                let resized = window.setSize(target.size)
                wrote = sized && moved && resized
            } else if let size = window.size {
                // Non-resizable: just move it, aligned within the target area.
                wrote = window.setPosition(anchor.origin(for: size, in: target, clampedTo: bounds))
            }
        }
        if !wrote {
            Log.windows.error("\(window.bundleIdentifier ?? "?", privacy: .public) didn't accept a new frame")
        }

        guard var actual = window.frame else { completion(target); return }
        guard resizable, !actual.size.isApproximately(target.size) else { completion(actual); return }

        // The app clamped the size (a minimum or maximum): hug the intended edge right away so
        // the window never hangs off the screen or over its neighbour while we re-check. If the
        // size simply hasn't changed yet (Electron and Java apply resizes late), wait instead:
        // hugging on the stale size would park the window on the wrong side.
        if let sizeBefore, !actual.size.isApproximately(sizeBefore) {
            let hugged = anchor.origin(for: actual.size, in: target, clampedTo: bounds)
            if abs(hugged.x - actual.minX) > 1 || abs(hugged.y - actual.minY) > 1 {
                window.setPosition(hugged)
                actual.origin = hugged
            }
        }

        // The size didn't take (yet). Ask again shortly, then judge it a little after that.
        let isCurrent = { [weak self] in self?.generations[key] == generation }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self, isCurrent() else { return }   // a newer snap replaced this one
            self.withEnhancedUIDisabled(pid: window.pid) { _ = window.setSize(target.size) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                guard isCurrent(), var final = window.frame else { return }
                // Place it for the size it really ended up with: the target spot if the resize
                // landed late, or hugging the intended edge for a real min/max size (a right-half
                // snap of a window whose min width is over half the screen stays flush right).
                let origin = final.size.isApproximately(target.size)
                    ? target.origin
                    : anchor.origin(for: final.size, in: target, clampedTo: bounds)
                if abs(origin.x - final.minX) > 1 || abs(origin.y - final.minY) > 1 {
                    window.setPosition(origin)
                    final.origin = origin
                }
                completion(final)
            }
        }
    }

    /// Apps with AXEnhancedUserInterface enabled (set by VoiceOver and some utilities)
    /// animate every AX frame change, which makes snapping slow and inaccurate.
    /// Turn it off for the duration of the change, then restore it.
    private func withEnhancedUIDisabled(pid: pid_t, _ body: () -> Void) {
        let app = AXUIElementCreateApplication(pid)
        let attribute = "AXEnhancedUserInterface" as CFString
        let wasEnabled = (app.value("AXEnhancedUserInterface") as Bool?) ?? false
        if wasEnabled { AXUIElementSetAttributeValue(app, attribute, kCFBooleanFalse) }
        body()
        if wasEnabled { AXUIElementSetAttributeValue(app, attribute, kCFBooleanTrue) }
    }

    /// Keeps `frame` as the window's Restore frame unless Louver itself put the window there.
    private func rememberUserFrame(_ frame: CGRect, for key: WindowKey) {
        // Moved on its own: it drops out of any Split or Tile Undo (the other windows don't).
        dropFromGroups(key)
        pushHistory(frame, for: key)
    }

    /// Adds a step to a window's Undo history.
    private func pushHistory(_ frame: CGRect, for key: WindowKey) {
        var stack = history[key] ?? []
        if stack.last.map({ !$0.isApproximately(frame) }) ?? true {
            stack.append(frame)
            // Over the limit, drop the oldest steps but keep the very first frame: Restore can
            // always get back to where the window started.
            while stack.count > Self.historyLimit { stack.remove(at: 1) }
            history[key] = stack
        }
        if let placed = lastFrames[key], placed.isApproximately(frame) { return }
        restoreFrames[key] = frame
    }

    private func pruneIfNeeded() {
        if lastFrames.count > 300 { lastFrames.removeAll() }
        if restoreFrames.count > 300 { restoreFrames.removeAll() }
        if history.count > 300 { history.removeAll() }
        if lastSnaps.count > 300 { lastSnaps.removeAll() }
    }
}

private extension CGSize {
    func isApproximately(_ other: CGSize, tolerance: CGFloat = 3) -> Bool {
        abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }
}
