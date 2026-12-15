import Foundation

/// Whether the owner asked for a drawing. Decided from their own words by plain rules, never by the model
/// (owner, 2026-12-15: a plain "what do you mean by…" opened the board; explain in words unless they ask to see it).
public enum DrawAsk {
    private static let asks = [
        #"\b(draw|drawing|draws|sketch|diagram|diagrams|illustrate|illustration|whiteboard|white board|visuali[sz]e|flowchart|flow chart|mind ?map)\b"#,
        // "on board", "on the board", "use the board", "with your board", "put it on a board", "board it" (2026-12-16: "on board"
        // without "the" was refused).
        #"\b(on|onto|in|use|using|with|via) (the |your |a |that |this )?(white ?)?board\b(?! (of|members?|meetings?|game|directors))"#,
        #"\bboard (it|this|that)\b"#,
        #"\b(picture|image) (of|it|that|this)\b"#,
        #"\bshow (me|it|that|this) (a |the |as a |in a )?(picture|drawing|diagram|sketch)\b"#,
        #"\b(show|explain) (me |it |that |this )?visually\b"#,
    ]
    /// Words that carry on the drawn lesson: "next", "go on", "yes".
    private static let carryOn = #"^((ok(ay)?|yes|yeah|yep|sure|so|right|good|got it)[ ,]+)*(ok(ay)?|yes|yeah|yep|sure|next|go on|carry on|continue|keep going|and then|what'?s next|next one|next part|go ahead|more)( please)?$"#

    public static func wanted(_ said: String) -> Bool {
        let s = said.lowercased()
        return asks.contains { s.range(of: $0, options: .regularExpression) != nil }
    }

    /// Whether this request may draw: they asked now, or they drew last time and are only saying to carry on.
    public static func allowed(_ said: String, drewBefore: Bool) -> Bool {
        if wanted(said) { return true }
        let s = said.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return drewBefore && s.range(of: carryOn, options: .regularExpression) != nil
    }
}
