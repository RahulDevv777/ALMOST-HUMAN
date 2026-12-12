import Foundation

/// Telling whether two requests ask for the same thing, from their words alone: no model, no waiting.
/// Speech-to-text and everyday talk never repeat a sentence exactly (BUG-18).
enum Habits {
    /// Words that say how something was asked, not what for.
    private static var asking: Set<String> { Set(["can", "could", "you", "want", "another", "some", "please", "okay", "hey",
        "again", "now", "just", "will", "would", "need", "often", "ask"] + Called.fillerWords) }
    /// Words too common to make two requests alike by themselves.
    private static let common: Set<String> = ["play", "open", "song", "youtube", "find", "show", "search", "music", "video", "app",
        "stop", "back", "close", "check", "get", "give", "tell", "today", "tomorrow", "safari", "google", "near"]

    /// The words that say what is asked for, without plural "s".
    static func words(_ s: String) -> Set<String> {
        Set(MemoryFilter.telling(s).map { $0.count >= 4 && $0.hasSuffix("s") && !$0.hasSuffix("ss") ? String($0.dropLast()) : $0 })
            .subtracting(asking)
    }

    /// Most of the shorter request is in the other, and at least one shared word names something in particular.
    static func alike(_ a: Set<String>, _ b: Set<String>) -> Bool {
        if a == b { return !a.isEmpty }
        let shared = a.intersection(b)
        return shared.count >= 2 && Double(shared.count) >= 0.6 * Double(min(a.count, b.count)) && !shared.subtracting(common).isEmpty
    }
}
