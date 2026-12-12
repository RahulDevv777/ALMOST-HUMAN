import Foundation

/// Questions about right now (the time, the date, the weather, the battery) get a one-sentence answer, never a drawing.
/// Decided from the owner's words by plain rules, never by the model (owner, 2026-12-11: "what is time" opened the board).
public enum QuickAsk {
    private static var fillers: [String] { ["so", "hey", Called.fillerWords.joined(separator: " "), "okay", "ok", "um", "uh", "please", "can you", "could you",
                                  "tell me", "just", "and", "now", "quickly"].filter { !$0.isEmpty } }
    private static let patterns = [
        #"^(what|whats)( is)?( the)?( current)? time( now| right now| is it)?$"#,
        #"^what time is it( now| right now)?$"#,
        #"^(the )?(current )?time( now| please)?$"#,
        #"^(what|whats)( is)?( the| todays)? date( today| now)?$"#,
        #"^(the |todays )?date( today)?$"#,
        #"^what day is (it|today)( today)?$"#,
        #"^(what|whats|hows|how is)( is)?( the)? (weather|temperature)( like)?( today| outside| now| right now| tomorrow)?$"#,
        #"^is it (going to|gonna) rain( today| tomorrow)?$"#,
        #"^how much battery( do i have| is left| left)?$"#,
        #"^(what|whats)( is)?( my)? battery( level)?$"#,
    ]

    public static func isQuick(_ said: String) -> Bool {
        let parts = said.lowercased().replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: { "?.!\n".contains($0) })
            .map(clean).filter { !$0.isEmpty }
        guard !parts.isEmpty else { return false }
        return parts.allSatisfy { p in patterns.contains { p.range(of: $0, options: .regularExpression) != nil } }
    }

    private static func clean(_ s: Substring) -> String {
        var t = s.replacingOccurrences(of: "'", with: "")
            .map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined()
            .split(separator: " ").joined(separator: " ")
        var changed = true
        while changed {
            changed = false
            for f in fillers where t == f || t.hasPrefix(f + " ") {
                t = String(t.dropFirst(f.count)).trimmingCharacters(in: .whitespaces); changed = true
            }
        }
        return t
    }
}
