import CoreGraphics
import Foundation

/// One thing drawn on the board, drawn during `step` (the part she is talking about then).
public struct SketchMark: Sendable, Equatable {
    public enum Style: String, Sendable { case label, heading, note, small, mono, dim }
    public enum Shape: Sendable, Equatable {
        case box(CGRect)
        case ellipse(CGRect)
        /// Through these points; `curved`: a smooth curve through them; `arrow`: a head at the end.
        case path([CGPoint], curved: Bool, arrow: Bool, dashed: Bool)
        case text(String, CGRect, Style, centered: Bool)
        case prop(String, CGRect)
        /// A drawing from the image model of this thing, put over what is drawn here once it arrives (BoardPictures).
        case drawing(String, CGRect)
        /// A highlighter swipe across, in her colour.
        case wash(CGRect)
    }
    public let shape: Shape
    public let step: Int
    /// Drawn in her colour (what the drawing is pointing at), not soft white.
    public var accent = false
}

/// Where everything in a drawing goes, worked out from what is in it.
public struct SketchPlan: Sendable, Equatable {
    public let size: CGSize
    public let marks: [SketchMark]
    /// What she says during each step, for pacing the drawing to her voice.
    public let says: [String]
}

public enum SketchLayout {
    public static let width: CGFloat = 720

    public static func plan(_ s: Sketch) -> SketchPlan {
        switch s.kind {
        case .flow: flow(s)
        case .cycle: cycle(s)
        case .tree: tree(s)
        case .compare: compare(s)
        case .sequence: sequence(s)
        case .roadmap: roadmap(s)
        case .code: code(s)
        case .scene: scene(s)
        }
    }

    static func depth(_ s: Sketch) -> Int { s.parts.indices.map { level($0, s) }.max() ?? 0 }

    private static func level(_ i: Int, _ s: Sketch) -> Int {
        var d = 0, j = i
        while let p = s.parts[j].parent, p < j { d += 1; j = p }
        return d
    }

    private static func text(_ t: String, _ r: CGRect, _ style: SketchMark.Style, _ step: Int, centered: Bool = true, accent: Bool = false) -> SketchMark {
        SketchMark(shape: .text(t, r, style, centered: centered), step: step, accent: accent)
    }

    /// A part drawn as a little picture, or a numbered circle when nothing fits; never a box.
    static func picture(_ p: Sketch.Part, _ i: Int, in r: CGRect) -> [SketchMark] {
        let real = Sketch.wanted(for: p).map { [SketchMark(shape: .drawing($0, r), step: i)] } ?? []
        if let name = Sketch.picture(for: p) { return [SketchMark(shape: .prop(name, r), step: i)] + real }
        let d = min(r.width, r.height) * 0.62
        let c = CGRect(x: r.midX - d / 2, y: r.midY - d / 2, width: d, height: d)
        return [SketchMark(shape: .ellipse(c), step: i), text("\(i + 1)", c, .heading, i)] + real
    }

    // MARK: flow: pictures in a row (two rows, snaking back, when there are more than 4), words under each, arrows between.

    static func flow(_ s: Sketch) -> SketchPlan {
        let n = s.parts.count
        let firstRow = n <= 4 ? n : (n + 1) / 2
        let gap: CGFloat = 40, pic: CGFloat = 70, rowGap: CGFloat = 210
        let anyDetail = s.parts.contains { !$0.detail.isEmpty }
        let w = min(160, (width - 60 - CGFloat(firstRow - 1) * gap) / CGFloat(firstRow))
        let total = CGFloat(firstRow) * w + CGFloat(firstRow - 1) * gap
        let x0 = (width - total) / 2
        var rects: [CGRect] = []
        for i in 0..<n {
            let row = i < firstRow ? 0 : 1
            let slot = row == 0 ? i : firstRow - 1 - (i - firstRow)
            rects.append(CGRect(x: x0 + CGFloat(slot) * (w + gap), y: 28 + CGFloat(row) * rowGap, width: w, height: pic))
        }
        var marks: [SketchMark] = []
        for (i, r) in rects.enumerated() {
            if i > 0 {
                let a = rects[i - 1]
                let pts: [CGPoint]
                if abs(a.minY - r.minY) > 1 { pts = [CGPoint(x: a.midX, y: a.maxY + (anyDetail ? 94 : 50)), CGPoint(x: r.midX, y: r.minY - 8)] }
                else if r.minX > a.minX { pts = [CGPoint(x: a.midX + pic / 2 + 8, y: a.midY), CGPoint(x: r.midX - pic / 2 - 10, y: r.midY)] }
                else { pts = [CGPoint(x: a.midX - pic / 2 - 8, y: a.midY), CGPoint(x: r.midX + pic / 2 + 10, y: r.midY)] }
                marks.append(SketchMark(shape: .path(pts, curved: false, arrow: true, dashed: false), step: i))
            }
            marks += picture(s.parts[i], i, in: CGRect(x: r.midX - pic / 2, y: r.minY, width: pic, height: pic))
            marks.append(text(s.parts[i].label, CGRect(x: r.minX - 6, y: r.maxY + 6, width: r.width + 12, height: 38), .label, i))
            if !s.parts[i].detail.isEmpty {
                marks.append(text(s.parts[i].detail, CGRect(x: r.minX - 12, y: r.maxY + 36, width: r.width + 24, height: 42), .note, i))
            }
        }
        let rows: CGFloat = n > firstRow ? 2 : 1
        return SketchPlan(size: CGSize(width: width, height: 28 + (rows - 1) * rowGap + pic + 50 + (anyDetail ? 46 : 0)), marks: marks, says: s.parts.map(\.say))
    }

