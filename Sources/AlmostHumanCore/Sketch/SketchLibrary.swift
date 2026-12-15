import CoreGraphics
import Foundation

/// The board's picture library: about 3,600 line drawings of real things (Tabler Icons, MIT licence, made into
/// `Resources/sketch-library.json` by `scripts/make-sketch-library.py`). Each is a few pen strokes in a 24 × 24 box, so
/// it is drawn line by line in pencil like everything else on the board. Owner, 2026-12-15: "The board drawings looks
/// like shit. Why can't it draw real figures, not stick figures?"
public final class SketchLibrary: @unchecked Sendable {
    struct Entry: Decodable { let d: [String]; let t: [String] }

    private let entries: [String: Entry]
    private let byTag: [String: [String]]
    private let lock = NSLock()
    private var cache: [String: [[CGPoint]]] = [:]

    init(entries: [String: Entry]) {
        self.entries = entries
        var tags: [String: [String]] = [:]
        for (name, e) in entries.sorted(by: { $0.key < $1.key }) {
            for t in e.t { tags[Self.plain(t), default: []].append(name) }
        }
        byTag = tags
    }

    public convenience init?(url: URL) {
        guard let data = try? Data(contentsOf: url), let e = try? JSONDecoder().decode([String: Entry].self, from: data) else { return nil }
        self.init(entries: e)
    }

    /// The app's copy, read once, the first time a drawing needs it. nil if the file is missing (pictures fall back to
    /// the few drawn in code).
    nonisolated(unsafe) private static var loaded: SketchLibrary??
    private static let loadLock = NSLock()
    public static var shared: SketchLibrary? {
        loadLock.withLock {
            if let l = loaded { return l }
            let url = Bundle.main.url(forResource: "sketch-library", withExtension: "json")
            let l = url.flatMap(SketchLibrary.init(url:))
            loaded = .some(l)
            return l
        }
    }
    /// For tests and the command-line tool: use this file instead.
    public static func use(_ library: SketchLibrary?) { loadLock.withLock { loaded = .some(library) } }

    public var count: Int { entries.count }
    public func has(_ name: String) -> Bool { entries[name] != nil }

    static func plain(_ s: String) -> String {
        String(s.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }).split(separator: " ").joined(separator: " ")
    }

    /// The drawing for a word or two ("bicycle", "fire truck", "teeth"): its own name first, then a drawing tagged
    /// with it, then each word on its own. nil when nothing fits.
    public func find(_ what: String) -> String? { match(what)?.name }

    /// The drawing for a word or two, and whether it is that very thing (`exact`: its own name, or the name with a
    /// plural taken off) or only near it (tagged with it, or with one of its words: "spaceship" is a UFO).
    public func match(_ what: String) -> (name: String, exact: Bool)? {
        guard let hit = lookup(what) else { return nil }
        let p = Self.plain(what)
        let names = [p, String(p.dropLast()), String(p.dropLast(2))].map { $0.replacingOccurrences(of: " ", with: "-") }
        let irregular = ["teeth": "tooth", "feet": "foot", "mice": "mouse"]
        return (hit, names.contains(hit) || irregular[p] == hit)
    }

    private func lookup(_ what: String) -> String? {
        let p = Self.plain(what)
        guard !p.isEmpty else { return nil }
        var tries = [p]
        // "teeth" → "tooth", "buses" → "bus", "cars" → "car".
        let irregular = ["teeth": "tooth", "feet": "foot", "mice": "mouse", "people": "user", "children": "baby", "men": "man", "women": "woman"]
        if let i = irregular[p] { tries.append(i) }
        if p.hasSuffix("es") { tries.append(String(p.dropLast(2))) }
        if p.hasSuffix("s") { tries.append(String(p.dropLast())) }
        for t in tries {
            let dashed = t.replacingOccurrences(of: " ", with: "-")
            if entries[dashed] != nil { return dashed }
        }
        for t in tries {
            // A drawing named for it beats one merely tagged with it; among tagged ones, the shortest name is the plainest.
            if let tagged = byTag[t]?.min(by: { ($0.count, $0) < ($1.count, $1) }) { return tagged }
        }
        // "a red fire truck": the last word that names something, then the others.
        let words = p.split(separator: " ").map(String.init)
        guard words.count > 1 else { return nil }
        for w in words.reversed() where w.count >= 3 {
            if let hit = lookup(w) { return hit }
        }
        return nil
    }

    /// The drawing's strokes, each a list of points in a 0-to-1 box.
    public func strokes(_ name: String) -> [[CGPoint]]? {
        if let c = lock.withLock({ cache[name] }) { return c }
        guard let e = entries[name] else { return nil }
        let s = e.d.flatMap { SVGPath.polylines($0) }.map { $0.map { CGPoint(x: $0.x / 24, y: $0.y / 24) } }
        lock.withLock { cache[name] = s }
        return s
    }
}

