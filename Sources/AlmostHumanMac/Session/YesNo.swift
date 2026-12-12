import Foundation

/// What the owner said when Almost Human asked a yes/no question.
public enum Heard: Sendable, Equatable {
    case yes, no
    /// Something else: a new command. It's a "no" to the question and becomes the next thing Almost Human does.
    case other(String)
    case nothing
}

/// Getting a yes or no from the owner by voice without ever waiting forever.
public enum YesNo {
    /// Asks up to `tries` times. Silence or mumbling counts as no; anything else they say is a no and is
    /// handed to `onOther` as their next command.
    public static func byVoice(_ question: String, tries: Int = 2, isolation: isolated (any Actor)? = #isolation,
                               ask: (String) async -> Heard, onOther: (String) -> Void) async -> Bool {
        for n in 0..<tries {
            if Task.isCancelled { return false }
            switch await ask(n == 0 ? question : "Sorry, I didn't catch that. \(question) Yes or no?") {
            case .yes: return true
            case .no: return false
            case .other(let text): onOther(text); return false
            case .nothing: continue
            }
        }
        return false
    }
}
