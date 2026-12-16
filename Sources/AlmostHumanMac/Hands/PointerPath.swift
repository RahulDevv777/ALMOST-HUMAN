import AppKit
import CoreGraphics

/// The shape of her pointer and how it moves (owner, 2026-12-16). Kept apart from the window so it can be tested.
public enum PointerPath {
    /// The tip, in the pointer's own 26 × 34 box (y up).
    public static let tip = CGPoint(x: 3, y: 31)

    /// The Mac's pointer with soft corners, its two long edges curving in a little like the sparkles in the logo.
    public static func shape() -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 3, y: 28.6))
        p.addQuadCurve(to: CGPoint(x: 5.0, y: 29.6), control: CGPoint(x: 3, y: 31.6))            // the tip
        p.addQuadCurve(to: CGPoint(x: 18.8, y: 16.9), control: CGPoint(x: 11.4, y: 22.0))        // the long top edge
        p.addArc(tangent1End: CGPoint(x: 22.5, y: 13.2), tangent2End: CGPoint(x: 14, y: 13.2), radius: 2.4)   // right wing
        p.addArc(tangent1End: CGPoint(x: 14, y: 13.2), tangent2End: CGPoint(x: 17.6, y: 4.4), radius: 1.2)
        p.addArc(tangent1End: CGPoint(x: 17.6, y: 4.4), tangent2End: CGPoint(x: 13.2, y: 2.6), radius: 1.8)   // the tail
        p.addArc(tangent1End: CGPoint(x: 13.2, y: 2.6), tangent2End: CGPoint(x: 9.5, y: 11.5), radius: 1.8)
        p.addArc(tangent1End: CGPoint(x: 9.5, y: 11.5), tangent2End: CGPoint(x: 3, y: 6), radius: 1.2)
        p.addArc(tangent1End: CGPoint(x: 3, y: 6), tangent2End: CGPoint(x: 3, y: 28.6), radius: 2.4)
        p.addQuadCurve(to: CGPoint(x: 3, y: 28.6), control: CGPoint(x: 4.3, y: 17.5))            // the left edge
        p.closeSubpath()
        return p
    }

    /// The shape as an image, for the frosted glass to be cut to.
    public static func mask(size: CGSize) -> NSImage {
        NSImage(size: size, flipped: false) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.addPath(shape())
            c.setFillColor(NSColor.black.cgColor)
            c.fillPath()
            return true
        }
    }

    /// Seconds for a glide: quick for a short hop, never more than about a third of a second.
    public static func duration(distance: Double) -> Double { min(0.36, max(0.18, 0.16 + distance / 4000)) }

    /// Slow to start, quick in the middle, gentle to land.
    public static func ease(_ t: Double) -> Double {
        let x = min(1, max(0, t))
        return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }

    /// The bend of the curve: a little to one side of the straight line, like a hand moving, not a robot.
    public static func bend(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let dx = b.x - a.x, dy = b.y - a.y
        return CGPoint(x: mid.x - dy * 0.18, y: mid.y + dx * 0.18)
    }

    /// The point on the curve at `t` (0 at the start, 1 at the end).
    public static func point(from a: CGPoint, bend c: CGPoint, to b: CGPoint, t: Double) -> CGPoint {
        let u = CGFloat(1 - t), v = CGFloat(t)
        return CGPoint(x: u * u * a.x + 2 * u * v * c.x + v * v * b.x, y: u * u * a.y + 2 * u * v * c.y + v * v * b.y)
    }
}