/// Reads an SVG path ("M3 10l2 -2v8 a1 1 0 0 1 1 1z") into polylines, curves and arcs sampled into short lines.
enum SVGPath {
    static func polylines(_ d: String) -> [[CGPoint]] {
        var tokens = Tokens(d)
        var out: [[CGPoint]] = []
        var line: [CGPoint] = []
        var pos = CGPoint.zero, start = CGPoint.zero
        var lastControl: CGPoint?, lastCommand: Character = " "
        func finish() { if line.count >= 2 { out.append(line) }; line = [] }
        func to(_ p: CGPoint) { if line.isEmpty { line.append(pos) }; line.append(p); pos = p }
        var command: Character = "M"
        while let c = tokens.command(current: command) {
            command = c
            let rel = c.isLowercase
            func pt() -> CGPoint? {
                guard let x = tokens.number(), let y = tokens.number() else { return nil }
                return rel ? CGPoint(x: pos.x + x, y: pos.y + y) : CGPoint(x: x, y: y)
            }
            var control: CGPoint?
            switch c.uppercased().first! {
            case "M":
                guard let p = pt() else { return out }
                finish(); pos = p; start = p
                command = rel ? "l" : "L"   // further pairs are lines
            case "L":
                guard let p = pt() else { return out }
                to(p)
            case "H":
                guard let x = tokens.number() else { return out }
                to(CGPoint(x: rel ? pos.x + x : x, y: pos.y))
            case "V":
                guard let y = tokens.number() else { return out }
                to(CGPoint(x: pos.x, y: rel ? pos.y + y : y))
            case "C", "S":
                var c1: CGPoint
                if c.uppercased() == "C" {
                    guard let a = pt() else { return out }
                    c1 = a
                } else {
                    c1 = lastControl.map { "CScs".contains(lastCommand) ? CGPoint(x: 2 * pos.x - $0.x, y: 2 * pos.y - $0.y) : pos } ?? pos
                }
                let from = pos
                guard let c2 = pt(), let end = pt() else { return out }
                pos = from
                for i in 1...12 {
                    let t = CGFloat(i) / 12, u = 1 - t
                    to(CGPoint(x: u * u * u * from.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * end.x,
                               y: u * u * u * from.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * end.y))
                }
                control = c2
            case "Q", "T":
                var q: CGPoint
                let from = pos
                if c.uppercased() == "Q" {
                    guard let a = pt() else { return out }
                    q = a
                } else {
                    q = lastControl.map { "QTqt".contains(lastCommand) ? CGPoint(x: 2 * pos.x - $0.x, y: 2 * pos.y - $0.y) : pos } ?? pos
                }
                guard let end = pt() else { return out }
                pos = from
                for i in 1...10 {
                    let t = CGFloat(i) / 10, u = 1 - t
                    to(CGPoint(x: u * u * from.x + 2 * u * t * q.x + t * t * end.x, y: u * u * from.y + 2 * u * t * q.y + t * t * end.y))
                }
                control = q
            case "A":
                guard let rx = tokens.number(), let ry = tokens.number(), let rot = tokens.number(),
                      let large = tokens.flag(), let sweep = tokens.flag(), let end = pt() else { return out }
                for p in arc(from: pos, to: end, rx: rx, ry: ry, rotation: rot, large: large, sweep: sweep) { to(p) }
            case "Z":
                if !line.isEmpty || pos != start { to(start) }
                finish(); pos = start
            default:
                return out
            }
            lastControl = control
            lastCommand = c
        }
        finish()
        return out
    }