    // MARK: cycle: pictures round an oval, arrows following it round and back to the start.

    static func cycle(_ s: Sketch) -> SketchPlan {
        let n = s.parts.count
        let c = CGPoint(x: width / 2, y: 212), rx: CGFloat = 250, ry: CGFloat = 144
        let pic: CGFloat = 56
        func angle(_ i: Int) -> CGFloat { -.pi / 2 + 2 * .pi * CGFloat(i) / CGFloat(n) }
        func on(_ a: CGFloat, _ k: CGFloat = 1) -> CGPoint { CGPoint(x: c.x + rx * k * cos(a), y: c.y + ry * k * sin(a)) }
        let clear: CGFloat = n <= 4 ? 0.4 : 0.32
        var marks: [SketchMark] = []
        for i in 0..<n {
            let p = on(angle(i))
            marks += picture(s.parts[i], i, in: CGRect(x: p.x - pic / 2, y: p.y - pic / 2 - 14, width: pic, height: pic))
            marks.append(text(s.parts[i].label, CGRect(x: p.x - 74, y: p.y + pic / 2 - 10, width: 148, height: 36), .label, i))
            let a = angle(i), b = angle(i) + 2 * .pi / CGFloat(n)
            let pts = [on(a + clear), on((a + b) / 2, 1.12), on(b - clear)]
            marks.append(SketchMark(shape: .path(pts, curved: true, arrow: true, dashed: false), step: i == n - 1 ? n - 1 : i + 1))
        }
        return SketchPlan(size: CGSize(width: width, height: 440), marks: marks, says: s.parts.map(\.say))
    }

    // MARK: tree: the top part, its parts under it, theirs under them, each a picture with its words.

