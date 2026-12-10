import AppKit

/// Coordinate-space helpers.
///
/// macOS has two global coordinate systems for the desktop:
///
/// * **Cocoa / NSScreen** — origin at the *bottom-left* of the primary display, y grows *up*.
/// * **Accessibility / Core Graphics (Quartz)** — origin at the *top-left* of the primary
///   display, y grows *down*. AXPosition/AXSize and CGWindowList bounds use this.
///
/// "Primary display" is the one with the menu bar; it is always `NSScreen.screens[0]` and
/// its Cocoa frame origin is (0, 0). Both systems share the same x axis and scale, so
/// converting is a vertical flip around the primary display's height:
///
///     axY = primaryHeight − (cocoaY + height)      (for a rect: use its top edge, maxY)
///
/// The formula is its own inverse, which is why `flip` works in both directions. Displays
/// arranged above the primary get negative AX y values; displays below get y > primaryHeight.
/// Nothing here depends on the arrangement, which is why it works for any monitor layout.
enum ScreenGeometry {

    static var primaryHeight: CGFloat {
        let primary = NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.screens.first
        return primary?.frame.height ?? 0
    }

    /// Converts a rect between Cocoa (bottom-left) and AX (top-left) coordinates.
    static func flip(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Converts a point between Cocoa and AX coordinates.
    static func flip(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    /// The usable area of a screen (excluding menu bar and Dock) in AX coordinates.
    static func axVisibleFrame(of screen: NSScreen) -> CGRect { flip(screen.visibleFrame) }

    static func axFrame(of screen: NSScreen) -> CGRect { flip(screen.frame) }

    /// The screen that contains the largest part of a window (AX coordinates). Falls back
    /// to the screen nearest the window's centre if it's entirely off-screen.
    static func screen(containingMostOf axRect: CGRect) -> NSScreen? {
        let screens = NSScreen.screens
        var best: NSScreen?
        var bestArea: CGFloat = 0
        for screen in screens {
            let overlap = axFrame(of: screen).intersection(axRect)
            let area = overlap.isNull ? 0 : overlap.width * overlap.height
            if area > bestArea { bestArea = area; best = screen }
        }
        if let best { return best }
        let center = CGPoint(x: axRect.midX, y: axRect.midY)
        return screens.min { distance(center, axFrame(of: $0)) < distance(center, axFrame(of: $1)) } ?? NSScreen.main
    }

    /// The screen under a point given in Cocoa coordinates (e.g. NSEvent.mouseLocation).
    static func screen(containingCocoaPoint point: CGPoint) -> NSScreen? {
        // NSRect.contains excludes the max edges, but the cursor can sit exactly on them.
        NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
            ?? NSScreen.screens.first { $0.frame.insetBy(dx: -1, dy: -1).contains(point) }
    }

    private static func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX)
        let dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return hypot(dx, dy)
    }
}

/// Where a window should hug its target rect if it can't take the exact size
/// (minimum/maximum sizes or non-resizable windows). Expressed in AX space (y down).
struct SnapAnchor: Equatable {
    enum Edge { case min, center, max }
    var horizontal: Edge
    var vertical: Edge   // .min = top, .max = bottom (AX space)

    static let topLeft = SnapAnchor(horizontal: .min, vertical: .min)
    static let center = SnapAnchor(horizontal: .center, vertical: .center)

    /// Origin for a window of `size` aligned inside `target`, then clamped to stay on `bounds`.
    func origin(for size: CGSize, in target: CGRect, clampedTo bounds: CGRect) -> CGPoint {
        func place(_ edge: Edge, _ lo: CGFloat, _ hi: CGFloat, _ length: CGFloat) -> CGFloat {
            switch edge {
            case .min: return lo
            case .max: return hi - length
            case .center: return (lo + hi - length) / 2
            }
        }
        func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat, _ length: CGFloat) -> CGFloat {
            // If the window is bigger than the screen, pin it to the top/left edge.
            length >= hi - lo ? lo : min(max(v, lo), hi - length)
        }
        let x = place(horizontal, target.minX, target.maxX, size.width)
        let y = place(vertical, target.minY, target.maxY, size.height)
        return CGPoint(x: clamp(x, bounds.minX, bounds.maxX, size.width).rounded(),
                       y: clamp(y, bounds.minY, bounds.maxY, size.height).rounded())
    }
}

