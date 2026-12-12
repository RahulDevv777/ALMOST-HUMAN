import Foundation

/// Something drawn beside Almost Human's bubble. It only shows.
public struct Card: Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable { case table, bars, timeline, parts, maths }
    public let kind: Kind
    public let title: String
    /// A table's column names; empty for the others.
    public var header: [String] = []
    /// table: cells. bars: name, number. timeline: when, what. parts: name, amount, share. maths: name, sum, answer.
    public var rows: [[String]] = []
    /// bars and parts: how long each bar is, 0 to 1.
    public var lengths: [Double] = []
    public var footer: String?
}

/// Draws a card. `show` is false when it couldn't be drawn.
public protocol CardShower: Sendable {
    func show(_ card: Card) async -> Bool
}

/// Reads a card from `content`: a title line, then one line per entry with cells split by "|".
/// The reasons for refusing never repeat anything from the card.
public enum CardReader {
    public struct Refused: Error, Equatable { public let why: String }
    static let maxCell = 60

    public static func read(kind: String, content: String) throws -> Card {
        guard let kind = Card.Kind(rawValue: kind) else { throw Refused(why: "There is no card of that kind.") }
        var lines = content.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !($0.contains("-") && $0.allSatisfy { "|-: ".contains($0) }) }
        guard lines.count >= 2 else { throw Refused(why: "A card needs a title line and then at least one line.") }
        let title = lines.removeFirst()
        let rows = lines.map(cells)
        guard title.count <= maxCell, rows.allSatisfy({ $0.allSatisfy { $0.count <= maxCell } }) else {
            throw Refused(why: "Something on it is longer than \(maxCell) characters.")
        }
        var card = Card(kind: kind, title: title)
        func atMost(_ n: Int, _ what: String) throws { if rows.count > n { throw Refused(why: "That's more than \(n) \(what).") } }
        func pairs() throws { if !rows.allSatisfy({ $0.count == 2 && !$0[0].isEmpty && !$0[1].isEmpty }) { throw Refused(why: "Each line needs two parts split by |.") } }
        func amounts() throws -> [Double] {
            try rows.map { r in
                guard let n = Sums.number(r[1]) else { throw Refused(why: "Each amount must be a plain number, not below zero.") }
                return n
            }
        }
        switch kind {
        case .table:
            guard rows.count >= 2 else { throw Refused(why: "A table needs a line of column names and at least one row.") }
            guard rows[0].count <= 5 else { throw Refused(why: "That's more than 5 columns.") }
            guard rows.count <= 11 else { throw Refused(why: "That's more than 10 rows.") }
            guard rows.allSatisfy({ $0.count == rows[0].count }) else { throw Refused(why: "Every row needs as many cells as there are columns.") }
            card.header = rows[0]
            card.rows = Array(rows.dropFirst())
        case .bars:
            try atMost(10, "bars"); try pairs()
            let n = try amounts(), most = n.max() ?? 0
            card.rows = rows
            card.lengths = n.map { most > 0 ? $0 / most : 0 }
        case .timeline:
            try atMost(12, "entries"); try pairs()
            card.rows = rows
        case .parts:
            try atMost(10, "parts"); try pairs()
            let n = try amounts(), total = n.reduce(0, +)
            guard total > 0 else { throw Refused(why: "The amounts add up to nothing.") }
            card.lengths = n.map { $0 / total }
            card.rows = zip(rows, card.lengths).map { r, share in
                let percent = Int((share * 100).rounded())
                return r + [percent == 0 && share > 0 ? "<1%" : "\(percent)%"]
            }
            card.footer = "Total \(Sums.written(total))"
        case .maths:
            try atMost(8, "sums")
            card.rows = try rows.map { r in
                guard r.count <= 2, let sum = r.last, let answer = Sums.work(sum) else {
                    throw Refused(why: "I can't work one of those sums out safely. Use numbers with + − × ÷ and brackets; write a rise of 10% as * 110%.")
                }
                return [r.count == 2 ? r[0] : "", sum, Sums.written(answer)]
            }
        }
        return card
    }

    private static func cells(_ line: String) -> [String] {
        var l = Substring(line)
        if l.count > 1, l.hasPrefix("|"), l.hasSuffix("|") { l = l.dropFirst().dropLast() }
        return l.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

/// Plain sums, worked out here so an answer on a card is never a guess.
enum Sums {
    static let limit = 1e12
    /// Commas only where they group thousands (1,200 or 1,00,000), so "3,14" is never read as 314.
    private static let plain = #"^(\d+|\d{1,3}(,\d{3})+|\d{1,2}(,\d{2})+,\d{3})(\.\d+)?$"#

    /// A number written plainly, with or without commas, from zero up.
    static func number(_ s: String) -> Double? {
        guard s.range(of: plain, options: .regularExpression) != nil, let n = Double(s.replacingOccurrences(of: ",", with: "")), n <= limit else { return nil }
        return n
    }

    static func written(_ n: Double) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = true
        f.groupingSeparator = ","
        f.groupingSize = 3
        f.maximumFractionDigits = 4
        f.minusSign = "−"
        return f.string(from: NSNumber(value: n == 0 ? 0 : n)) ?? "\(n)"
    }

    static func work(_ sum: String) -> Double? {
        guard !sum.isEmpty, sum.count <= CardReader.maxCell else { return nil }
        var parser = Parser(Array(sum))
        guard let v = parser.expression(), parser.atEnd, v.isFinite, abs(v) <= limit, v == 0 || abs(v) >= 0.00005 else { return nil }
        return v
    }

    private struct Parser {
        let s: [Character]
        var i = 0
        init(_ s: [Character]) { self.s = s }
        var atEnd: Bool { mutating get { peek() == nil } }
        mutating func peek() -> Character? {
            while i < s.count, s[i].isWhitespace { i += 1 }
            return i < s.count ? s[i] : nil
        }
        mutating func take(_ any: String) -> Character? {
            guard let c = peek(), any.contains(c) else { return nil }
            i += 1
            return c
        }
        mutating func expression() -> Double? {
            guard var total = term()?.value else { return nil }
            while let op = take("+-−") {
                // "100 + 10%" means different things to different people, so it isn't answered.
                guard let next = term(), !next.barePercent else { return nil }
                total = op == "+" ? total + next.value : total - next.value
            }
            return total
        }
        mutating func term() -> (value: Double, barePercent: Bool)? {
            guard var t = factor() else { return nil }
            while let op = take("*×/÷") {
                guard let next = factor() else { return nil }
                if op == "/" || op == "÷" {
                    guard next.value != 0 else { return nil }
                    t = (t.value / next.value, false)
                } else {
                    t = (t.value * next.value, false)
                }
            }
            return t
        }
        mutating func factor() -> (value: Double, barePercent: Bool)? {
            if take("-−") != nil { return factor().map { (-$0.value, $0.barePercent) } }
            var value: Double
            if take("(") != nil {
                guard let inner = expression(), take(")") != nil else { return nil }
                value = inner
            } else {
                _ = peek()
                let start = i
                while i < s.count, s[i].isASCII, s[i].isNumber || s[i] == "," || s[i] == "." { i += 1 }
                guard let n = Sums.number(String(s[start..<i])) else { return nil }
                value = n
            }
            if take("%") != nil { return (value / 100, true) }
            return (value, false)
        }
    }
}

