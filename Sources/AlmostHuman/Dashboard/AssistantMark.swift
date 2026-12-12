import AppKit
import SwiftUI

/// Almost Human's mark: seven rings in a honeycomb, exactly as on her app icon.
struct AssistantMark: Shape {
    func path(in r: CGRect) -> Path {
        // Centres in units of the ring spacing: 2 above, 3 across, 2 below.
        let centres: [(CGFloat, CGFloat)] = [(-0.5, -0.8), (0.5, -0.8), (-1, 0), (0, 0), (1, 0), (-0.5, 0.8), (0.5, 0.8)]
        let outer: CGFloat = 0.38, inner: CGFloat = 0.185
        let width: CGFloat = 2 * (1 + outer), height: CGFloat = 2 * (0.8 + outer)
        let unit = min(r.width / width, r.height / height)
        var p = Path()
        for (x, y) in centres {
            let c = CGPoint(x: r.midX + x * unit, y: r.midY + y * unit)
            p.addEllipse(in: CGRect(x: c.x - outer * unit, y: c.y - outer * unit, width: outer * 2 * unit, height: outer * 2 * unit))
            p.addEllipse(in: CGRect(x: c.x - inner * unit, y: c.y - inner * unit, width: inner * 2 * unit, height: inner * 2 * unit))
        }
        return p
    }
}

extension AssistantMark {
    /// The same rings for the menu bar: a template image, so macOS draws it black or white to suit the bar.
    @MainActor static func menuBarImage(height: CGFloat = 16) -> NSImage {
        let size = NSSize(width: height * 1.12, height: height)
        let image = NSImage(size: size, flipped: true) { rect in
            let path = AssistantMark().path(in: rect)
            let ns = NSBezierPath()
            path.forEach { e in
                switch e {
                case .move(let p): ns.move(to: p)
                case .line(let p): ns.line(to: p)
                case .quadCurve(let p, let c): ns.curve(to: p, controlPoint1: c, controlPoint2: c)
                case .curve(let p, let c1, let c2): ns.curve(to: p, controlPoint1: c1, controlPoint2: c2)
                case .closeSubpath: ns.close()
                }
            }
            ns.windingRule = .evenOdd
            NSColor.black.setFill(); ns.fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}
