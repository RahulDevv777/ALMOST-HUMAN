import Foundation
import AlmostHumanCore

/// What to make of something heard while Almost Human was talking.
public enum Interruption: Equatable, Sendable {
    /// Noise, a filler, or her own voice coming back: she carries on where she was.
    case carryOn
    /// "Stop", "wait": she stops and listens.
    case stop
    /// A real remark: she drops the rest and answers it.
    case words(String)

    private static let halts: Set<String> = ["stop", "stop it", "stop talking", "wait", "wait wait", "hold on", "hang on", "pause", "enough", "one second", "be quiet", "cancel", "cancel that", "cancel it"]
    private static let noise: Set<String> = ["thank you", "thanks for watching", "thank you for watching", "thank you very much"]

    public static func read(_ heard: String, saying: String) -> Interruption {
        // What the ears write for sounds that aren't words: [BLANK_AUDIO], (music), *coughs*.
        let plain = heard.replacingOccurrences(of: #"\[[^\]]*\]|\([^)]*\)|\*[^*]*\*"#, with: " ", options: .regularExpression)
        func words(_ s: String) -> [String] {
            s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }).map(String.init)
        }
        var said = words(plain)
        let me = Called.fillerWords
        while said.count > 1, said.first == "hey" || (!me.isEmpty && said.starts(with: me)) {
            said.removeFirst(said.first == "hey" ? 1 : me.count)
        }
        let phrase = said.joined(separator: " ")
        if halts.contains(phrase) || ControlWord.detect(phrase, awaitingAnswer: false) == .stop { return .stop }
        // One stray word is what the ears make of a noise or a television.
        guard said.count >= 2, !noise.contains(phrase), !Overheard.isNoise(plain) else { return .carryOn }
        func pairs(_ w: [String]) -> [String] { zip(w, w.dropFirst()).map { "\($0) \($1)" } }
        let mine = Set(pairs(words(saying))), theirs = pairs(said)
        if Double(theirs.filter(mine.contains).count) >= Double(theirs.count) * 0.6 { return .carryOn }
        return .words(heard.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
