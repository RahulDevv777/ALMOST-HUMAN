import Foundation

/// Turns reply text into something worth saying out loud.
public enum SpeechText {
    public static func clean(_ text: String) -> String {
        var t = text
        t = t.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"https?://\S+"#, with: "the link", options: .regularExpression)
        t = t.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "").replacingOccurrences(of: "`", with: "")
        t = t.replacingOccurrences(of: #"(?m)^\s*(#+|[-*•]|\d+[.)])\s+"#, with: "", options: .regularExpression)
        return t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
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
