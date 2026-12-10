import SwiftUI

/// Louver's one icon family: every action is a miniature screen showing what happens to the
/// window. Regions are where windows land; a faint region is a window that's there but isn't
/// the one acted on; the few actions that aren't a place (undo, larger, smaller, full height)
/// carry one small mark, all drawn with the same stroke. Nothing here is an SF Symbol, so the
/// menu bar panel, the shortcut list and the cheat sheet all speak the same language.
struct ActionGlyph: View {
    let action: WindowAction
    var highlighted = false
    /// Off when the caller draws its own card behind the glyph (the panel's buttons).
    var showsTile = true
    /// The tile's corner radius, when the caller's card dictates it.
    var radius: CGFloat?
    /// The resting colour of the regions, when the caller has its own (the panel's zones).
    var tint: Color?
    /// The colour of the miniature screen itself, when it sits on something other than a
    /// plain background (a keycap).
    var tileFill: Color?

    /// The label colour, lit a little from above, so the shapes read as surfaces, not flat grey.
    static var ink: LinearGradient {
        LinearGradient(colors: [Color.primary.opacity(0.66), Color.primary.opacity(0.46)], startPoint: .top, endPoint: .bottom)
    }

    private struct Piece {
        var rect: CGRect
        var faint = false
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let tileRadius = radius ?? min(8, size.height * 0.25)
            let inset = min(5, max(3, size.height * 0.156))
            let regionRadius = max(1.5, tileRadius - inset)
            let stroke = min(2, max(1.3, size.height * 0.075))
            let tiles = self.tiles(in: size)
            ZStack(alignment: .topLeading) {
                if showsTile {
                    ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in
                        RoundedRectangle(cornerRadius: tileRadius, style: .continuous)
                            .fill(highlighted ? Brand.skyBottom.opacity(0.18) : tileFill ?? Color.primary.opacity(0.06))
                            .frame(width: tile.width, height: tile.height)
                            .offset(x: tile.minX, y: tile.minY)
                    }
                }
                let inner = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
                let pieces = self.pieces(in: inner, tiles: tiles, inset: inset)
                // Regions, with any mark cut out of them.
                ZStack(alignment: .topLeading) {
                    ForEach(Array(pieces.enumerated()), id: \.offset) { _, piece in
                        RoundedRectangle(cornerRadius: regionRadius, style: .continuous)
                            .fill(fill)
                            .opacity(piece.faint ? 0.34 : 1)
                            .frame(width: piece.rect.width, height: piece.rect.height)
                            .offset(x: piece.rect.minX, y: piece.rect.minY)
                    }
                    if let cut = cutout(in: inner) {
                        cut.stroke(Color.black, style: StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round))
                            .blendMode(.destinationOut)
                    }
                }
                .compositingGroup()
                // A mark drawn on the bare screen (undo has no place to show).
                if let line = line(in: inner) {
                    line.stroke(fill, style: StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .animation(.easeOut(duration: 0.12), value: highlighted)
        .accessibilityHidden(true)
    }

    private var fill: AnyShapeStyle {
        highlighted ? AnyShapeStyle(Brand.sky) : tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(Self.ink)
    }

    /// One screen for most actions; two, side by side, for moving between displays.
    private func tiles(in size: CGSize) -> [CGRect] {
        guard action == .nextDisplay || action == .previousDisplay else { return [CGRect(origin: .zero, size: size)] }
        let gap = max(2, size.width * 0.07)
        let width = (size.width - gap) / 2
        return [CGRect(x: 0, y: 0, width: width, height: size.height),
                CGRect(x: width + gap, y: 0, width: width, height: size.height)]
    }

    /// The window shapes an action produces, in SwiftUI's top-left coordinate space.
    private func pieces(in b: CGRect, tiles: [CGRect], inset: CGFloat) -> [Piece] {
        let g: CGFloat = 1.5
        let w = b.width, h = b.height
        let left = CGRect(x: b.minX, y: b.minY, width: w / 2 - g, height: h)
        let right = CGRect(x: b.midX + g, y: b.minY, width: w / 2 - g, height: h)
        let top = CGRect(x: b.minX, y: b.minY, width: w, height: h / 2 - g)
        let bottom = CGRect(x: b.minX, y: b.midY + g, width: w, height: h / 2 - g)
        switch action {
        case .leftHalf: return [Piece(rect: left)]
        case .rightHalf: return [Piece(rect: right)]
        case .topHalf: return [Piece(rect: top)]
        case .bottomHalf: return [Piece(rect: bottom)]
        case .topLeft: return [Piece(rect: CGRect(x: b.minX, y: b.minY, width: w / 2 - g, height: h / 2 - g))]
        case .topRight: return [Piece(rect: CGRect(x: b.midX + g, y: b.minY, width: w / 2 - g, height: h / 2 - g))]
        case .bottomLeft: return [Piece(rect: CGRect(x: b.minX, y: b.midY + g, width: w / 2 - g, height: h / 2 - g))]
        case .bottomRight: return [Piece(rect: CGRect(x: b.midX + g, y: b.midY + g, width: w / 2 - g, height: h / 2 - g))]
        case .leftThird: return [Piece(rect: CGRect(x: b.minX, y: b.minY, width: w / 3 - g, height: h))]
        case .centerThird: return [Piece(rect: CGRect(x: b.minX + w / 3 + g / 2, y: b.minY, width: w / 3 - g, height: h))]
        case .rightThird: return [Piece(rect: CGRect(x: b.maxX - w / 3 + g, y: b.minY, width: w / 3 - g, height: h))]
        case .leftTwoThirds: return [Piece(rect: CGRect(x: b.minX, y: b.minY, width: w * 2 / 3 - g, height: h))]
        case .rightTwoThirds: return [Piece(rect: CGRect(x: b.minX + w / 3 + g, y: b.minY, width: w * 2 / 3 - g, height: h))]
        case .fill: return [Piece(rect: b)]
        case .almostFill: return [Piece(rect: b.insetBy(dx: w * 0.09, dy: h * 0.13))]
        case .center: return [Piece(rect: b.insetBy(dx: w * 0.24, dy: h * 0.2))]
        case .maximizeHeight: return [Piece(rect: column(in: b))]
        case .maximizeWidth: return [Piece(rect: band(in: b))]
        case .larger, .smaller: return [Piece(rect: sized(in: b))]
        case .restore: return []
        case .sideBySide: return [Piece(rect: left), Piece(rect: right)]
        case .tileAll:
            return [CGRect(x: b.minX, y: b.minY, width: w / 2 - g, height: h / 2 - g),
                    CGRect(x: b.midX + g, y: b.minY, width: w / 2 - g, height: h / 2 - g),
                    CGRect(x: b.minX, y: b.midY + g, width: w / 2 - g, height: h / 2 - g),
                    CGRect(x: b.midX + g, y: b.midY + g, width: w / 2 - g, height: h / 2 - g)].map { Piece(rect: $0) }
        // Two windows: the one you move to is solid, the one you leave is faint.
        case .focusLeft: return [Piece(rect: left), Piece(rect: right, faint: true)]
        case .focusRight: return [Piece(rect: left, faint: true), Piece(rect: right)]
        case .focusUp: return [Piece(rect: top), Piece(rect: bottom, faint: true)]
        case .focusDown: return [Piece(rect: top, faint: true), Piece(rect: bottom)]
        // Two displays: the window sits on the one it moves to.
        case .nextDisplay, .previousDisplay:
            guard tiles.count == 2 else { return [] }
            return [Piece(rect: tiles[action == .nextDisplay ? 1 : 0].insetBy(dx: inset, dy: inset))]
        // A row of apps, the one you land on solid.
        case .previousApp, .nextApp:
            let gap: CGFloat = 2
            let side = min(h, (w - gap * 2) / 3)
            let x0 = b.midX - (side * 3 + gap * 2) / 2
            return (0..<3).map { i in
                Piece(rect: CGRect(x: x0 + CGFloat(i) * (side + gap), y: b.midY - side / 2, width: side, height: side),
                      faint: i != (action == .nextApp ? 2 : 0))
            }
        }
    }

    /// Full Height: a centred column, a little wider than a third so the two don't look alike.
    private func column(in b: CGRect) -> CGRect {
        CGRect(x: b.midX - b.width * 0.22, y: b.minY, width: b.width * 0.44, height: b.height)
    }

    /// Full Width: a band from side to side, the column turned on its side.
    private func band(in b: CGRect) -> CGRect {
        CGRect(x: b.minX, y: b.midY - b.height * 0.3, width: b.width, height: b.height * 0.6)
    }

    /// Larger and Smaller share one window; the mark says which way it goes.
    private func sized(in b: CGRect) -> CGRect {
        b.insetBy(dx: b.width * 0.13, dy: b.height * 0.06)
    }

    /// A mark cut out of the action's region.
    private func cutout(in b: CGRect) -> Path? {
        switch action {
        case .larger, .smaller:
            let r = sized(in: b)
            let arm = min(r.width, r.height) * 0.24
            var path = Path()
            path.move(to: CGPoint(x: r.midX - arm, y: r.midY))
            path.addLine(to: CGPoint(x: r.midX + arm, y: r.midY))
            if action == .larger {
                path.move(to: CGPoint(x: r.midX, y: r.midY - arm))
                path.addLine(to: CGPoint(x: r.midX, y: r.midY + arm))
            }
            return path
        case .maximizeHeight:
            // An arrow running the height of the column, a head at each end.
            let r = column(in: b)
            let head = min(r.width * 0.26, r.height * 0.17)
            let pad = max(2.2, r.height * 0.17)
            let top = r.minY + pad, bottom = r.maxY - pad
            var path = Path()
            path.move(to: CGPoint(x: r.midX, y: top))
            path.addLine(to: CGPoint(x: r.midX, y: bottom))
            path.move(to: CGPoint(x: r.midX - head, y: top + head))
            path.addLine(to: CGPoint(x: r.midX, y: top))
            path.addLine(to: CGPoint(x: r.midX + head, y: top + head))
            path.move(to: CGPoint(x: r.midX - head, y: bottom - head))
            path.addLine(to: CGPoint(x: r.midX, y: bottom))
            path.addLine(to: CGPoint(x: r.midX + head, y: bottom - head))
            return path
        case .maximizeWidth:
            // The same arrow, running the width of the band.
            let r = band(in: b)
            let head = min(r.height * 0.26, r.width * 0.12)
            let pad = max(2.2, r.width * 0.14)
            let left = r.minX + pad, right = r.maxX - pad
            var path = Path()
            path.move(to: CGPoint(x: left, y: r.midY))
            path.addLine(to: CGPoint(x: right, y: r.midY))
            path.move(to: CGPoint(x: left + head, y: r.midY - head))
            path.addLine(to: CGPoint(x: left, y: r.midY))
            path.addLine(to: CGPoint(x: left + head, y: r.midY + head))
            path.move(to: CGPoint(x: right - head, y: r.midY - head))
            path.addLine(to: CGPoint(x: right, y: r.midY))
            path.addLine(to: CGPoint(x: right - head, y: r.midY + head))
            return path
        default:
            return nil
        }
    }

    /// Undo: an arrow turning back on itself, drawn straight onto the screen.
    private func line(in b: CGRect) -> Path? {
        guard action == .restore else { return nil }
        let height = b.height * 0.5
        let width = min(b.width * 0.6, height * 2.1)
        let head = height * 0.42
        let x0 = b.midX - width / 2, x1 = b.midX + width / 2 - height / 2
        // Sits a little low, so the arrowhead above the top stroke is centred with it.
        let y1 = b.midY - height / 2 + head * 0.3, y2 = y1 + height
        var path = Path()
        path.move(to: CGPoint(x: x0, y: y1))
        path.addLine(to: CGPoint(x: x1, y: y1))
        path.addArc(center: CGPoint(x: x1, y: (y1 + y2) / 2), radius: height / 2,
                    startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: x0 + height * 0.35, y: y2))
        path.move(to: CGPoint(x: x0 + head, y: y1 - head))
        path.addLine(to: CGPoint(x: x0, y: y1))
        path.addLine(to: CGPoint(x: x0 + head, y: y1 + head))
        return path
    }
}
