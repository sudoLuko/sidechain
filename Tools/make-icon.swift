// Draws the app icon and writes an .iconset folder. Run through scripts/make-icon.sh.
// The mark is a row of level bars dipping in the middle: music ducking under a voice.
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Sidechain.iconset"
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func render(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(pixels) / 1024

    // Rounded square on Apple's icon grid: 824 pt body inside a 1024 pt canvas.
    let body = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185 * s, yRadius: 185 * s)

    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = 24 * s
    shadow.shadowOffset = NSSize(width: 0, height: -10 * s)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor.black.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    let top = NSColor(srgbRed: 0.36, green: 0.30, blue: 0.95, alpha: 1)
    let bottom = NSColor(srgbRed: 0.10, green: 0.08, blue: 0.32, alpha: 1)
    NSGradient(starting: bottom, ending: top)!.draw(in: shape, angle: 90)

    // Seven bars; the middle ones are pushed down.
    let heights: [CGFloat] = [0.92, 0.70, 0.40, 0.20, 0.40, 0.70, 0.92]
    let barWidth = 58 * s, gap = 34 * s, maxHeight = 470 * s
    let total = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * gap
    var x = body.midX - total / 2
    for (index, h) in heights.enumerated() {
        let height = maxHeight * h
        let rect = NSRect(x: x, y: body.midY - height / 2, width: barWidth, height: height)
        let ducked = index == heights.count / 2
        (ducked ? NSColor(srgbRed: 1.0, green: 0.78, blue: 0.30, alpha: 1) : NSColor.white).setFill()
        NSBezierPath(roundedRect: rect, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
        x += barWidth + gap
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let sizes: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256),
    ("icon_256x256@2x", 512), ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, pixels) in sizes {
    try render(pixels).write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}
