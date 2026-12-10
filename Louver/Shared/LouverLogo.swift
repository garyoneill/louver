import AppKit
import SwiftUI

/// The Louver mark, drawn entirely in code so it's crisp at every size and the app icon can
/// be regenerated with `Scripts/generate_icons.sh`.
///
/// An L for Louver, with a window snapped into its corner: the L is one solid shape, and the
/// square pane nested in it is the window. The menu bar shows it as a monochrome template
/// glyph (the pane as an outline); the app icon shows the L in white and the pane as glass,
/// on Louver blue.
///
/// The construction, all from one square box:
///  • the L's stem and foot are the same thickness;
///  • one gutter separates the pane from the L on both sides;
///  • the L's inner curve is the pane's corner radius plus the gutter, so the two curves are
///    concentric and the gap between them is even all the way round the corner;
///  • every outer corner (L and pane) has the same radius.
enum LouverLogo {

    /// Geometry of the mark (y-up).
    private struct Mark {
        let box: CGRect
        let stem: CGFloat
        let gutter: CGFloat
        let radius: CGFloat

        /// The window: the square the L leaves in its top-right corner, less the gutter.
        var pane: CGRect {
            let side = box.width - stem - gutter
            return CGRect(x: box.maxX - side, y: box.maxY - side, width: side, height: side)
        }

        /// The mark at its natural proportions. `snapped` puts every edge on a whole pixel,
        /// for the small renditions (16–64 px), where a half-pixel edge reads as blur.
        init(in box: CGRect, snapped: Bool = false) {
            if snapped {
                let b = box.integral
                let g = max(1, (b.width * 0.078).rounded())
                self.init(box: b, stem: ((b.width - g) * 0.385).rounded(), gutter: g, radius: max(1, (b.width * 0.105).rounded()))
            } else {
                let g = box.width * 0.078
                self.init(box: box, stem: (box.width - g) * 0.385, gutter: g, radius: box.width * 0.105)
            }
        }

        init(box: CGRect, stem: CGFloat, gutter: CGFloat, radius: CGFloat) {
            self.box = box
            self.stem = stem
            self.gutter = gutter
            self.radius = radius
        }

        /// The L as one outline: up the stem, round its top, down to the inner curve, along
        /// the top of the foot, round its end, and back along the base.
        var letter: CGPath {
            let x0 = box.minX, x1 = box.minX + stem, x3 = box.maxX
            let y0 = box.minY, y1 = box.minY + stem, y3 = box.maxY
            let r = min(radius, stem / 2), inner = radius + gutter
            let path = CGMutablePath()
            path.move(to: CGPoint(x: x0 + r, y: y0))
            path.addArc(tangent1End: CGPoint(x: x3, y: y0), tangent2End: CGPoint(x: x3, y: y1), radius: r)
            path.addArc(tangent1End: CGPoint(x: x3, y: y1), tangent2End: CGPoint(x: x1, y: y1), radius: r)
            path.addArc(tangent1End: CGPoint(x: x1, y: y1), tangent2End: CGPoint(x: x1, y: y3), radius: inner)
            path.addArc(tangent1End: CGPoint(x: x1, y: y3), tangent2End: CGPoint(x: x0, y: y3), radius: r)
            path.addArc(tangent1End: CGPoint(x: x0, y: y3), tangent2End: CGPoint(x: x0, y: y0), radius: r)
            path.addArc(tangent1End: CGPoint(x: x0, y: y0), tangent2End: CGPoint(x: x3, y: y0), radius: r)
            path.closeSubpath()
            return path
        }

        func rounded(_ r: CGRect, _ radius: CGFloat? = nil) -> CGPath {
            let c = min(radius ?? self.radius, r.width / 2, r.height / 2)
            return CGPath(roundedRect: r, cornerWidth: c, cornerHeight: c, transform: nil)
        }
    }

    /// A rounded rectangle with continuous corners, the curve macOS uses for app icons and
    /// windows (it eases into the straight edge instead of meeting it abruptly, as a plain
    /// circular arc does).
    private static func squircle(_ rect: CGRect, radius: CGFloat) -> CGPath {
        RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath
    }

    // MARK: - Menu bar (template) glyph

