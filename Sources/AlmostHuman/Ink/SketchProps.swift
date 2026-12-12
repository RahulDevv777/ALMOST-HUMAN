import CoreGraphics
import SwiftUI

/// The little pictures a scene can use, drawn in pencil from a few lines each, in a 0-to-1 box.
enum SketchProps {
    private enum S { case poly([CGPoint], closed: Bool), circle(CGPoint, CGFloat), oval(CGRect) }
    private static func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    private static func rect(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> S { .poly([P(x0, y0), P(x1, y0), P(x1, y1), P(x0, y1)], closed: true) }
    private static func seg(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> S { .poly([P(x0, y0), P(x1, y1)], closed: false) }
    private static func arc(_ c: CGPoint, _ rx: CGFloat, _ ry: CGFloat, _ from: Double, _ to: Double) -> S {
        .poly((0...16).map { i in let a = from + (to - from) * Double(i) / 16; return P(c.x + rx * CGFloat(cos(a)), c.y + ry * CGFloat(sin(a))) }, closed: false)
    }

    private static func shapes(_ name: String) -> [S] {
        switch name {
        case "person": [.circle(P(0.5, 0.2), 0.11), seg(0.5, 0.31, 0.5, 0.62), seg(0.28, 0.44, 0.72, 0.44), seg(0.5, 0.62, 0.34, 0.9), seg(0.5, 0.62, 0.66, 0.9)]
        case "laptop": [rect(0.2, 0.22, 0.8, 0.62), .poly([P(0.08, 0.76), P(0.92, 0.76), P(0.84, 0.64), P(0.16, 0.64)], closed: true)]
        case "phone": [rect(0.33, 0.1, 0.67, 0.9), seg(0.45, 0.82, 0.55, 0.82), seg(0.45, 0.16, 0.55, 0.16)]
        case "server": [rect(0.22, 0.12, 0.78, 0.34), rect(0.22, 0.39, 0.78, 0.61), rect(0.22, 0.66, 0.78, 0.88),
                        .circle(P(0.32, 0.23), 0.025), .circle(P(0.32, 0.5), 0.025), .circle(P(0.32, 0.77), 0.025)]
        case "database": [.oval(CGRect(x: 0.22, y: 0.12, width: 0.56, height: 0.16)), seg(0.22, 0.2, 0.22, 0.8), seg(0.78, 0.2, 0.78, 0.8),
                          arc(P(0.5, 0.8), 0.28, 0.08, 0, .pi), arc(P(0.5, 0.5), 0.28, 0.08, 0, .pi)]
        case "cloud": [arc(P(0.34, 0.56), 0.16, 0.16, .pi / 2, .pi * 1.6), arc(P(0.54, 0.44), 0.2, 0.2, .pi * 1.1, .pi * 1.95),
                       arc(P(0.72, 0.58), 0.14, 0.14, .pi * 1.4, .pi * 2.5), seg(0.34, 0.72, 0.72, 0.72)]
        case "house": [rect(0.26, 0.46, 0.74, 0.88), .poly([P(0.16, 0.5), P(0.5, 0.16), P(0.84, 0.5)], closed: false), rect(0.44, 0.64, 0.56, 0.88)]
        case "sun": [.circle(P(0.5, 0.5), 0.17)] + (0..<8).map { i -> S in
            let a = Double(i) * .pi / 4
            return seg(0.5 + 0.25 * CGFloat(cos(a)), 0.5 + 0.25 * CGFloat(sin(a)), 0.5 + 0.38 * CGFloat(cos(a)), 0.5 + 0.38 * CGFloat(sin(a)))
        }
        case "document": [.poly([P(0.28, 0.1), P(0.62, 0.1), P(0.74, 0.22), P(0.74, 0.9), P(0.28, 0.9)], closed: true),
                          .poly([P(0.62, 0.1), P(0.62, 0.22), P(0.74, 0.22)], closed: false),
                          seg(0.36, 0.42, 0.66, 0.42), seg(0.36, 0.54, 0.66, 0.54), seg(0.36, 0.66, 0.58, 0.66)]
        case "money": [rect(0.1, 0.3, 0.9, 0.7), .circle(P(0.5, 0.5), 0.1), seg(0.18, 0.38, 0.26, 0.38), seg(0.74, 0.62, 0.82, 0.62)]
        case "clock": [.circle(P(0.5, 0.5), 0.36), seg(0.5, 0.5, 0.5, 0.28), seg(0.5, 0.5, 0.66, 0.58)]
        case "lock": [rect(0.28, 0.46, 0.72, 0.86), arc(P(0.5, 0.46), 0.15, 0.2, .pi, 2 * .pi), .circle(P(0.5, 0.64), 0.04)]
        case "idea": [arc(P(0.5, 0.4), 0.22, 0.22, .pi * 0.75, .pi * 2.25), seg(0.42, 0.66, 0.58, 0.66), seg(0.44, 0.74, 0.56, 0.74),
                      seg(0.5, 0.04, 0.5, 0.1), seg(0.16, 0.2, 0.21, 0.24), seg(0.84, 0.2, 0.79, 0.24)]
        case "book": [.poly([P(0.5, 0.3), P(0.12, 0.24), P(0.12, 0.78), P(0.5, 0.84)], closed: false),
                      .poly([P(0.5, 0.3), P(0.88, 0.24), P(0.88, 0.78), P(0.5, 0.84)], closed: false), seg(0.5, 0.3, 0.5, 0.84)]
        case "globe": [.circle(P(0.5, 0.5), 0.36), seg(0.14, 0.5, 0.86, 0.5), .oval(CGRect(x: 0.36, y: 0.14, width: 0.28, height: 0.72))]
        case "heart": [.poly((0...24).map { i in
            let t = Double(i) / 24 * 2 * .pi
            let x = 16 * pow(sin(t), 3), y = 13 * cos(t) - 5 * cos(2 * t) - 2 * cos(3 * t) - cos(4 * t)
            return P(0.5 + CGFloat(x) / 40, 0.46 - CGFloat(y) / 40)
        }, closed: true)]
        case "car": [.poly([P(0.08, 0.66), P(0.08, 0.52), P(0.28, 0.48), P(0.38, 0.32), P(0.66, 0.32), P(0.78, 0.48), P(0.92, 0.52), P(0.92, 0.66)], closed: true),
                     .circle(P(0.28, 0.68), 0.09), .circle(P(0.72, 0.68), 0.09)]
        default: [.poly([P(0.22, 0.38), P(0.66, 0.38), P(0.66, 0.84), P(0.22, 0.84)], closed: true),
                  .poly([P(0.22, 0.38), P(0.38, 0.22), P(0.82, 0.22), P(0.66, 0.38)], closed: false),
                  .poly([P(0.82, 0.22), P(0.82, 0.68), P(0.66, 0.84)], closed: false)]
        }
    }

    /// The prop drawn in pencil into `r`.
    static func path(_ name: String, in r: CGRect, seed: Int) -> Path {
        func at(_ p: CGPoint) -> CGPoint { CGPoint(x: r.minX + p.x * r.width, y: r.minY + p.y * r.height) }
        var out = Path()
        for (i, s) in shapes(name).enumerated() {
            switch s {
            case .poly(let pts, let closed): out.addPath(Pencil.line(pts.map(at), seed: seed + i, closed: closed, wobble: 0.6))
            case .circle(let c, let rad):
                out.addPath(Pencil.ellipse(CGRect(x: r.minX + (c.x - rad) * r.width, y: r.minY + (c.y - rad) * r.width, width: 2 * rad * r.width, height: 2 * rad * r.width), seed: seed + i))
            case .oval(let o):
                out.addPath(Pencil.ellipse(CGRect(x: r.minX + o.minX * r.width, y: r.minY + o.minY * r.height, width: o.width * r.width, height: o.height * r.height), seed: seed + i))
            }
        }
        return out
    }
}
