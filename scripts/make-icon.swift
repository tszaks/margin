// Draws the Margin app icon (a notebook page with a red margin line) into the asset catalog.
// Run:  swift scripts/make-icon.swift Margin/Resources/Assets.xcassets/AppIcon.appiconset
import AppKit

let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.appiconset")
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func render(size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let s = CGFloat(size) / 1024
    func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect { NSRect(x: x * s, y: y * s, width: w * s, height: h * s) }

    // page with shadow
    let page = r(100, 100, 824, 824)
    let path = NSBezierPath(roundedRect: page, xRadius: 185 * s, yRadius: 185 * s)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowOffset = NSSize(width: 0, height: -12 * s)
    shadow.shadowBlurRadius = 24 * s
    shadow.set()
    NSColor(calibratedRed: 0.98, green: 0.97, blue: 0.94, alpha: 1).setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()

    path.addClip()
    let gradient = NSGradient(starting: NSColor(calibratedWhite: 1, alpha: 0.9), ending: NSColor(calibratedRed: 0.93, green: 0.91, blue: 0.86, alpha: 1))!
    gradient.draw(in: page, angle: -90)

    // ruled lines
    NSColor(calibratedRed: 0.62, green: 0.74, blue: 0.88, alpha: 0.7).setFill()
    for i in 0..<9 { r(100, 205 + CGFloat(i) * 78, 824, 5).fill() }
    // red margin line
    NSColor(calibratedRed: 0.88, green: 0.28, blue: 0.27, alpha: 1).setFill()
    r(330, 100, 9, 824).fill()
    // text bars to the right of the margin
    NSColor(calibratedWhite: 0.16, alpha: 1).setFill()
    let widths: [CGFloat] = [440, 380, 470, 300]
    for (i, w) in widths.enumerated() {
        NSBezierPath(roundedRect: r(380, 694 - CGFloat(i) * 156, w, 34), xRadius: 17 * s, yRadius: 17 * s).fill()
    }
    // short notes to the left of the margin
    NSColor(calibratedRed: 0.88, green: 0.28, blue: 0.27, alpha: 0.85).setFill()
    for (i, w) in [90, 60, 100, 50].enumerated() {
        NSBezierPath(roundedRect: r(190, 694 - CGFloat(i) * 156, CGFloat(w), 30), xRadius: 15 * s, yRadius: 15 * s).fill()
    }
    NSGraphicsContext.current = nil
    return rep.representation(using: .png, properties: [:])!
}

let entries: [(name: String, points: Int, scale: Int)] = [
    ("icon_16x16", 16, 1), ("icon_16x16@2x", 16, 2), ("icon_32x32", 32, 1), ("icon_32x32@2x", 32, 2),
    ("icon_128x128", 128, 1), ("icon_128x128@2x", 128, 2), ("icon_256x256", 256, 1), ("icon_256x256@2x", 256, 2),
    ("icon_512x512", 512, 1), ("icon_512x512@2x", 512, 2),
]
var images = [[String: String]]()
for e in entries {
    try render(size: e.points * e.scale).write(to: outDir.appendingPathComponent("\(e.name).png"))
    images.append(["filename": "\(e.name).png", "idiom": "mac", "scale": "\(e.scale)x", "size": "\(e.points)x\(e.points)"])
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: outDir.appendingPathComponent("Contents.json"))
print("wrote \(entries.count) icons to \(outDir.path)")