extension WindowAction {
    /// Default height/width fractions used when repeatedly pressing the same half shortcut.
    static let cycleFractions: [CGFloat] = [1.0 / 2.0, 2.0 / 3.0, 1.0 / 3.0]

    /// Target frame (AX coordinates) and anchor for this action.
    /// `visible` is the area snaps fill (the screen's visible frame minus any reserved area).
    ///
    /// Gaps: the visible frame is first inset by gap/2 and each tile is then inset by gap/2,
    /// which yields exactly `gap` at the screen edges *and* `gap` between adjacent tiles.
    func targetFrame(visible: CGRect, current: CGRect, gap: CGFloat, cycle: Int = 0,
                     fractions: [CGFloat] = WindowAction.cycleFractions) -> (CGRect, SnapAnchor)? {
        let area = visible.insetBy(dx: gap / 2, dy: gap / 2)
        let steps = fractions.isEmpty ? [0.5] : fractions
        let f = steps[cycle % steps.count]
        let halfW = area.width / 2, halfH = area.height / 2

        func tile(_ r: CGRect) -> CGRect { r.insetBy(dx: gap / 2, dy: gap / 2).rounded }

        switch self {
        case .leftHalf:
            return (tile(CGRect(x: area.minX, y: area.minY, width: area.width * f, height: area.height)),
                    SnapAnchor(horizontal: .min, vertical: .min))
        case .rightHalf:
            return (tile(CGRect(x: area.maxX - area.width * f, y: area.minY, width: area.width * f, height: area.height)),
                    SnapAnchor(horizontal: .max, vertical: .min))
        case .topHalf:   // AX y grows downward, so "top" starts at minY.
            return (tile(CGRect(x: area.minX, y: area.minY, width: area.width, height: area.height * f)),
                    SnapAnchor(horizontal: .center, vertical: .min))
        case .bottomHalf:
            return (tile(CGRect(x: area.minX, y: area.maxY - area.height * f, width: area.width, height: area.height * f)),
                    SnapAnchor(horizontal: .center, vertical: .max))
        case .topLeft:
            return (tile(CGRect(x: area.minX, y: area.minY, width: halfW, height: halfH)), SnapAnchor(horizontal: .min, vertical: .min))
        case .topRight:
            return (tile(CGRect(x: area.midX, y: area.minY, width: halfW, height: halfH)), SnapAnchor(horizontal: .max, vertical: .min))
        case .bottomLeft:
            return (tile(CGRect(x: area.minX, y: area.midY, width: halfW, height: halfH)), SnapAnchor(horizontal: .min, vertical: .max))
        case .bottomRight:
            return (tile(CGRect(x: area.midX, y: area.midY, width: halfW, height: halfH)), SnapAnchor(horizontal: .max, vertical: .max))
        case .leftThird, .centerThird, .rightThird, .leftTwoThirds, .rightTwoThirds:
            // Portrait displays stack thirds top to bottom; landscape ones run left to right.
            let portrait = visible.height > visible.width
            let (start, span): (CGFloat, CGFloat) = {
                switch self {
                case .leftThird: return (0, 1)
                case .centerThird: return (1, 1)
                case .rightThird: return (2, 1)
                case .leftTwoThirds: return (0, 2)
                default: return (1, 2)            // rightTwoThirds
                }
            }()
            let anchorEdge: SnapAnchor.Edge = start == 0 ? .min : (start + span == 3 ? .max : .center)
            if portrait {
                let third = area.height / 3
                return (tile(CGRect(x: area.minX, y: area.minY + start * third, width: area.width, height: span * third)),
                        SnapAnchor(horizontal: .center, vertical: anchorEdge))
            }
            let third = area.width / 3
            return (tile(CGRect(x: area.minX + start * third, y: area.minY, width: span * third, height: area.height)),
                    SnapAnchor(horizontal: anchorEdge, vertical: .min))
        case .fill:
            return (tile(area), .center)
        case .almostFill:
            // Nearly everything, with the desktop showing around it.
            let w = area.width * 0.9, h = area.height * 0.9
            return (tile(CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)), .center)
        case .maximizeHeight:
            // Keep the window's width and horizontal position; stretch it top to bottom.
            let bounds = visible.insetBy(dx: gap, dy: gap)
            let width = min(current.width, bounds.width)
            // Arriving from another display, centre it; otherwise keep its place.
            let x = visible.intersects(current) ? min(max(current.minX, bounds.minX), bounds.maxX - width)
                                                : bounds.midX - width / 2
            return (CGRect(x: x, y: bounds.minY, width: width, height: bounds.height).rounded,
                    SnapAnchor(horizontal: .min, vertical: .min))
        case .maximizeWidth:
            // Keep the window's height and vertical position; stretch it side to side.
            let bounds = visible.insetBy(dx: gap, dy: gap)
            let height = min(current.height, bounds.height)
            // Arriving from another display, centre it; otherwise keep its place.
            let y = visible.intersects(current) ? min(max(current.minY, bounds.minY), bounds.maxY - height)
                                                : bounds.midY - height / 2
            return (CGRect(x: bounds.minX, y: y, width: bounds.width, height: height).rounded,
                    SnapAnchor(horizontal: .min, vertical: .min))
        case .center:
            // Keep the size; shrink to fit first if the window is larger than the screen.
            let bounds = visible.insetBy(dx: gap, dy: gap)
            let size = CGSize(width: min(current.width, bounds.width), height: min(current.height, bounds.height))
            let origin = CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2)
            return (CGRect(origin: origin, size: size).rounded, .center)
        case .restore, .previousApp, .nextApp, .nextDisplay, .previousDisplay, .larger, .smaller,
             .sideBySide, .tileAll, .focusLeft, .focusRight, .focusUp, .focusDown:
            return nil
        }
    }
}