    /// Monochrome template image; macOS tints it for light/dark menu bars and highlighting.
    ///
    /// Designed on an 18 pt canvas in half-point steps, so every edge lands on a pixel on a
    /// Retina display (and all but the outline's inner edge on a 1× one). The gutter is wider
    /// here than in the app icon: at this size it's what keeps the pane and the L apart.
    static func menuBarImage(pointSize: CGFloat = 18) -> NSImage {
        let image = NSImage(size: NSSize(width: pointSize, height: pointSize), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let u = rect.width / 18
            let mark = Mark(box: CGRect(x: 2.5 * u, y: 2.5 * u, width: 13 * u, height: 13 * u),
                            stem: 4.5 * u, gutter: 1.5 * u, radius: 1.75 * u)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.addPath(mark.letter)
            ctx.fillPath()
            // The pane as an outline, so the L reads first.
            let line = 1.5 * u
            ctx.setLineWidth(line)
            ctx.addPath(mark.rounded(mark.pane.insetBy(dx: line / 2, dy: line / 2), mark.radius - line / 2))
            ctx.strokePath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Louver"
        return image
    }

    // MARK: - Full-colour app icon

    /// Draws the app icon into a square context of `size` *pixels* (y-up, no scaling applied),
    /// on the macOS icon grid: an 824/1024 body with continuous corners and a soft drop shadow.
    ///
    /// Pixels matter: Core Graphics shadows ignore the context's scale, so drawing this into a
    /// scaled context makes every shadow too large for the canvas and cuts it off in a box.
    /// Always draw into a bitmap of the final pixel size (see `appIconImage`).
    static func drawAppIcon(in ctx: CGContext, size: CGFloat) {
        // 128 px and under: the tile's edges on whole pixels too.
        let margin = size <= 128 ? (size * 100 / 1024).rounded() : size * 100 / 1024
        draw(in: ctx, body: CGRect(x: margin, y: margin, width: size - margin * 2, height: size - margin * 2), shadow: true)
    }

    /// Draws the tile into `body` (pixels). Everything is sized from the tile's width, so the
    /// same drawing serves the app icon (tile inset in its canvas, with a drop shadow) and the
    /// logo inside Louver's windows (tile filling its canvas, no shadow).
    private static func draw(in ctx: CGContext, body: CGRect, shadow: Bool) {
        let k = body.width / 824
        // A tile about 100 px wide or less: every edge of the mark on a whole pixel, and less
        // fine detail. At these sizes a half-pixel edge reads as a rough one.
        let small = body.width <= 110
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
            CGColor(colorSpace: space, components: [r, g, b, a])!
        }
        func gradient(_ colors: [CGColor], _ locations: [CGFloat]? = nil) -> CGGradient {
            CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations)!
        }

        ctx.saveGState()