    static func tree(_ s: Sketch) -> SketchPlan {
        let n = s.parts.count
        var kids = Array(repeating: [Int](), count: n)
        for i in 1..<n { kids[s.parts[i].parent ?? 0].append(i) }
        var x = Array(repeating: CGFloat(0), count: n)
        var leaves = 0
        func leafCount(_ i: Int) -> Int { kids[i].isEmpty ? 1 : kids[i].map(leafCount).reduce(0, +) }
        let slot = (width - 40) / CGFloat(max(1, leafCount(0)))
        func place(_ i: Int) {
            if kids[i].isEmpty { x[i] = 20 + slot * (CGFloat(leaves) + 0.5); leaves += 1; return }
            kids[i].forEach(place)
            x[i] = (x[kids[i].first!] + x[kids[i].last!]) / 2
        }
        place(0)
        let w = min(144, slot - 8), pic: CGFloat = 44, levelGap: CGFloat = 124
        var marks: [SketchMark] = []
        func rect(_ i: Int) -> CGRect { CGRect(x: x[i] - w / 2, y: 24 + CGFloat(level(i, s)) * levelGap, width: w, height: pic) }
        for i in 0..<n {
            let r = rect(i)
            if let p = s.parts[i].parent {
                let pr = rect(p)
                let from = CGPoint(x: pr.midX, y: pr.maxY + 40), to = CGPoint(x: r.midX, y: r.minY - 6)
                marks.append(SketchMark(shape: .path([from, CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), to], curved: true, arrow: false, dashed: false), step: i))
            }
            marks += picture(s.parts[i], i, in: CGRect(x: r.midX - pic / 2, y: r.minY, width: pic, height: pic))
            marks.append(text(s.parts[i].label, CGRect(x: r.minX, y: r.maxY + 4, width: r.width, height: 32), i == 0 ? .heading : .label, i))
        }
        return SketchPlan(size: CGSize(width: width, height: 24 + CGFloat(depth(s)) * levelGap + pic + 44), marks: marks, says: s.parts.map(\.say))
    }

    // MARK: compare: columns side by side, a heading underlined, the points under it.

    static func compare(_ s: Sketch) -> SketchPlan {
        let k = CGFloat(s.parts.count), gap: CGFloat = 34
        let colW = (width - 40 - (k - 1) * gap) / k
        var marks: [SketchMark] = []
        var most = 0
        for (i, p) in s.parts.enumerated() {
            let x = 20 + CGFloat(i) * (colW + gap)
            if i > 0 {
                marks.append(SketchMark(shape: .path([CGPoint(x: x - gap / 2, y: 20), CGPoint(x: x - gap / 2, y: 280)], curved: false, arrow: false, dashed: true), step: i))
            }
            marks.append(text(p.label, CGRect(x: x, y: 14, width: colW, height: 30), .heading, i, centered: false))
            marks.append(SketchMark(shape: .path([CGPoint(x: x, y: 50), CGPoint(x: x + colW * 0.72, y: 50)], curved: false, arrow: false, dashed: false), step: i, accent: true))
            let pts = SketchReader.points(p.detail)
            most = max(most, pts.count)
            for (j, t) in pts.enumerated() {
                let y = 68 + CGFloat(j) * 46
                marks.append(SketchMark(shape: .ellipse(CGRect(x: x + 2, y: y + 6, width: 6, height: 6)), step: i))
                marks.append(text(t, CGRect(x: x + 16, y: y, width: colW - 16, height: 42), .note, i, centered: false))
            }
        }
        let h = max(170, 68 + CGFloat(most) * 46 + 16)
        return SketchPlan(size: CGSize(width: width, height: h), marks: marks.map { m in
            if case .path(let p, _, _, true) = m.shape { return SketchMark(shape: .path([p[0], CGPoint(x: p[1].x, y: h - 12)], curved: false, arrow: false, dashed: true), step: m.step) }
            return m
        }, says: s.parts.map(\.say))
    }

    // MARK: sequence: who's involved along the top, a line down from each, messages as arrows between the lines.

    static func sequence(_ s: Sketch) -> SketchPlan {
        let actors = SketchReader.actors(s)
        let slot = width / CGFloat(actors.count)
        func ax(_ a: String) -> CGFloat { slot * (CGFloat(actors.firstIndex(of: a) ?? 0) + 0.5) }
        let h = 100 + CGFloat(s.parts.count) * 52 + 8
        var marks: [SketchMark] = []
        for a in actors {
            let r = CGRect(x: ax(a) - 64, y: 12, width: 128, height: 42)
            marks.append(SketchMark(shape: .box(r), step: 0))
            marks.append(text(a, r.insetBy(dx: 6, dy: 4), .label, 0))
            marks.append(SketchMark(shape: .path([CGPoint(x: ax(a), y: 58), CGPoint(x: ax(a), y: h - 10)], curved: false, arrow: false, dashed: true), step: 0))
        }
        for (i, p) in s.parts.enumerated() {
            guard let m = SketchReader.message(p.label) else { continue }
            let y = 100 + CGFloat(i) * 52, a = ax(m.from), b = ax(m.to)
            if m.from == m.to {
                marks.append(SketchMark(shape: .path([CGPoint(x: a + 3, y: y - 8), CGPoint(x: a + 46, y: y - 8), CGPoint(x: a + 46, y: y + 14), CGPoint(x: a + 6, y: y + 14)],
                                                     curved: false, arrow: true, dashed: false), step: i, accent: true))
                marks.append(text(m.what, CGRect(x: a + 54, y: y - 6, width: min(220, width - a - 60), height: 18), .small, i, centered: false))
            } else {
                marks.append(SketchMark(shape: .path([CGPoint(x: a + (b > a ? 4 : -4), y: y), CGPoint(x: b - (b > a ? 6 : -6), y: y)], curved: false, arrow: true, dashed: false), step: i, accent: true))
                marks.append(text(m.what, CGRect(x: min(a, b) + 8, y: y - 22, width: abs(b - a) - 16, height: 18), .small, i))
            }
        }
        return SketchPlan(size: CGSize(width: width, height: h), marks: marks, says: s.parts.map(\.say))
    }

    // MARK: roadmap: the topics as stops along a winding road; the one they're on lit up.

    static func roadmap(_ s: Sketch) -> SketchPlan {
        let n = s.parts.count
        func stop(_ i: Int) -> CGPoint { CGPoint(x: 64 + (width - 128) * CGFloat(i) / CGFloat(n - 1), y: i % 2 == 0 ? 168 : 98) }
        var marks: [SketchMark] = []
        for i in 0..<n {
            let p = stop(i), lit = s.current == i
            if i > 0 {
                let a = stop(i - 1)
                marks.append(SketchMark(shape: .path([CGPoint(x: a.x + 15, y: a.y), CGPoint(x: (a.x + p.x) / 2, y: (a.y + p.y) / 2 + (i % 2 == 0 ? 14 : -14)), CGPoint(x: p.x - 15, y: p.y)],
                                                     curved: true, arrow: false, dashed: s.current.map { i > $0 } ?? false), step: i))
            }
            marks.append(SketchMark(shape: .ellipse(CGRect(x: p.x - 13, y: p.y - 13, width: 26, height: 26)), step: i, accent: lit))
            marks.append(text("\(i + 1)", CGRect(x: p.x - 13, y: p.y - 9, width: 26, height: 18), .small, i, accent: lit))
            let below = i % 2 == 0
            marks.append(text(s.parts[i].label, CGRect(x: min(max(4, p.x - 66), width - 136), y: below ? p.y + 22 : p.y - 66, width: 132, height: 44), lit ? .heading : .label, i, accent: lit))
        }
        return SketchPlan(size: CGSize(width: width, height: 252), marks: marks, says: s.parts.map(\.say))
    }

    // MARK: code: the code typed out, then each explanation bracketing its lines with a note beside.

    static func code(_ s: Sketch) -> SketchPlan {
        let lineH: CGFloat = 22, top: CGFloat = 22, codeW: CGFloat = 420
        var marks: [SketchMark] = [SketchMark(shape: .box(CGRect(x: 10, y: 8, width: codeW + 20, height: CGFloat(s.code.count) * lineH + 26)), step: 0)]
        for (l, line) in s.code.enumerated() {
            let y = top + CGFloat(l) * lineH
            marks.append(text("\(l + 1)", CGRect(x: 18, y: y, width: 20, height: lineH), .dim, 0))
            marks.append(text(line, CGRect(x: 46, y: y, width: codeW - 36, height: lineH), .mono, 0, centered: false))
        }
        var below: CGFloat = 0
        for (i, p) in s.parts.enumerated() {
            let r = p.lines ?? 1...1
            let y0 = top + CGFloat(r.lowerBound - 1) * lineH, y1 = top + CGFloat(r.upperBound) * lineH
            marks.append(SketchMark(shape: .wash(CGRect(x: 42, y: y0 + 1, width: codeW - 30, height: y1 - y0 - 2)), step: i + 1, accent: true))
            let mid = (y0 + y1) / 2
            let noteY = max(mid - 22, below + 6)
            marks.append(SketchMark(shape: .path([CGPoint(x: codeW + 16, y: mid), CGPoint(x: codeW + 42, y: noteY + 12)], curved: false, arrow: true, dashed: false), step: i + 1, accent: true))
            marks.append(text(p.label, CGRect(x: codeW + 48, y: noteY, width: width - codeW - 52, height: 22), .heading, i + 1, centered: false, accent: true))
            let hasNote = !p.detail.isEmpty
            if hasNote { marks.append(text(p.detail, CGRect(x: codeW + 48, y: noteY + 22, width: width - codeW - 52, height: 40), .note, i + 1, centered: false)) }
            below = noteY + (hasNote ? 62 : 24)
        }
        let h = max(CGFloat(s.code.count) * lineH + 44, below + 12)
        return SketchPlan(size: CGSize(width: width, height: h), marks: marks, says: [""] + s.parts.map(\.say))
    }

    // MARK: scene: a little picture: things in a row, arrows from each to the next.

    static func scene(_ s: Sketch) -> SketchPlan {
        let k = s.parts.count, slot = width / CGFloat(k), size: CGFloat = 96
        var marks: [SketchMark] = []
        for (i, p) in s.parts.enumerated() {
            let cx = slot * (CGFloat(i) + 0.5)
            if i > 0 {
                let px = slot * (CGFloat(i) - 0.5)
                marks.append(SketchMark(shape: .path([CGPoint(x: px + size / 2 + 10, y: 104), CGPoint(x: cx - size / 2 - 10, y: 104)], curved: false, arrow: true, dashed: false), step: i, accent: true))
                let words = s.parts[i - 1].detail
                if !words.isEmpty { marks.append(text(words, CGRect(x: px + size / 2 + 6, y: 62, width: slot - size - 12, height: 38), .small, i)) }
            }
            marks += picture(p, i, in: CGRect(x: cx - size / 2, y: 56, width: size, height: size))
            marks.append(text(p.label, CGRect(x: cx - min(slot, 160) / 2 + 4, y: 162, width: min(slot, 160) - 8, height: 40), .label, i))
        }
        return SketchPlan(size: CGSize(width: width, height: 214), marks: marks, says: s.parts.map(\.say))
    }
}
