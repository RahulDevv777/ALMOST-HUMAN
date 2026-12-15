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

    /// The little pictures a drawing can use.
    public static let props = ["person", "laptop", "phone", "server", "database", "cloud", "house", "sun", "document",
                               "box", "money", "clock", "lock", "idea", "book", "globe", "heart", "car",
                               "bus", "wheel", "gear", "fuel", "drop", "tree", "fire", "wind", "bolt", "battery", "eye", "brain",
                               "key", "mail", "chart", "search", "cart", "signal", "food"]

    /// Words that suggest a picture, most particular first. Owner, 2026-12-15: drawings were "boxes, boxes"; every part
    /// is now a little picture of the real thing when its words name one.
    static let hints: [(String, [String])] = [
        ("bus", ["bus", "buses", "coach", "transit"]),
        ("car", ["car", "cars", "vehicle", "taxi", "road", "traffic", "drive", "driving"]),
        ("fuel", ["fuel", "diesel", "petrol", "gasoline", "tank", "refuel", "pump"]),
        ("gear", ["engine", "motor", "gear", "gears", "gearbox", "machine", "mechanism", "transmission", "piston", "pistons", "crankshaft"]),
        ("wheel", ["wheel", "wheels", "tyre", "tyres", "tire", "tires", "axle", "spin", "spins", "rotate", "rotates"]),
        ("fire", ["fire", "heat", "heats", "heated", "boil", "boils", "burn", "burns", "burning", "flame", "flames", "hot", "combustion", "explosion", "explodes", "spark"]),
        ("wind", ["air", "wind", "breath", "breathe", "oxygen", "exhaust", "smoke", "blow", "blows", "steam"]),
        ("drop", ["water", "drop", "drops", "rain", "liquid", "oil", "river", "sea", "ocean", "coolant", "sweat", "milk", "tea", "coffee", "juice", "drink", "pour", "wash"]),
        ("bolt", ["electricity", "electric", "power", "energy", "current", "voltage", "charge"]),
        ("battery", ["battery", "batteries", "charging"]),
        ("tree", ["tree", "trees", "plant", "plants", "leaf", "leaves", "seed", "seeds", "forest", "garden", "root", "roots"]),
        ("sun", ["sun", "sunlight", "light", "solar", "daylight"]),
        ("cloud", ["cloud", "clouds", "sky", "icloud"]),
        ("heart", ["heart", "blood", "love", "health", "pulse"]),
        ("brain", ["brain", "mind", "think", "thinks", "thinking", "memory", "remember", "ai", "decide", "decides", "neurons"]),
        ("eye", ["eye", "eyes", "see", "sees", "look", "looks", "watch", "view", "vision", "sight"]),
        ("food", ["food", "eat", "eats", "meal", "lunch", "dinner", "breakfast", "digest", "stomach", "cook", "cooking"]),
        ("person", ["person", "people", "user", "users", "driver", "customer", "customers", "human", "student", "teacher", "worker",
                    "passenger", "passengers", "man", "woman", "child", "kid", "friend", "patient", "doctor", "you", "me"]),
        ("phone", ["phone", "mobile", "smartphone", "iphone", "call", "calls"]),
        ("laptop", ["laptop", "computer", "pc", "mac", "browser", "screen", "website", "software", "app", "apps", "program"]),
        ("server", ["server", "servers", "backend", "api"]),
        ("database", ["database", "databases", "db", "storage", "records", "store", "stores", "saved"]),
        ("globe", ["internet", "world", "web", "global", "earth", "planet", "online", "network", "country", "countries"]),
        ("signal", ["wifi", "signal", "wireless", "radio", "bluetooth", "antenna", "broadcast"]),
        ("mail", ["email", "emails", "mail", "message", "messages", "letter", "inbox", "send", "sends"]),
        ("key", ["key", "keys", "password", "unlock", "login", "access", "ignition"]),
        ("lock", ["lock", "locked", "secure", "security", "safe", "private", "privacy"]),
        ("money", ["money", "cash", "pay", "pays", "payment", "price", "cost", "bank", "salary", "dollar", "dollars", "rupee", "rupees", "coin", "coins", "profit"]),
        ("cart", ["shop", "shopping", "buy", "buys", "cart", "order", "orders", "purchase", "checkout"]),
        ("chart", ["chart", "graph", "data", "growth", "stats", "statistics", "sales", "results", "numbers", "measure"]),
        ("search", ["search", "searches", "find", "finds", "google", "lookup", "query"]),
        ("clock", ["time", "clock", "hour", "hours", "minute", "minutes", "wait", "waits", "schedule", "timer", "later"]),
        ("document", ["document", "documents", "file", "files", "page", "pages", "paper", "report", "note", "notes", "form", "text"]),
        ("book", ["book", "books", "learn", "learns", "study", "read", "reads", "lesson", "school", "class"]),
        ("idea", ["idea", "ideas", "bulb", "insight", "solution", "plan"]),
        ("house", ["house", "home", "building", "office", "room"]),
    ]

    /// The library's proper drawing for each of the little ones drawn in code, used whenever the library is there.
    static let better: [String: String] = [
        "person": "user", "laptop": "device-laptop", "phone": "device-mobile", "server": "server", "database": "database",
        "cloud": "cloud", "house": "home", "sun": "sun", "document": "file-text", "box": "box", "money": "cash", "clock": "clock",
        "lock": "lock", "idea": "bulb", "book": "book", "globe": "world", "heart": "heart", "car": "car", "bus": "bus",
        "wheel": "steering-wheel", "gear": "settings", "fuel": "gas-station", "drop": "droplet", "tree": "tree", "fire": "flame",
        "wind": "wind", "bolt": "bolt", "battery": "battery-2", "eye": "eye", "brain": "brain", "key": "key", "mail": "mail",
        "chart": "chart-bar", "search": "search", "cart": "shopping-cart", "signal": "wifi", "food": "tools-kitchen-2",
    ]

    /// What to ask the image model to draw for a part: the thing it names (`prop`) when the library has no drawing of
    /// that very thing, only something near it or nothing. nil when the library's own drawing is right.
    public static func wanted(for part: Part, library: SketchLibrary? = SketchLibrary.shared) -> String? {
        guard let p = part.prop?.trimmingCharacters(in: .whitespaces), SketchLibrary.plain(p).count >= 3 else { return nil }
        // Without the library there is no telling what is missing, so nothing is asked for.
        guard let library, !props.contains(p.lowercased()) else { return nil }
        if let m = library.match(p), m.exact { return nil }
        return SketchLibrary.plain(p)
    }

    /// The picture for a part: the one it names (any of the library's thousands), else one its words suggest, else none
    /// (it gets a numbered circle). A name from the library is used as it is; one of the few drawn in code is swapped
    /// for the library's proper drawing of it when there is one.
    public static func picture(for part: Part, library: SketchLibrary? = SketchLibrary.shared) -> String? {
        func upgraded(_ name: String) -> String {
            if let lib = library, let b = better[name], lib.has(b) { return b }
            return name
        }
        if let p = part.prop?.trimmingCharacters(in: .whitespaces), !p.isEmpty {
            if props.contains(p) { return upgraded(p) }
            if let hit = library?.find(p) { return hit }
        }
        // The label first, then the note; within them the earliest word that names something ("Sun heats the sea" is the sun).
        for text in [part.label, part.detail] {
            let words = text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            for w in words { if let hit = hints.first(where: { $0.1.contains(w) }) { return upgraded(hit.0) } }
        }
        // A thing the hints don't know, named in the label ("Rocket", "Guitar"): the library's drawing of it.
        if let lib = library {
            for w in part.label.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init) where w.count >= 4 {
                if lib.has(w) { return w }
            }
        }
        return nil
    }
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
