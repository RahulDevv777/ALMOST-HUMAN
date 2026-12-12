import Foundation

/// A phrase the owner taught and what they mean by it, in their own words. The model carries the steps out
/// afresh each time with the ordinary tools; nothing is replayed by code.
public struct Shortcut: Sendable, Equatable {
    public let phrase: String
    public let steps: String
}

extension MemoryStore {
    static let maxShortcuts = 20, maxSteps = 300, maxPhrase = 60

    public enum ShortcutRefused: Error, Equatable { case badPhrase, tooMany }

    /// The request or phrase without case, punctuation and the polite words around it.
    static func spoken(_ s: String) -> String {
        var t = " " + s.lowercased().replacingOccurrences(of: "’", with: "'")
            .map { $0.isLetter || $0.isNumber || $0 == "'" ? String($0) : " " }.joined()
            .split(separator: " ").joined(separator: " ") + " "
        var before = ""
        while before != t {
            before = t
            let me = Called.fillerWords.joined(separator: " ")
            for w in (me.isEmpty ? [] : ["hey " + me, me]) + ["okay", "ok", "please", "can you", "could you", "now"] {
                if t.hasPrefix(" \(w) ") { t.removeFirst(w.count + 1) }
                if t.hasSuffix(" \(w) ") { t.removeLast(w.count + 1) }
            }
        }
        return t.trimmingCharacters(in: .whitespaces)
    }