        // Body: Louver blue running into indigo, lit from the top left (the same sky as the
        // menu bar panel's stage).
        let bodyPath = squircle(body, radius: body.width * (185.4 / 824))
        ctx.saveGState()
        if shadow { ctx.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 22 * k, color: color(0, 0, 0, 0.30)) }
        ctx.addPath(bodyPath)
        ctx.setFillColor(color(0.14, 0.34, 0.92))
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(bodyPath)
        ctx.clip()
        ctx.drawLinearGradient(gradient([color(0.40, 0.76, 1.0), color(0.14, 0.42, 0.98), color(0.27, 0.19, 0.76)], [0, 0.52, 1]),
                               start: CGPoint(x: body.minX, y: body.maxY), end: CGPoint(x: body.maxX, y: body.minY), options: [])
        let sheen = CGPoint(x: body.minX + 150 * k, y: body.maxY - 20 * k)
        ctx.drawRadialGradient(gradient([color(1, 1, 1, 0.34), color(1, 1, 1, 0)]),
                               startCenter: sheen, startRadius: 0, endCenter: sheen, endRadius: 620 * k, options: [])
        // Depth at the bottom right, opposite the light.
        let shade = CGPoint(x: body.maxX, y: body.minY)
        ctx.drawRadialGradient(gradient([color(0.05, 0.02, 0.30, 0.28), color(0.05, 0.02, 0.30, 0)]),
                               startCenter: shade, startRadius: 0, endCenter: shade, endRadius: 560 * k, options: [])
        if !small {
            // A glass rim: a hairline of light along the top edge, gone by the middle.
            ctx.saveGState()
            let rim = CGMutablePath()
            rim.addPath(bodyPath)
            rim.addPath(squircle(body.insetBy(dx: 4 * k, dy: 4 * k), radius: (body.width - 8 * k) * (185.4 / 824)))
            ctx.addPath(rim)
            ctx.clip(using: .evenOdd)
            ctx.drawLinearGradient(gradient([color(1, 1, 1, 0.42), color(1, 1, 1, 0)]),
                                   start: CGPoint(x: body.midX, y: body.maxY), end: CGPoint(x: body.midX, y: body.midY), options: [])
            ctx.restoreGState()
        }

        // The mark sits a touch up and to the right of dead centre. Its weight is in the
        // bottom-left (the solid L); centred by its outline, it looks as if it's sliding off.
        let nudge = small ? (9 * k).rounded() : 9 * k
        let inset = small ? (188 * k).rounded() : 188 * k
        let mark = Mark(in: body.insetBy(dx: inset, dy: inset).offsetBy(dx: nudge, dy: nudge), snapped: small)
        let pane = small ? mark.rounded(mark.pane) : squircle(mark.pane, radius: mark.radius * 1.12)

        // The window: glass. It floats a little (a soft shadow that stays outside the pane, so
        // the glass itself isn't darkened), is brighter at the top, and has a light edge.
        if !small {
            ctx.saveGState()
            let outside = CGMutablePath()
            outside.addRect(body)
            outside.addPath(pane)
            ctx.addPath(outside)
            ctx.clip(using: .evenOdd)
            ctx.setShadow(offset: CGSize(width: 0, height: -8 * k), blur: 20 * k, color: color(0.03, 0.06, 0.36, 0.30))
            ctx.addPath(pane)
            ctx.setFillColor(color(1, 1, 1))
            ctx.fillPath()
            ctx.restoreGState()
        }
        ctx.saveGState()
        ctx.addPath(pane)
        ctx.clip()
        ctx.drawLinearGradient(gradient(small ? [color(1, 1, 1, 0.50), color(1, 1, 1, 0.36)] : [color(1, 1, 1, 0.44), color(1, 1, 1, 0.15)]),
                               start: CGPoint(x: 0, y: mark.pane.maxY), end: CGPoint(x: 0, y: mark.pane.minY), options: [])
        if !small {
            // The light edge, drawn inside the pane: strongest at the top, where the light is.
            let edge = 4 * k
            let ring = CGMutablePath()
            ring.addPath(pane)
            ring.addPath(squircle(mark.pane.insetBy(dx: edge, dy: edge), radius: mark.radius * 1.12 - edge))
            ctx.addPath(ring)
            ctx.clip(using: .evenOdd)
            ctx.drawLinearGradient(gradient([color(1, 1, 1, 0.80), color(1, 1, 1, 0.30)]),
                                   start: CGPoint(x: 0, y: mark.pane.maxY), end: CGPoint(x: 0, y: mark.pane.minY), options: [])
        }
        ctx.restoreGState()

        // The L: solid white, floating above the tile and the window.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -12 * k), blur: 28 * k, color: color(0.03, 0.06, 0.36, small ? 0.30 : 0.45))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.addPath(mark.letter)
        ctx.clip()
        ctx.drawLinearGradient(gradient([color(1, 1, 1), color(0.87, 0.92, 1.0)]),
                               start: CGPoint(x: 0, y: mark.box.maxY), end: CGPoint(x: 0, y: mark.box.minY), options: [])
        ctx.endTransparencyLayer()
        ctx.restoreGState()

        ctx.restoreGState()   // body clip
        ctx.restoreGState()
    }

    private static func context(pixels: Int) -> CGContext? {
        let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.interpolationQuality = .high
        return ctx
    }

    /// The app icon drawn from code, cached. Used in the UI instead of
    /// `NSApp.applicationIconImage`, which macOS may serve from a stale icon cache.
    static let icon: NSImage = appIconImage(size: 512)

    /// Full-colour icon with its drop shadow, as an NSImage of `size` points (rendered at 2×).
    static func appIconImage(size: CGFloat = 256) -> NSImage {
        let pixels = Int(size * 2)
        guard let ctx = context(pixels: pixels) else { return NSImage(size: NSSize(width: size, height: size)) }
        drawAppIcon(in: ctx, size: CGFloat(pixels))
        guard let image = ctx.makeImage() else { return NSImage(size: NSSize(width: size, height: size)) }
        return NSImage(cgImage: image, size: NSSize(width: size, height: size))
    }

    private static var tiles: [Int: NSImage] = [:]

    /// The logo for use inside Louver's own windows: just the tile, with no transparent margin
    /// and no drop shadow (give it a SwiftUI shadow, which nothing can clip), drawn for exactly
    /// `points` on a Retina display.
    ///
    /// Drawn at its final size on purpose. Shrinking one large image to 34 points averages
    /// every edge across several pixels, and the L and the tile's curve come out rough.
    static func tile(_ points: CGFloat) -> NSImage {
        let pixels = Int((points * 2).rounded())
        if let cached = tiles[pixels] { return cached }
        let size = NSSize(width: points, height: points)
        guard let ctx = context(pixels: pixels) else { return NSImage(size: size) }
        draw(in: ctx, body: CGRect(x: 0, y: 0, width: pixels, height: pixels), shadow: false)
        guard let image = ctx.makeImage() else { return NSImage(size: size) }
        let result = NSImage(cgImage: image, size: size)
        tiles[pixels] = result
        return result
    }
}
