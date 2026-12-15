import Foundation

/// Whether two titles name the same thing to remember or attend ("Water the plants" and "I need to water the plants at 5 pm").
/// Used so a reminder or event that is already there is not added a second time (owner, 2026-12-15: things done twice;
/// the log showed one reminder added twice in two requests, worded differently). A good assistant says
/// "that's already there" instead of writing it down again.
public enum SameThing {
    static let filler: Set<String> = ["i", "me", "my", "we", "us", "you", "to", "the", "a", "an", "at", "on", "in", "of", "for", "and",
                                      "have", "has", "need", "needs", "must", "should", "please", "remind", "reminder", "reminders",
                                      "remember", "about", "it", "is", "be", "do", "pm", "am", "today", "tomorrow", "tonight",
                                      "o", "clock", "by", "with", "set", "add", "this", "that", "go", "gonna", "want", "will"]

    /// The words that carry the meaning, lower-case, without filler, numbers or plural "s".
    static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init).filter { !filler.contains($0) }.map { w in
            w.count > 3 && w.hasSuffix("s") && !w.hasSuffix("ss") ? String(w.dropLast()) : w
        })
    }

    /// `timed`: both are for the same time, so one being a shorter wording of the other is enough ("Water the plants" at 5 pm
    /// and "I need to water the plants at 5 pm"). Without a time they must be almost the same words: "buy milk and eggs" is not
    /// the "Buy milk" already there (audit 2026-12-15, finding 2).
    public static func same(_ a: String, _ b: String, timed: Bool) -> Bool {
        let x = words(a), y = words(b)
        guard !x.isEmpty, !y.isEmpty else { return a.lowercased() == b.lowercased() }
        if timed, x.isSubset(of: y) || y.isSubset(of: x) { return true }
        return Double(x.intersection(y).count) / Double(x.union(y).count) >= (timed ? 0.6 : 0.8)
    }
}
