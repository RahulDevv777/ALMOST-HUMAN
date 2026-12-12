import Foundation

/// How the owner wants their assistant referred to. The owner decides; the app never assumes one.
public enum Pronoun: String, Codable, Sendable, CaseIterable {
    case she, he, they

    public var title: String { self == .she ? "She / her" : self == .he ? "He / him" : "They / them" }
    public var subject: String { rawValue }
    public var object: String { self == .she ? "her" : self == .he ? "him" : "them" }
    public var possessive: String { self == .she ? "her" : self == .he ? "his" : "their" }
}

/// The voices the on-device speech engine has, grouped so the owner picks by sound, not by code.
public enum VoiceChoice {
    public static let feminine = ["af_heart", "af_bella", "af_nicole", "af_sarah", "af_sky", "bf_emma", "bf_isabella"]
    public static let masculine = ["am_adam", "am_michael", "bm_george", "bm_lewis"]

    public static func isMasculine(_ id: String) -> Bool { id.hasPrefix("am_") || id.hasPrefix("bm_") }

    /// "Heart (US)", "George (UK)": a readable name for a voice id.
    public static func title(_ id: String) -> String {
        let parts = id.split(separator: "_")
        guard parts.count == 2 else { return id }
        return parts[1].capitalized + (parts[0].hasPrefix("b") ? " (UK)" : " (US)")
    }
}

/// What the assistant answers to. The wake name is simply the name the owner gave.
public enum Called {
    /// The name when the owner hasn't chosen one yet.
    public static let fallback = "Almost Human"

    /// Words in the name, lower-cased, letters only: "Mr. Wick" → ["mr", "wick"].
    public static func words(_ name: String) -> [String] {
        let cleaned = String(name.lowercased().map { $0.isLetter || $0.isNumber || $0 == "'" ? $0 : " " })
        return cleaned.split(separator: " ").map(String.init)
    }

    /// Set from the settings so small helpers that strip "hey <name>" know the current name.
    nonisolated(unsafe) public static var current = fallback

    /// The current name as a regular expression (words separated by any spaces), for patterns that skip "Almost Human, …".
    public static var regex: String {
        let w = words(current).map { NSRegularExpression.escapedPattern(for: $0) }
        return w.isEmpty ? "(?!)" : w.joined(separator: #"[\s,.]+"#)
    }

    /// Words to drop from the start of a request: greetings plus the current name's words.
    public static var fillerWords: [String] { words(current) }
}
