import Foundation

/// What Almost Human never keeps, decided in code (memory design §3), and whether a fact really came from the owner.
public enum MemoryFilter {
    private static let never: [(pattern: String, why: String)] = [
        (#"\b(pass ?words?|passcode|passwd|pwd|pin|otp|one[- ]time (code|password)|cvv|cvc|(backup|recovery) (codes?|keys?)|seed phrase|mnemonic)\b"#, "a password or code"),
        (#"\b(api|secret|private|access) ?[-_]?(key|token)s?\b|\bclient secret\b|BEGIN [A-Z ]*PRIVATE KEY|\b(ghp|gho|xox[abp])[-_][A-Za-z0-9-]{10,}"#, "a key"),
        (#"(^|[\s/])\.env\b|\.(pem|p12|pfx|keystore)\b|\bid_(rsa|ed25519|ecdsa)\b|\.ssh\b"#, "a secret file"),
        (#"\b(credit|debit) card( number)?\b.*\d|\b(account|a/c|iban|aadhaa?r|passport|ifsc)\b[^.]{0,20}\d{4}"#, "bank or ID details"),
        (#"\b\d{4}[ -]\d{4}[ -]\d{4}\b|\b[A-Z]{5}\d{4}[A-Z]\b|\b[A-Z]{4}0[A-Z0-9]{6}\b"#, "bank or ID details"),
    ]

    /// Why this may not be remembered, or nil. Phone numbers and email addresses are fine.
    public static func refusal(_ text: String) -> String? {
        if Redactor.text(text) != text { return "a key" }
        for rule in never where text.range(of: rule.pattern, options: [.regularExpression, .caseInsensitive]) != nil { return rule.why }
        if hasCardNumber(text) { return "a card number" }
        return nil
    }

    /// 13–19 digits that pass the card checksum. Numbers written with a leading + are phone numbers.
    static func hasCardNumber(_ text: String) -> Bool {
        guard let re = try? NSRegularExpression(pattern: #"(?<![+\d])\d(?:[ -]?\d){12,18}(?!\d)"#) else { return false }
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).contains { m in
            guard let r = Range(m.range, in: text) else { return false }
            var sum = 0
            for (i, d) in text[r].compactMap(\.wholeNumberValue).reversed().enumerated() {
                sum += i % 2 == 1 ? (d * 2 > 9 ? d * 2 - 9 : d * 2) : d
            }
            return sum % 10 == 0
        }
    }

    private static let filler: Set<String> = ["the", "and", "that", "this", "owner", "user", "his", "her", "their", "them", "they",
        "has", "have", "are", "was", "is", "for", "with", "from", "likes", "like", "prefers", "prefer", "wants", "remember", "now", "my"]

    static func words(_ s: String) -> [String] {
        s.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    /// The words that carry the meaning.
    static func telling(_ s: String) -> [String] { words(s).filter { $0.count >= 3 && !filler.contains($0) } }

    /// Whether the fact is made of what the owner said in this request, so a web page, file, chat or screen
    /// can't plant one. Most of its telling words, every long number and every email address must be theirs.
    public static func saidByOwner(_ fact: String, in said: String) -> Bool {
        let heard = words(said)
        func theirs(_ w: String) -> Bool { heard.contains { $0 == w || (w.count >= 4 && $0.count >= 4 && $0.hasPrefix(w.prefix(4))) } }
        let telling = telling(fact).filter { !["often", "asks"].contains($0) }
        guard !telling.isEmpty, Double(telling.filter(theirs).count) >= Double(telling.count) * 0.6 else { return false }
        let saidDigits = said.filter(\.isNumber)
        for run in fact.matches(of: /\+?\d[\d ()-]{3,}\d/) {
            let digits = run.output.filter(\.isNumber)
            if digits.count >= 5, !saidDigits.contains(digits) { return false }
        }
        for mail in fact.matches(of: /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+/) where !words(String(mail.output)).allSatisfy(theirs) { return false }
        return true
    }
}