extension WindowAction {
    /// One Larger/Smaller step, as a share of the screen.
    static let resizeStep: CGFloat = 0.06

    /// A frame one step larger or smaller than `frame`, kept inside `area` (AX coordinates).
    /// Edges flush with the area stay flush; otherwise the window grows around its centre.
    /// A window that runs the whole height but not the whole width (a half, a third) keeps
    /// its height when made smaller, and the same the other way round: a column stays a
    /// column, and stays level with the window beside it. Never shrinks below a quarter of
    /// the screen.
    static func resized(_ frame: CGRect, in area: CGRect, grow: Bool) -> CGRect {
        func fills(_ lo: CGFloat, _ hi: CGFloat, _ areaLo: CGFloat, _ areaHi: CGFloat) -> Bool {
            abs(lo - areaLo) <= 2 && abs(hi - areaHi) <= 2
        }
        let fillsWidth = fills(frame.minX, frame.maxX, area.minX, area.maxX)
        let fillsHeight = fills(frame.minY, frame.maxY, area.minY, area.maxY)
        func axis(_ lo: CGFloat, _ hi: CGFloat, _ areaLo: CGFloat, _ areaHi: CGFloat, held: Bool) -> (CGFloat, CGFloat) {
            if held { return (lo, hi - lo) }
            let span = areaHi - areaLo
            let step = (span * resizeStep).rounded()
            let length = hi - lo
            let target = grow ? min(length + step, span) : max(length - step, min(length, span / 4))
            let atLo = abs(lo - areaLo) <= 2, atHi = abs(hi - areaHi) <= 2
            var start: CGFloat
            if atLo && !atHi { start = lo }
            else if atHi && !atLo { start = hi - target }
            else { start = lo - (target - length) / 2 }
            start = min(max(start, areaLo), areaHi - target)
            return (start, target)
        }
        let (x, w) = axis(frame.minX, frame.maxX, area.minX, area.maxX, held: !grow && fillsWidth && !fillsHeight)
        let (y, h) = axis(frame.minY, frame.maxY, area.minY, area.maxY, held: !grow && fillsHeight && !fillsWidth)
        return CGRect(x: x, y: y, width: w, height: h).rounded
    }
}

