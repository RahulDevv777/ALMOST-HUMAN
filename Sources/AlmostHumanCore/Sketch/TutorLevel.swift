import Foundation

/// How simply Almost Human explains and teaches. Caveman is the default for everyone; the owner can change it on the dashboard.
public enum TutorLevel: String, Codable, Sendable, CaseIterable {
    case caveman, intermediate, pro

    public var title: String {
        switch self {
        case .caveman: "Caveman"
        case .intermediate: "Intermediate"
        case .pro: "Pro"
        }
    }

    /// One line for the dashboard.
    public var blurb: String {
        switch self {
        case .caveman: "Tiny words, one idea at a time, everyday comparisons. Anyone gets it."
        case .intermediate: "Plain words with the real terms, each one explained, and an example."
        case .pro: "Precise terms, what happens underneath, and the trade-offs."
        }
    }

    /// How she explains at this level, for her instructions.
    public var style: String {
        switch self {
        case .caveman:
            "Explain to someone who knows nothing at all about this, the way you would to a child you like: tiny everyday words, very short sentences, one idea at a time, and comparisons with everyday things (food, a house, a road, a box). Never use a word you haven't explained; when a real term is needed, say it once and say what it means in baby words. Sound like a friend telling it across the table, not a textbook, and never talk down to them."
        case .intermediate:
            "Explain to someone who knows the basics: plain words, use the real terms and say what each one means, and give one small example."
        case .pro:
            "Explain to an expert: precise terms, what happens underneath and why, and the trade-offs. No hand-holding."
        }
    }
}
