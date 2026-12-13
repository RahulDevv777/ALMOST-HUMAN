import AppKit
import SwiftUI

/// Almost Human's mark: a dot and seven sparks in a ring, the same logo as the website and the app icon.
struct AssistantMark: Shape {
    /// From the website's brand/mark.svg (300 x 300, y down). Each spark: a start, then (control, end) pairs.
    private static let sparks: [[(CGFloat, CGFloat)]] = [
        [(229.9, 70.1), (219.58, 82.12), (223.19, 87.42), (217.88, 83.81), (205.86, 94.14), (216.19, 82.12), (212.58, 76.81), (217.88, 80.42), (229.9, 70.1)],
        [(268.44, 150), (247.58, 151.58), (246, 159.9), (244.42, 151.58), (223.56, 150), (244.42, 148.42), (246, 140.1), (247.58, 148.42), (268.44, 150)],
        [(238.08, 238.08), (217.88, 220.73), (208.97, 226.79), (215.03, 217.88), (197.69, 197.69), (217.88, 215.03), (226.79, 208.97), (220.73, 217.88), (238.08, 238.08)],
        [(150, 280), (147.6, 248.4), (135, 246), (147.6, 243.6), (150, 212), (152.4, 243.6), (165, 246), (152.4, 248.4), (150, 280)],
        [(61.92, 238.08), (79.27, 217.88), (73.21, 208.97), (82.12, 215.03), (102.31, 197.69), (84.97, 217.88), (91.03, 226.79), (82.12, 220.73), (61.92, 238.08)],
        [(31.56, 150), (52.42, 148.42), (54, 140.1), (55.58, 148.42), (76.44, 150), (55.58, 151.58), (54, 159.9), (52.42, 151.58), (31.56, 150)],
        [(70.1, 70.1), (82.12, 80.42), (87.42, 76.81), (83.81, 82.12), (94.14, 94.14), (82.12, 83.81), (76.81, 87.42), (80.42, 82.12), (70.1, 70.1)],
    ]

    func path(in r: CGRect) -> Path {
        // What is drawn spans 31.56...268.44 across and 44.5...280 down.
        let unit = min(r.width / 236.88, r.height / 235.5)
        func at(_ p: (CGFloat, CGFloat)) -> CGPoint { CGPoint(x: r.midX + (p.0 - 150) * unit, y: r.midY + (p.1 - 162.25) * unit) }
        var out = Path()
        let dot = at((150, 54)), radius = 9.5 * unit
        out.addEllipse(in: CGRect(x: dot.x - radius, y: dot.y - radius, width: radius * 2, height: radius * 2))
        for spark in Self.sparks {
            out.move(to: at(spark[0]))
            for i in stride(from: 1, to: spark.count, by: 2) { out.addQuadCurve(to: at(spark[i + 1]), control: at(spark[i])) }
            out.closeSubpath()
        }
        return out
    }
}

extension AssistantMark {
    /// The same logo for the menu bar: a template image, so macOS draws it black or white to suit the bar.
    /// The sparks are outlined as well as filled, so they don't vanish at this size.
    @MainActor static func menuBarImage(height: CGFloat = 18) -> NSImage {
        let image = NSImage(size: NSSize(width: height, height: height), flipped: true) { rect in
            let ns = NSBezierPath()
            AssistantMark().path(in: rect.insetBy(dx: height * 0.04, dy: height * 0.04)).forEach { e in
                switch e {
                case .move(let p): ns.move(to: p)
                case .line(let p): ns.line(to: p)
                case .quadCurve(let p, let c): ns.curve(to: p, controlPoint: c)
                case .curve(let p, let c1, let c2): ns.curve(to: p, controlPoint1: c1, controlPoint2: c2)
                case .closeSubpath: ns.close()
                }
            }
            NSColor.black.set(); ns.fill()
            ns.lineWidth = height * 0.045
            ns.lineJoinStyle = .round
            ns.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