extension WindowAction {
    /// Where Split and Tile put windows on a display (AX coordinates). One window fills it,
    /// two sit side by side, three in thirds, four in a 2 × 2 grid. On a portrait display two
    /// and three stack in rows instead. Slot 0 is the first place (left, or top left), and the
    /// rest follow in reading order. Gaps are the same at the screen's edges as between windows.
    static func arrangement(count: Int, visible: CGRect, gap: CGFloat) -> [CGRect] {
        guard count > 0 else { return [] }
        let (columns, rows) = grid(count: count, visible: visible)
        let area = visible.insetBy(dx: gap / 2, dy: gap / 2)
        // Edges are worked out once and shared, so neighbours meet exactly with no 1 pt seam.
        func edge(_ i: Int, of parts: Int, from lo: CGFloat, length: CGFloat) -> CGFloat {
            (lo + length * CGFloat(i) / CGFloat(parts)).rounded()
        }
        var frames: [CGRect] = []
        for row in 0..<rows {
            for column in 0..<columns {
                let x0 = edge(column, of: columns, from: area.minX, length: area.width)
                let x1 = edge(column + 1, of: columns, from: area.minX, length: area.width)
                let y0 = edge(row, of: rows, from: area.minY, length: area.height)
                let y1 = edge(row + 1, of: rows, from: area.minY, length: area.height)
                frames.append(CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0).insetBy(dx: gap / 2, dy: gap / 2).rounded)
            }
        }
        return frames
    }

    /// The edge a window hugs if its app won't take the exact size of its slot (a minimum
    /// width, a terminal's character grid): the screen edge the slot touches, so it never
    /// covers its neighbour more than it must. A middle slot stays centred.
    static func anchor(for slot: CGRect, in visible: CGRect) -> SnapAnchor {
        let tolerance: CGFloat = 24
        func edge(_ lo: CGFloat, _ hi: CGFloat, _ min: CGFloat, _ max: CGFloat) -> SnapAnchor.Edge {
            let atMin = lo - min <= tolerance, atMax = max - hi <= tolerance
            return atMin == atMax ? (atMin ? .min : .center) : atMin ? .min : .max
        }
        return SnapAnchor(horizontal: edge(slot.minX, slot.maxX, visible.minX, visible.maxX),
                          vertical: edge(slot.minY, slot.maxY, visible.minY, visible.maxY))
    }

    /// Columns and rows for `count` windows (at most four). Four make a 2 × 2 grid, except on
    /// an ultrawide display, where four columns keep every window a usable shape.
    static func grid(count: Int, visible: CGRect) -> (columns: Int, rows: Int) {
        let n = max(1, min(count, 4))
        let portrait = visible.height > visible.width
        if n == 4 { return visible.width >= visible.height * 2.2 ? (4, 1) : (2, 2) }
        return portrait ? (1, n) : (n, 1)
    }

    /// Pressed again, every window moves one place along: two swap, three shift one third
    /// along (the last comes round to the first), four turn clockwise round the grid.
    static func nextSlot(after slot: Int, count: Int, visible: CGRect = CGRect(x: 0, y: 0, width: 16, height: 10)) -> Int {
        let n = min(count, 4)
        guard n > 1 else { return 0 }
        if grid(count: n, visible: visible) == (2, 2) { return [1, 3, 0, 2][slot % 4] }   // top left → top right → bottom right → bottom left
        return (slot + 1) % n
    }

    /// Where each window goes on a fresh press: a window already sitting in one of the places
    /// stays there, and the rest fill the free places in order (the window you're in first).
    /// So re-tiling after closing or adding a window moves as little as possible, and Split
    /// keeps the window you're in on the side it's already on.
    static func stablePlaces(of frames: [CGRect], in slots: [CGRect]) -> [Int] {
        var places = [Int](repeating: -1, count: frames.count)
        var free = Set(slots.indices)
        for (i, frame) in frames.enumerated() {
            if let slot = bestSlot(for: frame, in: slots), free.contains(slot) {
                places[i] = slot
                free.remove(slot)
            }
        }
        for i in places.indices where places[i] < 0 {
            guard let slot = free.min() else { break }
            places[i] = slot
            free.remove(slot)
        }
        return places
    }

    /// The place a window mostly fills (at least 60 % of it), if any.
    static func bestSlot(for frame: CGRect, in slots: [CGRect]) -> Int? {
        let scored = slots.enumerated().map { i, slot -> (Int, CGFloat) in
            let overlap = slot.intersection(frame)
            return (i, overlap.isNull ? 0 : overlap.width * overlap.height / max(slot.width * slot.height, 1))
        }
        guard let best = scored.max(by: { $0.1 < $1.1 }), best.1 >= 0.6 else { return nil }
        return best.0
    }

    /// Which slot each window fills, if between them they fill every slot once. A window counts
    /// as in a slot when it covers most of it, so an app that rounds its size (a terminal) or
    /// keeps a minimum still counts as arranged.
    static func occupiedSlots(of frames: [CGRect], in slots: [CGRect]) -> [Int]? {
        guard frames.count == slots.count, !slots.isEmpty else { return nil }
        var result: [Int] = []
        for frame in frames {
            guard let slot = bestSlot(for: frame, in: slots), !result.contains(slot) else { return nil }
            result.append(slot)
        }
        return result
    }

    /// The index of the window to focus when moving from `origin` in a direction (dx, dy with
    /// y down), or nil if there's nothing that way. Prefers windows straight ahead and close.
    static func nearestWindow(from origin: CGRect, to candidates: [CGRect], dx: Int, dy: Int) -> Int? {
        var best: (index: Int, score: CGFloat)?
        for (i, frame) in candidates.enumerated() {
            let along = dx != 0 ? CGFloat(dx) * (frame.midX - origin.midX) : CGFloat(dy) * (frame.midY - origin.midY)
            let across = dx != 0 ? abs(frame.midY - origin.midY) : abs(frame.midX - origin.midX)
            // Must be clearly in that direction, and more ahead than off to the side.
            guard along > 8, across <= along * 2 else { continue }
            let score = along + across * 2
            if best == nil || score < best!.score { best = (i, score) }
        }
        return best?.index
    }
}

