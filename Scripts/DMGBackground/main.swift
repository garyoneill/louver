import AppKit

// Draws the picture behind the disk image's window: build/dmg/background.png and @2x.
// The window is 660 × 420 points; Louver sits at (167, 210) and Applications at (487, 210),
// as Scripts/make_dmg.sh places them. Usage: swift Scripts/DMGBackground/main.swift <out dir>

let size = CGSize(width: 660, height: 420)
let louver = CGPoint(x: 167, y: 210), applications = CGPoint(x: 487, y: 210)   // from the top
let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build/dmg")
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func render(scale: CGFloat) -> Data {
    let w = Int(size.width * scale), h = Int(size.height * scale)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: scale, y: scale)
    // Work top-down, like the Finder's coordinates.
    ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1)

    // A pale sky, lighter at the top: light enough for the Finder's dark icon labels.
    let sky = CGGradient(colorsSpace: space, colors: [
        CGColor(srgbRed: 0.97, green: 0.98, blue: 1.00, alpha: 1),
        CGColor(srgbRed: 0.88, green: 0.93, blue: 1.00, alpha: 1)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
    // A soft glow under each icon.
    for p in [louver, applications] {
        let glow = CGGradient(colorsSpace: space, colors: [
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.95), CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0)] as CFArray,
            locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: p, startRadius: 0, endCenter: p, endRadius: 115, options: [])
    }

    // The arrow: a gentle arc from Louver to Applications, in Louver's blue. Its ends are set
    // from where the Finder actually draws the two icons at 128 points (measured from the
    // window): Louver's artwork ends at x 221, the folder's begins at x 425, and both are
    // centred on y 214. (The pair sits 3 points left of the icons' nominal places so the
    // two artworks together are centred in the window: the folder's art is wider.) The arrow keeps the same 26-point gap from each, on that centre line.
    let blue = CGColor(srgbRed: 0.16, green: 0.45, blue: 0.96, alpha: 1)
    let lineWidth: CGFloat = 5, gap: CGFloat = 26, centreY: CGFloat = 214
    let tail = CGPoint(x: 221 + gap + lineWidth / 2, y: centreY)      // the round cap reaches back to 221 + gap
    let tip = CGPoint(x: 425 - gap, y: centreY)
    let control = CGPoint(x: (tail.x + tip.x) / 2, y: centreY - 46)
    // Direction of travel at the tip, for the head.
    let dx = tip.x - control.x, dy = tip.y - control.y, len = hypot(dx, dy)
    let ux = dx / len, uy = dy / len
    let head: CGFloat = 18, halfWidth: CGFloat = 10.5
    let base = CGPoint(x: tip.x - ux * head, y: tip.y - uy * head)
    ctx.setStrokeColor(blue)
    ctx.setLineWidth(lineWidth); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    ctx.move(to: tail)
    // The line stops inside the head, so no stroke shows past its point.
    ctx.addQuadCurve(to: CGPoint(x: tip.x - ux * head * 0.6, y: tip.y - uy * head * 0.6), control: control)
    ctx.strokePath()
    ctx.setFillColor(blue)
    ctx.move(to: tip)
    ctx.addLine(to: CGPoint(x: base.x - uy * halfWidth, y: base.y + ux * halfWidth))
    ctx.addLine(to: CGPoint(x: base.x + uy * halfWidth, y: base.y - ux * halfWidth))
    ctx.closePath(); ctx.fillPath()

    // Words: drawn with AppKit in a flipped graphics context.
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
    func text(_ string: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, y: CGFloat) {
        let style = NSMutableParagraphStyle(); style.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                         .foregroundColor: color, .paragraphStyle: style]
        (string as NSString).draw(in: CGRect(x: 0, y: y, width: size == 0 ? 0 : 660, height: size * 1.5), withAttributes: attributes)
    }
    text("Drag Louver into Applications", size: 22, weight: .semibold,
         color: NSColor(srgbRed: 0.10, green: 0.16, blue: 0.32, alpha: 1), y: 46)
    text("Then open it from Applications. A short welcome tour takes it from there.", size: 13, weight: .regular,
         color: NSColor(srgbRed: 0.28, green: 0.34, blue: 0.48, alpha: 1), y: 358)
    NSGraphicsContext.restoreGraphicsState()

    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    rep.size = size   // 72 dpi at 1x, 144 dpi at 2x
    return rep.representation(using: .png, properties: [:])!
}

try! render(scale: 1).write(to: outDir.appendingPathComponent("background.png"))
try! render(scale: 2).write(to: outDir.appendingPathComponent("background@2x.png"))
print("Drew \(outDir.path)/background.png and background@2x.png")
