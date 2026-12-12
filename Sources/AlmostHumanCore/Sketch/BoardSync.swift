import Foundation

/// Matches what Almost Human is saying right now to the part of the drawing it is about, so the board draws that part and
/// shows those words at the same moment.
public enum BoardSync {
    /// The sentence being said `fraction` of the way through `clip` (a clip is a few sentences spoken as one).
    public static func sentence(in clip: String, at fraction: Double) -> String {
        let sentences = split(clip)
        guard !sentences.isEmpty else { return "" }
        let total = Double(sentences.reduce(0) { $0 + $1.count })
        var at = min(max(0, fraction), 0.9999) * total
        for s in sentences {
            if at < Double(s.count) { return s }
            at -= Double(s.count)
        }
        return sentences[sentences.count - 1]
    }

    /// The part whose words best match `sentence`, if any matches well; never earlier than `from`.
    public static func part(for sentence: String, says: [String], from: Int = 0) -> Int? {
        let heard = words(sentence)
        guard heard.count >= 2 else { return nil }
        var best: (i: Int, score: Double)?
        for (i, say) in says.enumerated() where i >= from {
            let w = words(say)
            guard !w.isEmpty else { continue }
            let score = Double(heard.intersection(w).count) / Double(heard.count)
            if score >= 0.6, score > (best?.score ?? 0) { best = (i, score) }
        }
        return best?.i
    }

    static func split(_ text: String) -> [String] {
        var out: [String] = [], cur = ""
        for ch in text {
            cur.append(ch)
            if ".!?".contains(ch) { let t = cur.trimmingCharacters(in: .whitespaces); if !t.isEmpty { out.append(t) }; cur = "" }
        }
        let t = cur.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { out.append(t) }
        return out
    }

    static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count > 1 })
    }
}
