import Foundation

/// A drawing Almost Human makes on her board while she explains. The brain only says *what* is in it; where everything goes
/// is worked out here (SketchLayout), so a drawing is always tidy and never placed by a guess.
public struct Sketch: Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable {
        /// steps with arrows; a cycle that loops; a tree of parts; things side by side; who sends what to whom;
        /// the topics of a lesson plan; code explained line by line; a little picture of things and arrows.
        case flow, cycle, tree, compare, sequence, roadmap, code, scene
    }

    public struct Part: Sendable, Equatable {
        public var label: String
        /// What she says about it, said while it draws.
        public var say: String
        /// flow, tree: a short note under it. compare: the points, split by ";". scene: words on the arrow to the next.
        public var detail: String = ""
        /// tree: which part it hangs from (0 is the top).
        public var parent: Int?
        /// code: the lines it is about, from 1.
        public var lines: ClosedRange<Int>?
        /// scene: what to draw (see `Sketch.props`).
        public var prop: String?
    }

    public let kind: Kind
    public let title: String
    public var parts: [Part]
    /// code: the code itself, one entry per line.
    public var code: [String] = []
    /// roadmap: the topic they're on now (from 0).
    public var current: Int?

    /// The little pictures a scene can use.
    public static let props = ["person", "laptop", "phone", "server", "database", "cloud", "house", "sun", "document",
                               "box", "money", "clock", "lock", "idea", "book", "globe", "heart", "car"]
}

/// Reads a drawing from the `draw` tool's arguments. Refusals never repeat what was in it.
public enum SketchReader {
    public struct Refused: Error, Equatable { public let why: String }
    static let maxLabel = 32, maxSay = 260, maxDetail = 140, maxCode = 64

    public static func read(_ a: [String: JSONValue]) throws -> Sketch {
        guard let kind = Sketch.Kind(rawValue: a["kind"]?.stringValue ?? "") else { throw Refused(why: "There is no drawing of that kind.") }
        var title = (a["title"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw Refused(why: "It needs a title.") }
        // A long title is shortened, not refused: a redo costs her a pause mid-lesson.
        if title.count > 48 { title = String(title.prefix(46)).trimmingCharacters(in: .whitespaces) + "…" }
        let raw = a["parts"]?.arrayValue ?? []
        var parts: [Sketch.Part] = []
        for p in raw {
            let label = (p["label"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let say = (p["say"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = (p["detail"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty else { throw Refused(why: "Every part needs a label.") }
            guard label.count <= (kind == .sequence ? 70 : maxLabel) else { throw Refused(why: "A label is too long: keep it to a few words.") }
            guard say.count <= maxSay, detail.count <= maxDetail else { throw Refused(why: "A part's words are too long: keep each to a sentence or two.") }
            var part = Sketch.Part(label: label, say: say, detail: detail)
            part.parent = p["parent"]?.intValue
            if let l = p["lines"]?.stringValue { part.lines = lines(l) } else if let n = p["lines"]?.intValue { part.lines = n...n }
            part.prop = p["prop"]?.stringValue?.lowercased()
            parts.append(part)
        }
        var s = Sketch(kind: kind, title: title, parts: parts)
        s.code = (a["code"]?.stringValue ?? "").replacingOccurrences(of: "\t", with: "    ")
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        while s.code.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { s.code.removeLast() }
        s.current = a["current"]?.intValue
        try check(&s)
        return s
    }

    static func lines(_ s: String) -> ClosedRange<Int>? {
        let n = s.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard let a = n.first else { return nil }
        let b = n.count > 1 ? n[1] : a
        return min(a, b)...max(a, b)
    }

    private static func check(_ s: inout Sketch) throws {
        let n = s.parts.count
        func between(_ lo: Int, _ hi: Int, _ what: String) throws {
            if n < lo || n > hi { throw Refused(why: "A \(s.kind.rawValue) drawing needs \(lo) to \(hi) \(what).") }
        }
        switch s.kind {
        case .flow: try between(2, 7, "steps")
        case .cycle: try between(3, 6, "steps")
        case .tree:
            try between(2, 10, "parts")
            for i in 1..<n {
                let p = s.parts[i].parent ?? 0
                s.parts[i].parent = (0..<i).contains(p) ? p : 0
            }
            s.parts[0].parent = nil
            guard SketchLayout.depth(s) <= 3 else { throw Refused(why: "A tree can be at most 4 levels deep.") }
        case .compare:
            try between(2, 3, "columns")
            guard s.parts.allSatisfy({ points($0.detail).count <= 5 }) else { throw Refused(why: "Each column can have at most 5 points.") }
        case .sequence:
            try between(1, 8, "messages")
            guard s.parts.allSatisfy({ message($0.label) != nil }) else { throw Refused(why: "Each message's label must be \"Who → Whom: what\".") }
            guard actors(s).count <= 4 else { throw Refused(why: "At most 4 people or things can take part.") }
        case .roadmap:
            try between(3, 8, "topics")
            if let c = s.current, !(0..<n).contains(c) { s.current = nil }
        case .code:
            try between(1, 6, "explanations")
            guard !s.code.isEmpty, s.code.count <= 16 else { throw Refused(why: "Put the code itself in the code field, 1 to 16 lines.") }
            guard s.code.allSatisfy({ $0.count <= maxCode }) else { throw Refused(why: "A code line is longer than \(maxCode) characters.") }
            for i in s.parts.indices {
                let r = s.parts[i].lines ?? 1...1
                let lo = min(max(1, r.lowerBound), s.code.count), hi = min(max(lo, r.upperBound), s.code.count)
                s.parts[i].lines = lo...hi
            }
        case .scene:
            try between(1, 5, "things")
        }
    }

    /// "Browser → Server: asks for the page" as (from, to, what).
    public static func message(_ label: String) -> (from: String, to: String, what: String)? {
        let norm = label.replacingOccurrences(of: "->", with: "→")
        guard let arrow = norm.range(of: "→") else { return nil }
        let from = norm[..<arrow.lowerBound].trimmingCharacters(in: .whitespaces)
        let rest = norm[arrow.upperBound...]
        let to: String, what: String
        if let colon = rest.firstIndex(of: ":") {
            to = rest[..<colon].trimmingCharacters(in: .whitespaces)
            what = rest[rest.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        } else { to = rest.trimmingCharacters(in: .whitespaces); what = "" }
        guard !from.isEmpty, !to.isEmpty, from.count <= 20, to.count <= 20, what.count <= 40 else { return nil }
        return (from, to, what)
    }

    public static func actors(_ s: Sketch) -> [String] {
        var out: [String] = []
        for p in s.parts { if let m = message(p.label) { for a in [m.from, m.to] where !out.contains(a) { out.append(a) } } }
        return out
    }

    public static func points(_ detail: String) -> [String] {
        detail.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

/// Puts a drawing on Almost Human's board, or takes it away.
public protocol SketchShower: Sendable {
    func show(_ sketch: Sketch) async -> Bool
    func close() async
}
