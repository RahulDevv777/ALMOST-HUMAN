import Foundation

/// Whether what the owner said so far stops mid-thought ("add a reminder saying that", "open Safari and"): then she
/// keeps listening a little longer before acting (owner's OK, 2026-12-15: she acted on "set a reminder" before they
/// had said what it was for, and they had to correct her).
public enum Unfinished {
    /// Words a finished request never ends on.
    static let hangingWords: Set<String> = ["and", "or", "but", "saying", "says", "called", "named", "titled", "to", "for",
                                            "about", "with", "the", "a", "an", "my", "your", "of", "then", "because", "that",
                                            "which", "like", "from", "at", "in", "on", "into", "is", "are", "was", "it's",
                                            "um", "uh", "so", "if", "when", "also", "plus", "um,"]
    /// Ending on these is finished even though the last word alone looks hanging ("what's it about", "turn it on").
    static let finishedEndings = ["what is it about", "what's it about", "what is that about", "what's that about", "turn it on",
                                  "switch it on", "put it on", "what are you up to", "carry on", "go on", "log in", "sign in",
                                  "zoom in", "check in", "come in", "back to", "what is this for", "what's this for", "that's it",
                                  "that is it", "and so on", "i like that", "like that", "do that", "is that", "what was that",
                                  "how about that", "after that", "all of that", "do it like that", "say that", "about that",
                                  "what's that", "what is that", "and that", "for that", "with that", "remember that", "delete that",
                                  "send that", "open that", "close that", "undo that", "redo that", "keep that", "try that"]

    public static func looks(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return false }
        if t.hasSuffix("...") || t.hasSuffix("…") || t.hasSuffix(",") || t.hasSuffix(" -") || t.hasSuffix("—") { return true }
        // A question mark means they finished asking.
        if t.hasSuffix("?") { return false }
        let words = t.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
        guard let last = words.last else { return false }
        let phrase = words.joined(separator: " ")
        if finishedEndings.contains(where: { phrase == $0 || phrase.hasSuffix(" " + $0) }) { return false }
        // "Saying that" is unfinished; "do that" was caught above.
        if words.count >= 2, ["saying", "says", "called", "named", "titled", "message", "write", "type", "tell"].contains(words[words.count - 2]), last == "that" { return true }
        return hangingWords.contains(last)
    }
}