extension WindowAction {
    /// Linked resizing: when a window goes from `old` to `new`, the windows sitting right
    /// against an edge that moved follow that edge, keeping their far edge where it is.
    /// Returns the new frame for each neighbour that follows, by its index. A neighbour only
    /// counts if it lies along at least half of the shared edge, and it's left alone if
    /// following would squeeze it below a usable size. When a corner moves (a quarter growing
    /// both ways), the window that meets it corner to corner gives way too, so the grown
    /// window never covers the tile diagonally opposite.
    static func linkedFrames(from old: CGRect, to new: CGRect, neighbours: [CGRect], gap: CGFloat) -> [Int: CGRect] {
        let tolerance: CGFloat = 4
        let minimum = CGSize(width: 240, height: 160)
        func shares(_ lo: CGFloat, _ hi: CGFloat, _ oldLo: CGFloat, _ oldHi: CGFloat) -> Bool {
            min(hi, oldHi) - max(lo, oldLo) >= min(hi - lo, oldHi - oldLo) * 0.5
        }
        var result: [Int: CGRect] = [:]
        for (index, frame) in neighbours.enumerated() {
            var next = frame
            let alongside = shares(frame.minY, frame.maxY, old.minY, old.maxY)
            let stacked = shares(frame.minX, frame.maxX, old.minX, old.maxX)
            let rightMoved = abs(new.maxX - old.maxX) > 1, leftMoved = abs(new.minX - old.minX) > 1
            let bottomMoved = abs(new.maxY - old.maxY) > 1, topMoved = abs(new.minY - old.minY) > 1
            let toRight = abs(frame.minX - (old.maxX + gap)) <= tolerance, toLeft = abs(frame.maxX - (old.minX - gap)) <= tolerance
            let below = abs(frame.minY - (old.maxY + gap)) <= tolerance, above = abs(frame.maxY - (old.minY - gap)) <= tolerance
            if ((toRight && rightMoved) || (toLeft && leftMoved)) && ((below && bottomMoved) || (above && topMoved)) {
                // Corner to corner, and the corner itself moved (both of its edges did): it
                // gives way on both axes. (One edge moving can't reach a diagonal window.)
                if toRight, rightMoved { next = CGRect(x: new.maxX + gap, y: next.minY, width: next.maxX - new.maxX - gap, height: next.height) }
                if toLeft, leftMoved { next = CGRect(x: next.minX, y: next.minY, width: new.minX - gap - next.minX, height: next.height) }
                if below, bottomMoved { next = CGRect(x: next.minX, y: new.maxY + gap, width: next.width, height: next.maxY - new.maxY - gap) }
                if above, topMoved { next = CGRect(x: next.minX, y: next.minY, width: next.width, height: new.minY - gap - next.minY) }
            } else if abs(new.maxX - old.maxX) > 1, alongside, abs(frame.minX - (old.maxX + gap)) <= tolerance {
                next = CGRect(x: new.maxX + gap, y: frame.minY, width: frame.maxX - new.maxX - gap, height: frame.height)   // on the right
            } else if abs(new.minX - old.minX) > 1, alongside, abs(frame.maxX - (old.minX - gap)) <= tolerance {
                next = CGRect(x: frame.minX, y: frame.minY, width: new.minX - gap - frame.minX, height: frame.height)       // on the left
            } else if abs(new.maxY - old.maxY) > 1, stacked, abs(frame.minY - (old.maxY + gap)) <= tolerance {
                next = CGRect(x: frame.minX, y: new.maxY + gap, width: frame.width, height: frame.maxY - new.maxY - gap)   // below
            } else if abs(new.minY - old.minY) > 1, stacked, abs(frame.maxY - (old.minY - gap)) <= tolerance {
                next = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: new.minY - gap - frame.minY)       // above
            }
            guard next != frame, next.width >= minimum.width, next.height >= minimum.height else { continue }
            result[index] = next.rounded
        }
        return result
    }
}

