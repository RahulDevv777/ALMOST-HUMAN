import CoreGraphics
import SwiftUI

/// Almost Human's pencil: lines that look drawn by a steady hand. Each line wavers a hair and runs a touch past its ends, and a
/// second, fainter pass sits beside it, the way a pencil goes over a line twice. Seeded, so a drawing never shimmers.
enum Pencil {
    /// A hand-drawn version of the polyline through `pts`.
    static func line(_ pts: [CGPoint], seed: Int, closed: Bool = false, wobble: CGFloat = 1.0) -> Path {
        var all = pts
        if closed, let f = pts.first { all.append(f) }
        guard all.count >= 2 else { return Path() }
        var out = Path()
        var started = false
        for k in 0..<(all.count - 1) {
            var a = all[k], b = all[k + 1]
            let dx = b.x - a.x, dy = b.y - a.y, len = max(0.001, hypot(dx, dy))
            let ux = dx / len, uy = dy / len
            // A pencil runs on a little past the corners.
            let over: CGFloat = closed || k == 0 ? 1.6 : 0
            let overEnd: CGFloat = closed || k == all.count - 2 ? 1.6 : 0
            a = CGPoint(x: a.x - ux * over, y: a.y - uy * over)
            b = CGPoint(x: b.x + ux * overEnd, y: b.y + uy * overEnd)
            let n = max(2, Int(len / 10))
            let phase = Double(seed &* 31 &+ k &* 17)
            for i in 0...n {
                let t = CGFloat(i) / CGFloat(n)
                // One gentle bow along the line, and a slow waver: a steady hand, not a shaky one.
                let bend = sin(Double(t) * .pi) * sin(phase) * min(2.2, Double(len) / 70) * wobble
                let jitter = sin(phase * 1.7 + Double(t) * 5.5) * 0.35 * wobble
                let off = CGFloat(bend + jitter)
                let p = CGPoint(x: a.x + (b.x - a.x) * t - uy * off, y: a.y + (b.y - a.y) * t + ux * off)
                if !started { out.move(to: p); started = true } else { out.addLine(to: p) }
            }
        }
        return out
    }

    /// A smooth curve through the points (Catmull-Rom), then drawn by hand.
    static func curve(_ pts: [CGPoint], seed: Int) -> Path {
        guard pts.count >= 3 else { return line(pts, seed: seed) }
        var samples: [CGPoint] = []
        let p = [pts[0]] + pts + [pts[pts.count - 1]]
        for i in 1..<(p.count - 2) {
            for s in 0..<10 {
                let t = CGFloat(s) / 10, t2 = t * t, t3 = t2 * t
                func c(_ a: CGFloat, _ b: CGFloat, _ cc: CGFloat, _ d: CGFloat) -> CGFloat {
                    0.5 * ((2 * b) + (-a + cc) * t + (2 * a - 5 * b + 4 * cc - d) * t2 + (-a + 3 * b - 3 * cc + d) * t3)
                }
                samples.append(CGPoint(x: c(p[i - 1].x, p[i].x, p[i + 1].x, p[i + 2].x), y: c(p[i - 1].y, p[i].y, p[i + 1].y, p[i + 2].y)))
            }
        }
        samples.append(pts[pts.count - 1])
        return line(samples, seed: seed, wobble: 0.5)
    }

    /// A box drawn the way a person sketches one: four strokes, each running a little past the corner.
    static func box(_ r: CGRect, seed: Int) -> Path {
        let o: CGFloat = 3
        var p = Path()
        p.addPath(line([CGPoint(x: r.minX - o, y: r.minY), CGPoint(x: r.maxX + o * 0.6, y: r.minY + 0.4)], seed: seed))
        p.addPath(line([CGPoint(x: r.maxX, y: r.minY - o * 0.8), CGPoint(x: r.maxX - 0.4, y: r.maxY + o)], seed: seed + 1))
        p.addPath(line([CGPoint(x: r.maxX + o * 0.5, y: r.maxY), CGPoint(x: r.minX - o * 0.7, y: r.maxY - 0.5)], seed: seed + 2))
        p.addPath(line([CGPoint(x: r.minX, y: r.maxY + o * 0.6), CGPoint(x: r.minX + 0.5, y: r.minY - o)], seed: seed + 3))
        return p
    }

    static func ellipse(_ r: CGRect, seed: Int) -> Path {
        var pts: [CGPoint] = []
        let start = Double(seed % 7) * 0.6
        let n = 28
        for i in 0...(n + 2) {
            let a = start + Double(i) / Double(n) * 2 * .pi
            let wob = 1 + 0.025 * sin(a * 3 + Double(seed))
            pts.append(CGPoint(x: r.midX + r.width / 2 * CGFloat(cos(a) * wob), y: r.midY + r.height / 2 * CGFloat(sin(a) * wob)))
        }
        return line(pts, seed: seed, wobble: 0.3)
    }

    /// The two strokes of an arrowhead at `tip`, coming from `from`.
    static func head(_ tip: CGPoint, from: CGPoint, seed: Int) -> Path {
        let a = atan2(tip.y - from.y, tip.x - from.x), l: CGFloat = 11, spread: CGFloat = 0.5
        var p = Path()
        p.addPath(line([CGPoint(x: tip.x - l * cos(a - spread), y: tip.y - l * sin(a - spread)), tip], seed: seed, wobble: 0.3))
        p.addPath(line([tip, CGPoint(x: tip.x - l * cos(a + spread), y: tip.y - l * sin(a + spread))], seed: seed + 1, wobble: 0.3))
        return p
    }
}