/// Almost Human's `card` tool.
public enum CardTool {
    public static func make(_ shower: CardShower) -> ToolSpec {
        ToolSpec(
            declaration: ToolDeclaration(
                name: "card",
                description: """
                    Draw a small card on the owner's screen when something is easier to see than hear. When they ask for a table or a comparison, draw it here, even if they also ask you to open an app: type or save it into Notes or any other app only when they say to write it in that app. Cards are for: a comparison or numbered steps (table), amounts side by side (bars), things in time order (timeline), what a whole is made of (parts), or working out sums (maths). content: the first line is the title, then one line per entry, cells split by |. table: first line after the title is the column names (at most 5 columns, 10 rows). bars: name | number (at most 10). timeline: time or date | what (at most 12, in order). parts: name | number (at most 10; the shares and total are added for you). maths: name | sum, using numbers, + - * / % and brackets; never put the answer, it is worked out for you (at most 8). Each cell at most 60 characters.
                    """,
                parameters: .object([
                    "kind": .string("the kind of card", oneOf: Card.Kind.allCases.map(\.rawValue)),
                    "content": .string("title line, then one line per entry"),
                ], required: ["kind", "content"])),
            classify: { _ in .observe },
            run: { a, _ in
                do {
                    let card = try CardReader.read(kind: a["kind"]?.stringValue ?? "", content: a["content"]?.stringValue ?? "")
                    guard await shower.show(card) else { return .failed("The card couldn't be drawn.") }
                    let answers = card.kind == .maths ? " The answers: " + card.rows.map { "\($0[1]) = \($0[2])" }.joined(separator: "; ") + "." : ""
                    return .ok("The card is on screen.\(answers) Say one short line about it; don't read it all out.")
                } catch let refused as CardReader.Refused {
                    return .failed("I drew no card. \(refused.why) Fix it, or just say it in words.")
                }
            })
    }
}
