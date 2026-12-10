// Renders the Louver app icon PNGs into the asset catalog.
// Run via Scripts/generate_icons.sh (compiles this together with LouverLogo.swift).
import AppKit

let output = CommandLine.arguments.dropFirst().first ?? "Louver/Resources/Assets.xcassets/AppIcon.appiconset"

// (filename, pixel size)
let renditions: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]

for (name, px) in renditions {
    guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { fatalError("context") }
    ctx.interpolationQuality = .high
    LouverLogo.drawAppIcon(in: ctx, size: CGFloat(px))
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: URL(fileURLWithPath: output).appendingPathComponent(name))
    print("wrote \(name)")
}
