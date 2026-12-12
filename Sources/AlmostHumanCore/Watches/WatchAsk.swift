import Foundation

public enum WatchAnswer: String, Sendable, Equatable { case keep, stop }

/// How a call to the owner went: not placed (the line or the hourly limit), missed (rang, no pick-up), or picked up
/// with their answer to "keep going?" (nil: none was asked).
public enum CallOutcome: Sendable, Equatable { case notPlaced, missed, pickedUp(WatchAnswer?) }

/// "Is that enough, or should I keep checking?" and reading the owner's answer, in code.
public enum WatchAsk {
    /// Keep first, so a plain "yes" means keep checking.
    public static let question = "Should I keep checking, or is that enough?"
    /// On the Mac a bare "stop" or "that's enough" only stops her talking (the locked listener), so the question
    /// invites an answer that reaches her: "keep going" or "stop watching".
    public static let macQuestion = "Should I keep checking, or stop watching it?"
    public static let again = "Sorry, should I keep checking, or stop?"

    private static let keeps = ["keep going", "keep checking", "keep looking", "keep watching", "keep an eye", "look again", "carry on",
                                "go on", "continue", "keep", "yes", "yeah", "yep", "sure", "ok", "okay"]
    private static let stops = ["that's enough", "thats enough", "that's fine", "that's all", "leave it", "no thanks", "enough", "stop",
                                "cancel", "done", "no", "nope"]

    /// "No need to keep checking", "don't keep going": a keep word that is turned down.
    private static let declines = ["no need", "don't keep", "do not keep", "dont keep", "no more", "stop checking", "stop watching",
                                   "stop looking", "not anymore", "don't need", "do not need"]

    /// The owner's answer; a keep word turned down stops; otherwise, when both kinds are said, the last one wins.
    /// nil when it isn't clear.
    public static func read(_ words: String) -> WatchAnswer? {
        var t = words.lowercased().replacingOccurrences(of: "’", with: "'")
        t = " " + String(t.map { $0.isLetter || $0.isNumber || $0 == "'" ? $0 : " " }).split(separator: " ").joined(separator: " ") + " "
        if declines.contains(where: { t.contains(" \($0) ") }) { return .stop }
        func last(_ list: [String]) -> String.Index? {
            list.compactMap { t.range(of: " \($0) ", options: .backwards)?.lowerBound }.max()
        }
        switch (last(keeps), last(stops)) {
        case (nil, nil): return nil
        case (.some, nil): return .keep
        case (nil, .some): return .stop
        case let (k?, s?): return k > s ? .keep : .stop
        }
    }

    /// No clear answer: repeating watches go on; one that rang because it happened is done.
    public static func `default`(for mode: WatchMode) -> WatchAnswer {
        mode == .every || mode == .new ? .keep : .stop
    }

    public static func reply(_ a: WatchAnswer, every: TimeInterval) -> String {
        a == .keep ? "Okay, I'll keep checking \(often(every))." : "Okay, I've stopped watching that."
    }

    /// "every 30 seconds", "every minute", "every 5 minutes", "every 2 hours".
    public static func often(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded())
        func n(_ v: Int, _ unit: String) -> String { v == 1 ? "every \(unit)" : "every \(v) \(unit)s" }
        if s < 60 || s % 60 != 0 { return s < 60 ? n(s, "second") : n(Int((seconds / 60).rounded()), "minute") }
        if s % 3600 == 0 { return n(s / 3600, "hour") }
        return n(s / 60, "minute")
    }
}
