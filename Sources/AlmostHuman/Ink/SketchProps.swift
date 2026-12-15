import CoreGraphics
import SwiftUI
import AlmostHumanCore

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
        case "bus": [rect(0.06, 0.26, 0.94, 0.72), rect(0.14, 0.33, 0.3, 0.47), rect(0.36, 0.33, 0.52, 0.47), rect(0.58, 0.33, 0.74, 0.47),
                     seg(0.82, 0.33, 0.82, 0.72), .circle(P(0.26, 0.74), 0.08), .circle(P(0.72, 0.74), 0.08)]
        case "wheel": [.circle(P(0.5, 0.5), 0.36), .circle(P(0.5, 0.5), 0.07)] + (0..<6).map { i -> S in
            let a = Double(i) * .pi / 3
            return seg(0.5 + 0.07 * CGFloat(cos(a)), 0.5 + 0.07 * CGFloat(sin(a)), 0.5 + 0.36 * CGFloat(cos(a)), 0.5 + 0.36 * CGFloat(sin(a)))
        }
        case "gear": [.poly((0..<32).map { i in
            let a = Double(i) / 32 * 2 * .pi, r: CGFloat = (i / 2) % 2 == 0 ? 0.38 : 0.29
            return P(0.5 + r * CGFloat(cos(a)), 0.5 + r * CGFloat(sin(a)))
        }, closed: true), .circle(P(0.5, 0.5), 0.1)]
        case "fuel": [rect(0.24, 0.18, 0.62, 0.88), rect(0.32, 0.27, 0.54, 0.43),
                      .poly([P(0.62, 0.34), P(0.76, 0.38), P(0.78, 0.68), P(0.86, 0.7)], closed: false), seg(0.16, 0.88, 0.7, 0.88)]
        case "drop": [.poly([P(0.304, 0.52), P(0.5, 0.12), P(0.696, 0.52)], closed: false), arc(P(0.5, 0.62), 0.22, 0.22, -.pi * 0.15, .pi * 1.15)]
        case "tree": [.circle(P(0.5, 0.38), 0.26), seg(0.46, 0.63, 0.46, 0.9), seg(0.54, 0.63, 0.54, 0.9), seg(0.3, 0.9, 0.7, 0.9)]
        case "fire": [.poly([P(0.5, 0.1), P(0.66, 0.36), P(0.74, 0.58), P(0.68, 0.78), P(0.5, 0.88), P(0.32, 0.78), P(0.26, 0.58), P(0.36, 0.4), P(0.42, 0.52)], closed: true),
                      .poly([P(0.5, 0.52), P(0.58, 0.67), P(0.5, 0.79), P(0.42, 0.67)], closed: true)]
        case "wind": [seg(0.1, 0.35, 0.62, 0.35), arc(P(0.62, 0.27), 0.08, 0.08, .pi / 2, -.pi),
                      seg(0.1, 0.52, 0.78, 0.52), arc(P(0.78, 0.6), 0.08, 0.08, -.pi / 2, .pi), seg(0.18, 0.69, 0.52, 0.69)]
        case "bolt": [.poly([P(0.58, 0.08), P(0.28, 0.54), P(0.48, 0.54), P(0.4, 0.92), P(0.72, 0.42), P(0.52, 0.42)], closed: true)]
        case "battery": [rect(0.12, 0.32, 0.8, 0.68), rect(0.8, 0.43, 0.88, 0.57), seg(0.24, 0.42, 0.24, 0.58), seg(0.34, 0.42, 0.34, 0.58), seg(0.44, 0.42, 0.44, 0.58)]
        case "eye": [.poly([P(0.08, 0.5), P(0.3, 0.32), P(0.5, 0.27), P(0.7, 0.32), P(0.92, 0.5), P(0.7, 0.68), P(0.5, 0.73), P(0.3, 0.68)], closed: true),
                     .circle(P(0.5, 0.5), 0.13), .circle(P(0.5, 0.5), 0.04)]
        case "brain": [.oval(CGRect(x: 0.12, y: 0.2, width: 0.76, height: 0.58)), seg(0.5, 0.22, 0.5, 0.76),
                       arc(P(0.3, 0.42), 0.09, 0.07, .pi, 2 * .pi), arc(P(0.32, 0.6), 0.08, 0.06, 0, .pi),
                       arc(P(0.7, 0.42), 0.09, 0.07, .pi, 2 * .pi), arc(P(0.68, 0.6), 0.08, 0.06, 0, .pi), seg(0.5, 0.78, 0.5, 0.9)]
        case "key": [.circle(P(0.27, 0.5), 0.14), seg(0.41, 0.5, 0.9, 0.5), seg(0.76, 0.5, 0.76, 0.63), seg(0.87, 0.5, 0.87, 0.6)]
        case "mail": [rect(0.12, 0.26, 0.88, 0.74), .poly([P(0.12, 0.26), P(0.5, 0.54), P(0.88, 0.26)], closed: false)]
        case "chart": [.poly([P(0.14, 0.1), P(0.14, 0.86), P(0.92, 0.86)], closed: false), rect(0.24, 0.6, 0.36, 0.86), rect(0.44, 0.44, 0.56, 0.86), rect(0.64, 0.24, 0.76, 0.86)]
        case "search": [.circle(P(0.42, 0.42), 0.24), seg(0.6, 0.6, 0.86, 0.86)]
        case "cart": [.poly([P(0.08, 0.2), P(0.22, 0.2), P(0.32, 0.66), P(0.8, 0.66), P(0.88, 0.34), P(0.26, 0.34)], closed: false),
                      .circle(P(0.38, 0.8), 0.06), .circle(P(0.74, 0.8), 0.06)]
        case "signal": [arc(P(0.5, 0.78), 0.14, 0.14, .pi * 1.25, .pi * 1.75), arc(P(0.5, 0.78), 0.28, 0.28, .pi * 1.25, .pi * 1.75),
                        arc(P(0.5, 0.78), 0.42, 0.42, .pi * 1.25, .pi * 1.75), .circle(P(0.5, 0.78), 0.03)]
        case "food": [.circle(P(0.5, 0.52), 0.3), .circle(P(0.5, 0.52), 0.18), seg(0.1, 0.24, 0.1, 0.84), seg(0.9, 0.24, 0.9, 0.84), seg(0.86, 0.24, 0.86, 0.42)]
        default: [.poly([P(0.22, 0.38), P(0.66, 0.38), P(0.66, 0.84), P(0.22, 0.84)], closed: true),
                  .poly([P(0.22, 0.38), P(0.38, 0.22), P(0.82, 0.22), P(0.66, 0.38)], closed: false),
                  .poly([P(0.82, 0.22), P(0.82, 0.68), P(0.66, 0.84)], closed: false)]
        }
    }

    /// The prop drawn in pencil into `r`: the library's real drawing when it has one, stroke by stroke.
    static func path(_ name: String, in r: CGRect, seed: Int) -> Path {
        func at(_ p: CGPoint) -> CGPoint { CGPoint(x: r.minX + p.x * r.width, y: r.minY + p.y * r.height) }
        var out = Path()
        if let strokes = SketchLibrary.shared?.strokes(name) {
            for (i, s) in strokes.enumerated() { out.addPath(Pencil.line(s.map(at), seed: seed + i, wobble: 0.25)) }
            return out
        }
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
