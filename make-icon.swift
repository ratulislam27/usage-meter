import AppKit

// Draws the app icon into an .iconset folder: swift make-icon.swift <folder>
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(pixels) / 1024

    let body = NSBezierPath(roundedRect: NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s),
                            xRadius: 185 * s, yRadius: 185 * s)
    NSGradient(starting: NSColor(red: 0.17, green: 0.19, blue: 0.24, alpha: 1),
               ending: NSColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 1))!.draw(in: body, angle: -90)

    let bars: [(y: CGFloat, fill: CGFloat, color: NSColor)] = [
        (590, 0.80, NSColor(red: 0.93, green: 0.55, blue: 0.33, alpha: 1)),
        (362, 0.45, NSColor(red: 0.35, green: 0.65, blue: 1.00, alpha: 1)),
    ]
    for bar in bars {
        func capsule(_ width: CGFloat, _ color: NSColor) {
            color.setFill()
            NSBezierPath(roundedRect: NSRect(x: 222 * s, y: bar.y * s, width: width * s, height: 100 * s),
                         xRadius: 50 * s, yRadius: 50 * s).fill()
        }
        capsule(580, NSColor(white: 1, alpha: 0.14))
        capsule(580 * bar.fill, bar.color)
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: folder.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: folder.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
