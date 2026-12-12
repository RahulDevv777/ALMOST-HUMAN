import Foundation

/// What the owner's words ask of focus mode, read in code. Only a whole request counts: anything with more in it
/// goes to the model as before.
public enum FocusRequest: Equatable, Sendable {
    case start(minutes: Int), stop, add([String]), remove(String), list

    public static func read(_ words: String) -> FocusRequest? {
        var t = words.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = t.last, ".!?,".contains(last) { t.removeLast() }
        t = t.replacingOccurrences(of: #"^(?:(?:hey|hi|ok|okay|so|then|and|now)\b[\s,]*)?(?:\#(Called.regex)\b[\s,]*)?(?:please\b[\s,]*)?"#,
                                   with: "", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: #"[\s,]+please$"#, with: "", options: [.regularExpression, .caseInsensitive])

        func match(_ pattern: String) -> [String]? {
            guard let r = try? NSRegularExpression(pattern: "^(?:" + pattern + ")$", options: .caseInsensitive),
                  let m = r.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
            return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: t).map { String(t[$0]) } ?? "" }
        }
        let list = #"(?:my |the )?distractions?(?: list)?"#
        let mode = #"(?: mode| time| session)"#
        if match(#"(?:stop|end)(?: the| my)? focus"# + mode + "?") != nil { return .stop }
        if let g = match(#"(?:(?:(?:start|begin)(?: a)? )?focus"# + mode + #"?|(?:start|begin)(?: a)? focus) for (.+)"#) {
            return minutes(g[0]).map { .start(minutes: $0) }
        }
        if match(#"focus mode|(?:start|begin)(?: a)? focus"# + mode + "?") != nil { return .start(minutes: 25) }
        // One or more such endings, as speech runs on: "as my distraction in distraction list". "in" and "on" need
        // "list", so "add a section on distractions" stays a normal request.
        let det = #"(?:(?:a|my|the) )?distractions?"#
        let ending = "(?: (?:to|as) " + det + "(?: list)?| (?:in|into|on) " + det + " list)"
        if let g = match("add (.+?)" + ending + "+") {
            let names = g[0].replacingOccurrences(of: #"\s*,\s*(?:and\s+)?|\s+and\s+"#, with: "\n", options: [.regularExpression, .caseInsensitive])
                .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return names.isEmpty ? nil : .add(names)
        }
        if let g = match("(?:remove|delete|take) (.+?) (?:from|off) " + list) { return .remove(g[0]) }
        if match(#"(?:what(?: are|'s on| is on|’s on)|(?:list|show|read)(?: me)?) "# + list) != nil { return .list }
        return nil
    }

    private static let numbers: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "ninety": 90,
    ]

    /// "25 minutes", "twenty-five minutes", "an hour". nil if it is anything else, or outside 1 to 240.
    private static func minutes(_ said: String) -> Int? {
        let s = said.lowercased().replacingOccurrences(of: "-", with: " ")
        if s == "an hour" { return 60 }
        if s == "half an hour" { return 30 }
        var words = s.split(separator: " ").map(String.init)
        guard let unit = words.popLast(), !words.isEmpty else { return nil }
        let times: Int
        switch unit {
        case "minute", "minutes", "min", "mins": times = 1
        case "hour", "hours": times = 60
        default: return nil
        }
        let count: Int
        if words.count == 1, let n = Int(words[0]) ?? numbers[words[0]] { count = n }
        else if words.count == 2, let tens = numbers[words[0]], tens >= 20, let one = numbers[words[1]], one < 10 { count = tens + one }
        else { return nil }
        guard count > 0, count <= 240, count * times <= 240 else { return nil }
        return count * times
    }
}