    /// An SVG arc as points (the endpoint form turned into centre and angles, as the SVG spec sets out).
    static func arc(from p1: CGPoint, to p2: CGPoint, rx rx0: CGFloat, ry ry0: CGFloat, rotation: CGFloat, large: Bool, sweep: Bool) -> [CGPoint] {
        var rx = abs(rx0), ry = abs(ry0)
        if rx == 0 || ry == 0 || p1 == p2 { return [p2] }
        let phi = rotation * .pi / 180, cp = cos(phi), sp = sin(phi)
        let dx = (p1.x - p2.x) / 2, dy = (p1.y - p2.y) / 2
        let x1 = cp * dx + sp * dy, y1 = -sp * dx + cp * dy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 { rx *= sqrt(lambda); ry *= sqrt(lambda) }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var coef = den == 0 ? 0 : sqrt(max(0, num / den))
        if large == sweep { coef = -coef }
        let cx1 = coef * rx * y1 / ry, cy1 = -coef * ry * x1 / rx
        let cx = cp * cx1 - sp * cy1 + (p1.x + p2.x) / 2, cy = sp * cx1 + cp * cy1 + (p1.y + p2.y) / 2
        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let a = atan2(ux * vy - uy * vx, ux * vx + uy * vy)
            return a
        }
        let t1 = angle(1, 0, (x1 - cx1) / rx, (y1 - cy1) / ry)
        var dt = angle((x1 - cx1) / rx, (y1 - cy1) / ry, (-x1 - cx1) / rx, (-y1 - cy1) / ry)
        if !sweep, dt > 0 { dt -= 2 * .pi } else if sweep, dt < 0 { dt += 2 * .pi }
        let n = max(4, Int(abs(dt) / (.pi / 16)))
        return (1...n).map { i in
            let t = t1 + dt * CGFloat(i) / CGFloat(n)
            return CGPoint(x: cx + rx * cos(t) * cp - ry * sin(t) * sp, y: cy + rx * cos(t) * sp + ry * sin(t) * cp)
        }
    }

    /// Commands and numbers in a path's text, including "1.5.5" (two numbers) and "-.5".
    struct Tokens {
        private let s: [Character]
        private var i = 0
        init(_ d: String) { s = Array(d) }

        private mutating func skip() { while i < s.count, s[i] == " " || s[i] == "," || s[i] == "\n" || s[i] == "\t" { i += 1 } }

        /// The next command letter, or the current one again when numbers follow without one.
        mutating func command(current: Character) -> Character? {
            skip()
            guard i < s.count else { return nil }
            if s[i].isLetter { defer { i += 1 }; return s[i] }
            return current.uppercased() == "Z" ? nil : current
        }

        mutating func flag() -> Bool? {
            skip()
            guard i < s.count, s[i] == "0" || s[i] == "1" else { return nil }
            defer { i += 1 }
            return s[i] == "1"
        }

        mutating func number() -> CGFloat? {
            skip()
            let begin = i
            if i < s.count, s[i] == "-" || s[i] == "+" { i += 1 }
            var dot = false, digits = false
            while i < s.count {
                if s[i].isNumber { digits = true; i += 1 }
                else if s[i] == ".", !dot { dot = true; i += 1 }
                else if (s[i] == "e" || s[i] == "E"), digits, i + 1 < s.count, s[i + 1].isNumber || s[i + 1] == "-" { i += 2 }
                else { break }
            }
            guard digits, let v = Double(String(s[begin..<i])) else { i = begin; return nil }
            return CGFloat(v)
        }
    }
}