extension WindowAction {
    /// Snap Assist: the place that fills what this snap leaves free, and its size step.
    ///
    /// A half leaves the other half (or, when halves cycle, whatever the cycled size leaves:
    /// ⅔ leaves ⅓ and ⅓ leaves ⅔); a third leaves the two-thirds beside it, and the other way
    /// round. Quarters, the centre third and everything else leave no single free place.
    /// `steps` is how many sizes a half cycles through (1 when cycling is off).
    func assistComplement(cycle: Int = 0, steps: Int = 1) -> (action: WindowAction, cycle: Int)? {
        // ½ ↔ ½, ⅔ ↔ ⅓ (see cycleFractions: ½, ⅔, ⅓).
        let step = steps > 1 ? cycle % steps : 0
        let other = steps == 3 ? [0, 2, 1][step] : 0
        switch self {
        case .leftHalf: return (.rightHalf, other)
        case .rightHalf: return (.leftHalf, other)
        case .topHalf: return (.bottomHalf, other)
        case .bottomHalf: return (.topHalf, other)
        case .leftThird: return (.rightTwoThirds, 0)
        case .rightThird: return (.leftTwoThirds, 0)
        case .leftTwoThirds: return (.rightThird, 0)
        case .rightTwoThirds: return (.leftThird, 0)
        default: return nil
        }
    }

    /// Snap Assist: the free place, cut back so it never covers the window that was just
    /// snapped (an app with a minimum width can end up wider than the place it was given).
    /// Nil if too little is left to be worth offering.
    static func freeArea(_ free: CGRect, clearOf window: CGRect, gap: CGFloat) -> CGRect? {
        var area = free
        let overlap = free.intersection(window)
        if !overlap.isNull, overlap.width > 1, overlap.height > 1 {
            // Side by side, or one above the other?
            if abs(free.midX - window.midX) >= abs(free.midY - window.midY) {
                if free.midX > window.midX {
                    area = CGRect(x: window.maxX + gap, y: free.minY, width: free.maxX - window.maxX - gap, height: free.height)
                } else {
                    area = CGRect(x: free.minX, y: free.minY, width: window.minX - gap - free.minX, height: free.height)
                }
            } else if free.midY > window.midY {
                area = CGRect(x: free.minX, y: window.maxY + gap, width: free.width, height: free.maxY - window.maxY - gap)
            } else {
                area = CGRect(x: free.minX, y: free.minY, width: free.width, height: window.minY - gap - free.minY)
            }
        }
        guard area.width >= 300, area.height >= 330 else { return nil }
        return area.rounded
    }
}

extension CGRect {
    /// The frame after dragging one corner by (dx, dy) in AX space; the opposite corner stays put.
    func resizedFromCorner(dx: CGFloat, dy: CGFloat, fromLeft: Bool, fromTop: Bool, minimum: CGSize) -> CGRect {
        let w = Swift.max(minimum.width, width + (fromLeft ? -dx : dx))
        let h = Swift.max(minimum.height, height + (fromTop ? -dy : dy))
        return CGRect(x: fromLeft ? maxX - w : minX, y: fromTop ? maxY - h : minY, width: w, height: h).rounded
    }

    /// Snaps to whole points (apps round fractional AX values inconsistently). Rounds the
    /// *edges* rather than origin and size separately, so adjacent tiles share an edge exactly
    /// and never spill 1pt past the visible frame (e.g. 875 / 2 = 437.5).
    var rounded: CGRect {
        let x0 = minX.rounded(), y0 = minY.rounded()
        return CGRect(x: x0, y: y0, width: maxX.rounded() - x0, height: maxY.rounded() - y0)
    }

    func isApproximately(_ other: CGRect, tolerance: CGFloat = 3) -> Bool {
        abs(minX - other.minX) <= tolerance && abs(minY - other.minY) <= tolerance &&
            abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }
}
