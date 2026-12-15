import Foundation

/// A reminder asked for, but the words broke off before saying what. She asks, instead of making one up.
public enum BrokenOff {
    public static func question(_ words: String) -> String? {
        let t = words.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.contains("?") else { return nil }
        let end = t.trimmingCharacters(in: CharacterSet(charactersIn: " .,!…-"))
        // Also a bare "set a reminder" (owner, 2026-12-15: she explained what a reminder is instead of asking).
        let asks = #"\bremind(er)?\b.*\b(saying|says|called|named)( that)?$|\bremind me( to| that)?$|\breminder (to|for|that|saying)$|^((can|could|will|would) you |please |hey |so |okay |ok |i want you to |i want to )*(set|add|create|make|put|schedule|set up)( me| up)? (a|an|one|another)( new)? reminder( for me| please)*$"#
        return end.range(of: asks, options: .regularExpression) == nil ? nil : "Sure. What should the reminder say?"
    }
}
