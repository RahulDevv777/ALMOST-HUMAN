import Foundation

/// Turns reply text into something worth saying out loud.
public enum SpeechText {
    public static func clean(_ text: String) -> String {
        var t = text
        t = t.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"https?://\S+"#, with: "the link", options: .regularExpression)
        t = t.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "").replacingOccurrences(of: "`", with: "")
        t = t.replacingOccurrences(of: #"(?m)^\s*(#+|[-*•]|\d+[.)])\s+"#, with: "", options: .regularExpression)
        t = t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return human(t)
    }

    /// Lines only software says, never a person (owner, 2026-12-15: "it should talk like a real human, not like a
    /// coding bot"). A whole sentence of filler is dropped; a machine report becomes what a person would say.
    static func human(_ sentence: String) -> String {
        let fillers = [#"^(certainly|absolutely|of course)[!.]?$"#, #"^sure,? i can help( you)? with that[.!]?$"#,
                       #"^let me (check|see|look into) (that|this)( for you)?[.!]?$"#, #"^i('ll| will) (now )?(proceed|execute|perform)\b.*$"#,
                       #"^(processing|working on it)\.{0,3}$"#]
        let lower = sentence.lowercased()
        if fillers.contains(where: { lower.range(of: $0, options: .regularExpression) != nil }) { return "" }
        let reports: [(String, String)] = [(#"^task (completed|complete|done)( successfully)?[.!]?$"#, "Done."),
                                           (#"^(the )?(action|operation|request) (was|has been) (completed|successful|executed)( successfully)?[.!]?$"#, "Done."),
                                           (#"^as an ai( language model)?,\s*"#, "")]
        var t = sentence
        for (pattern, plain) in reports {
            if let r = t.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                t = t.replacingCharacters(in: r, with: plain)
                if let first = t.first, plain.isEmpty { t = first.uppercased() + t.dropFirst() }
            }
        }
        return t
    }
}

/// Cuts streaming text into whole sentences, so each can be spoken as soon as it is complete.
public struct SentenceChunker: Sendable {
    private var buffer = ""
    private static let abbreviations: Set<String> = ["mr", "mrs", "ms", "dr", "st", "vs", "etc", "e.g", "i.e"]

    public init() {}

    public mutating func push(_ text: String) -> [String] {
        buffer += text
        var out: [String] = []
        var start = buffer.startIndex
        var i = buffer.startIndex
        while i < buffer.endIndex {
            let c = buffer[i]
            let next = buffer.index(after: i)
            var boundary = false
            if c == "\n" {
                boundary = true
            } else if ".!?".contains(c), next < buffer.endIndex, buffer[next].isWhitespace {
                boundary = c != "." || !Self.isAbbreviation(buffer[start..<i])
            }
            if boundary {
                let s = buffer[start...i].trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { out.append(s) }
                start = next
            }
            i = next
        }
        buffer = String(buffer[start...])
        return out
    }

    public mutating func flush() -> String? {
        let s = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        return s.isEmpty ? nil : s
    }

    private static func isAbbreviation(_ before: Substring) -> Bool {
        let word = before.split(whereSeparator: \.isWhitespace).last.map(String.init)?.lowercased() ?? ""
        return abbreviations.contains(word)
    }
}
