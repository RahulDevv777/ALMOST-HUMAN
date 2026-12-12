import Foundation

/// Where Almost Human shows herself on screen. The owner picks it in Settings.
public enum PresenceMode: String, Codable, Sendable, CaseIterable {
    /// Quick things in a pill that grows out of the notch; big things bring the orb down (the default).
    case notchAndOrb
    /// The orb in the corner for everything, as before.
    case orbOnly

    public var title: String {
        switch self {
        case .notchAndOrb: "Notch and orb"
        case .orbOnly: "Orb only"
        }
    }
}

/// Which of her two bodies is on screen right now.
public enum Presence: Sendable, Equatable {
    case none, notch, orb

    /// Things that need room, so the orb comes down for them.
    public struct Big: OptionSet, Sendable, CustomStringConvertible {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        /// Her drawing board is up.
        public static let board = Big(rawValue: 1 << 0)
        /// A drawn card (table, timeline...) is up.
        public static let card = Big(rawValue: 1 << 1)
        /// A yes/no question is waiting.
        public static let question = Big(rawValue: 1 << 2)
        /// The type box is waiting for words.
        public static let typeBox = Big(rawValue: 1 << 3)
        /// Something went wrong and she says so.
        public static let error = Big(rawValue: 1 << 4)
        /// A status line or a helper's news is showing.
        public static let notice = Big(rawValue: 1 << 5)
        /// The owner clicked the pill to bring her down.
        public static let pinned = Big(rawValue: 1 << 6)

        public var description: String { "Big(\(rawValue))" }
    }

    /// Asleep shows nothing, unless something is waiting on the owner. Big things get the orb; everything else stays
    /// in the notch. "Orb only" is the old way.
    /// `earsReady`: on a fresh wake she appears only once her mic is open, so what you see means "talk now".
    /// `showing`: she is already on screen; then she stays, even while the mic reopens.
    public static func choose(awake: Bool, mode: PresenceMode, big: Big, earsReady: Bool = true, showing: Bool = false) -> Presence {
        let waiting = !big.isDisjoint(with: [.question, .typeBox])
        guard awake || waiting else { return .none }
        if !earsReady && !showing && big.isEmpty { return .none }
        if mode == .orbOnly || !big.isEmpty { return .orb }
        return .notch
    }
}
