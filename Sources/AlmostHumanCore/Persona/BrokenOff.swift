import Foundation

/// A reminder asked for, but the words broke off before saying what. She asks, instead of making one up.
public enum BrokenOff {
    public static func question(_ words: String) -> String? {
        let t = words.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.contains("?") else { return nil }
        let end = t.trimmingCharacters(in: CharacterSet(charactersIn: " .,!…-"))
        let asks = #"\bremind(er)?\b.*\b(saying|says|called|named)( that)?$|\bremind me( to| that)?$|\breminder (to|for|that|saying)$"#
        return end.range(of: asks, options: .regularExpression) == nil ? nil : "Sure. What should the reminder say?"
    }
}
