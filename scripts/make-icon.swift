// Draws Almost Human's app icon: the website's ring of sparks on matte frosted glass, with the warm light behind it.
// Run: swift scripts/make-icon.swift Resources/AppIcon.icns   (or a .png path for a 1024 preview)
import AppKit
import SwiftUI
func rgb(_ hex: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}

/// website brand/mark.svg (300 x 300, y down): a dot, then seven sparks growing round to the bottom one.
let sparks = """
M229.90,70.10 Q219.58,82.12 223.19,87.42 Q217.88,83.81 205.86,94.14 Q216.19,82.12 212.58,76.81 Q217.88,80.42 229.90,70.10Z
M268.44,150.00 Q247.58,151.58 246.00,159.90 Q244.42,151.58 223.56,150.00 Q244.42,148.42 246.00,140.10 Q247.58,148.42 268.44,150.00Z
M238.08,238.08 Q217.88,220.73 208.97,226.79 Q215.03,217.88 197.69,197.69 Q217.88,215.03 226.79,208.97 Q220.73,217.88 238.08,238.08Z
M150.00,280.00 Q147.60,248.40 135.00,246.00 Q147.60,243.60 150.00,212.00 Q152.40,243.60 165.00,246.00 Q152.40,248.40 150.00,280.00Z
M61.92,238.08 Q79.27,217.88 73.21,208.97 Q82.12,215.03 102.31,197.69 Q84.97,217.88 91.03,226.79 Q82.12,220.73 61.92,238.08Z
M31.56,150.00 Q52.42,148.42 54.00,140.10 Q55.58,148.42 76.44,150.00 Q55.58,151.58 54.00,159.90 Q52.42,151.58 31.56,150.00Z
M70.10,70.10 Q82.12,80.42 87.42,76.81 Q83.81,82.12 94.14,94.14 Q82.12,83.81 76.81,87.42 Q80.42,82.12 70.10,70.10Z
"""

func mark(_ s: CGFloat) -> CGPath {
    // The 300-unit drawing, sized to the tile and centred on what is seen (the bottom spark reaches further).
    let k = s * 0.0024
    func pt(_ t: Substring) -> CGPoint {
        let v = t.split(separator: ",").map { CGFloat(Double($0)!) }
        return CGPoint(x: s / 2 + (v[0] - 150) * k, y: s / 2 - (v[1] - 158) * k)
    }
    let p = CGMutablePath()
    let d = pt("150,54"), r = 9.5 * k
    p.addEllipse(in: CGRect(x: d.x - r, y: d.y - r, width: 2 * r, height: 2 * r))
    for line in sparks.split(separator: "\n") {
        var words = line.dropLast().split(separator: " ")[...]
        p.move(to: pt(words.removeFirst().dropFirst()))
        while !words.isEmpty {
            let control = pt(words.removeFirst().dropFirst())
            p.addQuadCurve(to: pt(words.removeFirst()), control: control)
        }
        p.closeSubpath()
    }
    return p
}

func render(_ px: Int) -> Data {
    let s = CGFloat(px), space = CGColorSpace(name: CGColorSpace.sRGB)!
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let tile = CGRect(x: s * 0.098, y: s * 0.098, width: s * 0.804, height: s * 0.804)
    // Apple's continuous corner, so the curve flows into the sides with no visible join.
    let shape = RoundedRectangle(cornerRadius: s * 0.19, style: .continuous).path(in: tile).cgPath
    func gradient(_ colors: [CGColor]) -> CGGradient { CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)! }
    func glow(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ hex: Int, _ a: CGFloat) {
        let at = CGPoint(x: s * x, y: s * y)
        c.drawRadialGradient(gradient([rgb(hex, a), rgb(hex, a * 0.45), rgb(hex, 0)]), startCenter: at, startRadius: 0,
                             endCenter: at, endRadius: s * radius, options: [])
    }
    /// Soft light or shade that starts at the rim and fades inwards. `down` moves it: positive hugs the top edge.
    func rim(_ color: CGColor, blur: CGFloat, down: CGFloat) {
        c.saveGState()
        c.addPath(shape); c.clip()
        c.setShadow(offset: CGSize(width: 0, height: -s * down), blur: s * blur, color: color)
        c.addRect(tile.insetBy(dx: -s * 0.3, dy: -s * 0.3)); c.addPath(shape)
        c.setFillColor(rgb(0xFFFFFF)); c.fillPath(using: .evenOdd)
        c.restoreGState()
    }

    // A wide, faint shadow and a close one: the pane rests on the surface.
    for (drop, blur, a) in [(0.022, 0.060, 0.20), (0.004, 0.010, 0.10)] as [(CGFloat, CGFloat, CGFloat)] {
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -s * drop), blur: s * blur, color: rgb(0x1E2233, a))
        c.addPath(shape); c.setFillColor(rgb(0xEDEDEF)); c.fillPath()
        c.restoreGState()
    }

    c.saveGState()
    c.addPath(shape); c.clip()
    c.drawLinearGradient(gradient([rgb(0xFBFBFC), rgb(0xEFEFF1), rgb(0xE2E2E6)]),
                         start: CGPoint(x: tile.minX, y: tile.maxY), end: CGPoint(x: tile.maxX, y: tile.minY), options: [])
    // What a frosted pane does to the room behind it: broad, barely-there patches of light and tone.
    glow(0.28, 0.80, 0.52, 0xFFFFFF, 0.95)
    glow(0.84, 0.22, 0.46, 0xC9CCD8, 0.40)
    glow(0.20, 0.14, 0.42, 0xF3E7DE, 0.55)
    // Matte: a fine, even grain.
    if px >= 128 {
        var seed: UInt64 = 7
        let step = max(1, CGFloat(px) / 640)
        for y in stride(from: tile.minY, to: tile.maxY, by: step) {
            for x in stride(from: tile.minX, to: tile.maxX, by: step) {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let n = CGFloat(seed >> 56) / 255 - 0.5
                c.setFillColor(rgb(n > 0 ? 0xFFFFFF : 0x3A3D48, abs(n) * 0.085))
                c.fill(CGRect(x: x, y: y, width: step, height: step))
            }
        }
    }
    c.restoreGState()

    // The edge, with no drawn line: thickness shows as light and shade melting into the face.
    rim(rgb(0x8E92A6, 0.30), blur: 0.070, down: -0.016)
    rim(rgb(0xFFFFFF, 1), blur: 0.050, down: 0.012)
    rim(rgb(0xFFFFFF, 1), blur: 0.014, down: 0.004)
    rim(rgb(0x9296A8, 0.34), blur: 0.010, down: -0.003)

    // The logo, pressed just above the glass. Small sizes are thickened so the sparks don't vanish.
    let logo = mark(s)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -s * 0.008), blur: s * 0.018, color: rgb(0x1E2233, 0.22))
    c.setFillColor(rgb(0x0A0A0A))
    c.setStrokeColor(rgb(0x0A0A0A))
    c.beginTransparencyLayer(auxiliaryInfo: nil)
    c.addPath(logo); c.fillPath()
    if px <= 64 { c.addPath(logo); c.setLineWidth(s * 0.022); c.setLineJoin(.round); c.strokePath() }
    c.endTransparencyLayer()
    c.restoreGState()

    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

let args = CommandLine.arguments.dropFirst()
if let png = args.first(where: { $0.hasSuffix(".png") }) {
    try render(1024).write(to: URL(fileURLWithPath: png))
    print("wrote \(png)")
    exit(0)
}
let out = URL(fileURLWithPath: args.first ?? "AppIcon.icns")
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
