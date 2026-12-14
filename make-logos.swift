import AppKit

// Prepares the Claude and Codex marks: swift make-logos.swift <folder>
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

// Claude: the menu bar spark, a one-colour template that the app tints.
let spark = URL(fileURLWithPath: "/Applications/Claude.app/Contents/Resources/TrayIconTemplate@3x.png")
try Data(contentsOf: spark).write(to: folder.appendingPathComponent("claude.png"))

// Codex: the supplied artwork, trimmed to the mark and scaled down.
guard let art = NSImage(contentsOfFile: "Assets/codex.webp")?.cgImage(forProposedRect: nil, context: nil, hints: nil)
else { fatalError("Assets/codex.webp is missing") }

let source = NSBitmapImageRep(cgImage: art)
var minX = art.width, minY = art.height, maxX = 0, maxY = 0
for y in 0..<art.height {
    for x in 0..<art.width where source.colorAt(x: x, y: y)!.alphaComponent > 0.5 {
        minX = min(minX, x); maxX = max(maxX, x)
        minY = min(minY, y); maxY = max(maxY, y)
    }
}
let mark = art.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))!

let side = 128
let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
context.interpolationQuality = .high
let scale = CGFloat(side) / CGFloat(max(mark.width, mark.height))
let size = CGSize(width: CGFloat(mark.width) * scale, height: CGFloat(mark.height) * scale)
context.draw(mark, in: CGRect(x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2,
                              width: size.width, height: size.height))
let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
try png.write(to: folder.appendingPathComponent("codex.png"))
