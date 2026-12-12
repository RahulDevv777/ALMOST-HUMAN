import Foundation

/// The only words code reacts to by itself: stopping the assistant, and answering a question it asked.
/// Everything else goes to the model. Only a whole utterance counts ("no, send it to Priya" is an edit).
public enum ControlWord: Sendable, Equatable {
    case stop, yes, no

    private static let stops: Set<String> = ["stop", "stop it", "stop talking", "be quiet", "shut up", "never mind", "nevermind", "that's enough"]
    private static let yeses: Set<String> = ["yes", "yeah", "yep", "yup", "sure", "ok", "okay", "do it", "go ahead", "send it", "confirm", "yes please"]
    private static let nos: Set<String> = ["no", "nope", "don't", "do not", "no thanks", "cancel", "don't send it"]

    public static func detect(_ utterance: String, awaitingAnswer: Bool) -> ControlWord? {
        var t = utterance.lowercased().replacingOccurrences(of: "’", with: "'")
        t = String(t.map { $0.isLetter || $0.isNumber || $0 == "'" ? $0 : " " })
        t = t.split(separator: " ").joined(separator: " ")
        let me = Called.fillerWords.joined(separator: " ")
        for prefix in ["hey \(me) ", "\(me) "] where !me.isEmpty && t.hasPrefix(prefix) { t.removeFirst(prefix.count) }

        if stops.contains(t) { return .stop }
        if awaitingAnswer {
            if yeses.contains(t) { return .yes }
            if nos.contains(t) { return .no }
        }
        return t == "cancel" ? .stop : nil
    }
}
