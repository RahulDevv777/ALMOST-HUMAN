import Foundation

/// "Switch to your local brain" and "go back online", decided in plain code from the owner's words (owner,
/// 2026-12-11). Only a direct order counts: asking *about* a local model is a normal question.
public enum BrainSwitch: Equatable, Sendable {
    case local, online

    public static func read(_ words: String) -> BrainSwitch? {
        var t = words.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while let last = t.last, ".!?,".contains(last) { t.removeLast() }
        t = t.replacingOccurrences(of: #"^(?:(?:hey|hi|ok|okay|so|then|and|now)\b[\s,]*)?(?:\#(Called.regex)\b[\s,]*)?(?:please\b[\s,]*)?"#,
                                   with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[\s,]+please$"#, with: "", options: .regularExpression)
        // How people really say it: "I want you to…", "I wanted to…", "can you…", "let's…", "you should…".
        t = t.replacingOccurrences(of: #"^(?:(?:can|could|would|will) you (?:please )?|i (?:want|wanted|need|needed|would like|'d like|'d want) (?:you )?to |(?:i )?(?:want|need) you to |you (?:should|need to|must|have to) |let'?s |let us |i'm asking you to |go ahead and )"#,
                                   with: "", options: .regularExpression)
        func match(_ pattern: String) -> Bool { t.range(of: "^(?:" + pattern + ")$", options: .regularExpression) != nil }
        let verb = #"(?:(?:start |begin )?(?:switch|change|go|move|turn|swap|use|using|run|work|think)(?: over)?)"#
        let to = #"(?: (?:to|into|on|with|in))?"#
        let poss = #"(?: (?:your|the|my|a))?"#
        let kind = #"(?: (?:brain|brains|brand|branding|brane|brainy|bring|mode|model|llm|ai|one|main|online|local|offline))*"#
        if match(verb + to + poss + #" (?:local|offline|on[- ]device)"# + kind) { return .local }
        if match(#"(?:be|stay) (?:local|offline)"#) { return .local }
        if match(verb + #"(?: back)?"# + to + poss + #" (?:online|cloud|main|normal|usual|default|nvidia|nemotron)"# + kind) { return .online }
        if match(#"(?:go|switch|come|get)(?: back)? (?:to )?(?:the )?(?:online|normal|usual|main|cloud)(?: (?:brain|mode|model))?"#) { return .online }
        if match(#"(?:back online|online again)"#) { return .online }
        return nil
    }
}
