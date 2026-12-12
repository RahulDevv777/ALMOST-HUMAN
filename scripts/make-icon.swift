// Draws Almost Human's app icon: a soft violet gradient tile with the white honeycomb of hexagons.
// Run: swift scripts/make-icon.swift Resources/AppIcon.icns
import AppKit

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let tile = NSRect(x: s * 0.098, y: s * 0.098, width: s * 0.804, height: s * 0.804)
    let path = NSBezierPath(roundedRect: tile, xRadius: s * 0.18, yRadius: s * 0.18)
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    NSGradient(colors: [NSColor(red: 0.62, green: 0.52, blue: 0.98, alpha: 1), NSColor(red: 0.42, green: 0.27, blue: 0.84, alpha: 1),
                        NSColor(red: 0.24, green: 0.12, blue: 0.55, alpha: 1)], atLocations: [0, 0.5, 1], colorSpace: .deviceRGB)!
        .draw(in: tile, angle: -60)
    // A soft glow at the top left, like frosted glass.
    NSGradient(colors: [NSColor(white: 1, alpha: 0.28), NSColor(white: 1, alpha: 0)])!
        .draw(fromCenter: NSPoint(x: s * 0.30, y: s * 0.78), radius: 0, toCenter: NSPoint(x: s * 0.30, y: s * 0.78), radius: s * 0.55, options: [])
    NSGraphicsContext.restoreGraphicsState()
    NSColor(white: 1, alpha: 0.18).setStroke()
    path.lineWidth = max(1, s * 0.004)
    path.stroke()
    let cfg = NSImage.SymbolConfiguration(pointSize: s * 0.5, weight: .medium).applying(.init(paletteColors: [.white]))
    if let sym = NSImage(systemSymbolName: "circle.hexagongrid", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
        let w = sym.size.width, h = sym.size.height
        sym.draw(in: NSRect(x: (s - w) / 2, y: (s - h) / 2, width: w, height: h))
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.icns")
let set = FileManager.default.temporaryDirectory.appendingPathComponent("almost-human-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: set.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(base * 2).write(to: set.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", out.path]
try p.run(); p.waitUntilExit()
try? FileManager.default.removeItem(at: set)
print(p.terminationStatus == 0 ? "wrote \(out.path)" : "iconutil failed")