    static func isSending(_ steps: String) -> Bool {
        steps.range(of: #"\b(send|text|message|whatsapp|slack|email|mail|reply|tell|sms|imessage|let \w+ know)\b"#,
                    options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func isTeaching(_ words: String) -> Bool {
        words.range(of: #"\b(when(ever)?|if) i (say|tell you)\b|\bshortcut\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Saved only from the owner's own words: they must hold both the phrase and the steps, and a new one must be
    /// put as teaching, so a page, email, chat or file can't plant one.
    public func saveShortcut(phrase: String, steps: String, turn: Int) throws {
        let phrase = Self.spoken(phrase)
        let steps = steps.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard phrase.split(separator: " ").count >= 2, phrase.count <= Self.maxPhrase,
              ControlWord.detect(phrase, awaitingAnswer: true) == nil else { throw ShortcutRefused.badPhrase }
        guard !steps.isEmpty else { throw Refused.empty }
        guard steps.count <= Self.maxSteps else { throw Refused.tooLong }
        let existing = try shortcuts().contains { $0.phrase == phrase }
        func theirs(_ words: String) -> Bool {
            (existing || Self.isTeaching(words))
                && (" " + Self.spoken(words) + " ").contains(" \(phrase) ") && MemoryFilter.saidByOwner(steps, in: words)
        }
        let now = said[turn] ?? ""
        let words = theirs(now) ? now : recentWords(turn)
        if let why = MemoryFilter.refusal(steps) ?? MemoryFilter.refusal(phrase) ?? MemoryFilter.refusal(now) { throw Refused.isPrivate(why) }
        guard theirs(words) else { throw Refused.notYourWords }
        let others = try shortcuts().filter { $0.phrase != phrase }
        guard others.count < Self.maxShortcuts else { throw ShortcutRefused.tooMany }
        try db.run("INSERT INTO shortcuts(phrase, steps, at) VALUES (?, ?, ?) ON CONFLICT(phrase) DO UPDATE SET steps = excluded.steps, at = excluded.at",
                   [.text(phrase), .text(steps), .double(Date().timeIntervalSince1970)])
    }

    public func shortcuts() throws -> [Shortcut] {
        try db.run("SELECT phrase, steps FROM shortcuts ORDER BY at").map { Shortcut(phrase: $0[0], steps: $0[1]) }
    }

    public func forgetShortcut(_ words: String) throws -> Bool {
        let said = " " + Self.spoken(words) + " "
        // The longest phrase they named, so "start my day" isn't taken for a shorter one inside it.
        guard let hit = try shortcuts().filter({ said.contains(" \($0.phrase) ") }).max(by: { $0.phrase.count < $1.phrase.count }) else { return false }
        try db.run("DELETE FROM shortcuts WHERE phrase = ?", [.text(hit.phrase)])
        return true
    }

    /// The shortcut this turn's request is, if the whole request is its phrase.
    func fired(_ turn: Int) -> Shortcut? {
        let request = Self.spoken(said[turn] ?? "")
        return (try? shortcuts())?.first { $0.phrase == request }
    }

    /// A turn that uses or teaches a shortcut: nothing else is learned from it.
    public func isShortcut(turn: Int) -> Bool { fired(turn) != nil || Self.isTeaching(said[turn] ?? "") || skillTurns.contains(turn) }

    /// For the `<state>` block of this turn only.
    public func shortcutLines(turn: Int) -> [String] {
        guard let s = fired(turn) else { return [] }
        return ["shortcut (the owner taught this and just said its phrase: do these steps now with your tools, checking each): when they say \"\(s.phrase)\" they mean: \(s.steps)"]
    }

    /// A send during a shortcut asks first (the owner's rule). A shortcut about sending also covers the two
    /// requests after it, so "which one?" or "keep going" can't slip a send through.
    func askSends(turn: Int, steps: String) { askUntil[turn] = turn + (Self.isSending(steps) ? 2 : 0) }

    /// Called when saved shortcuts are read out to the model, which may then run one.
    func shortcutsWereRead(turn: Int) {
        guard let all = try? shortcuts(), all.contains(where: { Self.isSending($0.steps) }) else { return }
        askUntil[turn] = turn + 2
    }

    public func sendsMustAsk(turn: Int) -> Bool { askUntil.contains { $0.key <= turn && turn <= $0.value } }
}

/// Almost Human's `shortcut` tool: save, list and forget what the owner teaches.
public enum ShortcutTools {
    public static func make(_ store: MemoryStore) -> ToolSpec {
        ToolSpec(
            declaration: ToolDeclaration(
                name: "shortcut",
                description: "Shortcuts the owner teaches: a phrase and what they mean by it. save: only when they say when I say …, or ask for a shortcut; phrase is their words for it, steps are what to do, in their own words; saving the same phrase changes it. Saving does not do the steps. list: what they taught. forget: the phrase. Use this, not memory, for such phrases. When a state line says a shortcut was just said, do its steps; no need to call this.",
                parameters: .object([
                    "action": .string("What to do", oneOf: ["save", "list", "forget"]),
                    "phrase": .string("save, forget: the phrase, e.g. start my day"), "steps": .string("save: what they mean, in their own words"),
                ], required: ["action"])),
            timeout: .seconds(10),
            classify: { _ in .observe },
            run: { a, context in
                let phrase = a["phrase"]?.stringValue ?? ""
                switch a["action"]?.stringValue ?? "" {
                case "save":
                    do {
                        try await store.saveShortcut(phrase: phrase, steps: a["steps"]?.stringValue ?? "", turn: context.turn)
                        return .ok("Saved. When they say \"\(phrase)\" you'll get these steps. Don't do them now.")
                    } catch MemoryStore.Refused.isPrivate(let why) {
                        return .failed("Not saved: that looks like \(why), and I don't keep those.")
                    } catch MemoryStore.Refused.notYourWords {
                        return .failed("Not saved: a shortcut is made only from the owner saying it (\"when I say …, do …\"), in their own words. Ask them to say it that way.")
                    } catch MemoryStore.Refused.tooLong, MemoryStore.Refused.empty {
                        return .failed("Not saved: say what to do in one short sentence.")
                    } catch MemoryStore.ShortcutRefused.badPhrase {
                        return .failed("Not saved: the phrase needs at least two words and can't be yes, no, stop or cancel.")
                    } catch MemoryStore.ShortcutRefused.tooMany {
                        return .failed("Not saved: there are 20 shortcuts already. Ask which to forget.")
                    }
                case "list":
                    let all = try await store.shortcuts()
                    await store.shortcutsWereRead(turn: context.turn)
                    return .ok(all.isEmpty ? "No shortcuts yet." : all.map { "\"\($0.phrase)\": \($0.steps)" }.joined(separator: "\n"))
                case "forget":
                    return try await store.forgetShortcut(phrase) ? .ok("Forgotten.") : .failed("There's no shortcut for that.")
                default:
                    return .failed("I can save, list or forget shortcuts.")
                }
            })
    }
}
