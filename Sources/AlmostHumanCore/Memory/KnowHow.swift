import Foundation

/// How a kind of request worked before: an outline built by code from the calls that succeeded. It is only ever a
/// hint in words; nothing is replayed. Tool results, typed text, searches, commands and file paths never go in.
public enum KnowHow {
    /// Turns that used these teach nothing: messages and the user's own stores.
    static let never: Set<String> = ["send_message", "memory", "notebook", "notes", "shortcut", "skill", "schedule", "scheduled_message"]
    static let maxLength = 300

    public static func recipe(from messages: [ChatMessage], words: String) -> String? {
        let calls = messages.flatMap(\.toolCalls)
        if calls.contains(where: { never.contains($0.name) || Connections.isConnection($0.name) }) { return nil }
        let asked = Habits.words(words)
        let steps = worked(messages).map { line($0, asked: asked) }
        guard steps.count >= 2 else { return nil }
        let text = String(steps.joined(separator: " → ").prefix(maxLength))
        return MemoryFilter.refusal(text) == nil ? text : nil
    }

    /// The calls that succeeded, in order. Each result is matched to the step that made it, as ids can repeat between steps.
    private static func worked(_ messages: [ChatMessage]) -> [ToolCall] {
        var waiting: [ToolCall] = [], done: [ToolCall] = []
        for m in messages {
            if m.role == .assistant { waiting = m.toolCalls }
            guard m.role == .tool, let i = waiting.firstIndex(where: { $0.id == m.toolCallID }) else { continue }
            let call = waiting.remove(at: i)
            if !m.isError { done.append(call) }
        }
        return done
    }

    /// Only what is listed here is ever taken from a call's arguments.
    private static func line(_ c: ToolCall, asked: Set<String>) -> String {
        let a = c.arguments
        switch c.name {
        case "open": return "open " + place(a["target"]?.stringValue ?? "", asked: asked)
        case "read_page": return "read_page " + place(a["url"]?.stringValue ?? "", asked: asked)
        case "inspect": return "inspect " + app(a["target"]?.stringValue)
        case "operate":
            let steps = (a["steps"]?.arrayValue ?? []).compactMap { s -> String? in
                guard let kind = s["do"]?.stringValue, kind.allSatisfy({ $0.isLetter || $0 == "_" }) else { return nil }
                switch kind {
                case "click_text": return "click " + label(s["text"]?.stringValue, asked: asked)
                case "choose": return "choose " + label(s["option"]?.stringValue, asked: asked)
                case "key": return "key " + label(s["key"]?.stringValue, asked: [])
                default: return kind   // fill and type: never what was entered
                }
            }
            return "operate " + app(a["target"]?.stringValue) + ": " + steps.joined(separator: "; ")
        default:
            guard let action = a["action"]?.stringValue, action.allSatisfy({ $0.isLetter || $0 == "_" }) else { return c.name }
            return c.name + " " + action
        }
    }

    private static func app(_ name: String?) -> String {
        let n = (name ?? "").trimmingCharacters(in: .whitespaces)
        return n.isEmpty || n.lowercased() == "front" ? "the front app" : short(n) ?? "an app"
    }

    /// A short run of plain words, or nil.
    private static func short(_ s: String) -> String? {
        s.count <= 30 && s.split(separator: " ").count <= 4 && !s.contains("/") && !s.contains("@") && !s.contains(where: \.isNewline) ? s : nil
    }

    private static func label(_ s: String?, asked: Set<String>) -> String {
        guard let s, let kept = short(s) else { return "something" }
        let w = Habits.words(kept)
        return !w.isEmpty && w.isSubset(of: asked) ? "<their words>" : "\"\(kept)\""
    }

    /// A web address without anything after "?", an app's name, or just "a file".
    private static func place(_ target: String, asked: Set<String>) -> String {
        let t = target.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("~") || t.hasPrefix("/") || t.lowercased().hasPrefix("file:") { return "a file" }
        if t.lowercased().hasPrefix("mailto:") { return "an email link" }
        let isAddress = t.contains("://") || t.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)+(/|$)"#, options: [.regularExpression, .caseInsensitive]) != nil
        guard isAddress else { return app(t) }
        guard let u = URLComponents(string: t.contains("://") ? t : "https://" + t), let host = u.host else { return "a web page" }
        // Path parts that carry the request or look like an id are cut off there.
        var path = ""
        for part in u.path.split(separator: "/").prefix(3) {
            guard part.count <= 20, !part.contains("+"), !part.contains("@"), part.filter(\.isNumber).count < 5,
                  Habits.words(String(part)).isDisjoint(with: asked) else { break }
            path += "/" + part
        }
        return host + path
    }
}

public struct HowNote: Sendable, Equatable {
    public let key: String, said: String, recipe: String
}

/// What happened to a note, for the log (never its words).
public enum KnowHowEvent: Sendable, Equatable { case ready, dropped }

extension MemoryStore {
    static let maxNotes = 50

    /// After a turn: drop a hint that didn't hold, otherwise count how it worked this time.
    @discardableResult
    public func finishKnowHow(turn: Int, words: String, messages: [ChatMessage], completed: Bool, asked: Bool) -> KnowHowEvent? {
        if let used = hinted.removeValue(forKey: turn) {
            let failed = messages.contains { m in
                m.role == .tool && m.isError && used.recipe.contains(m.toolName ?? "\u{0}") && !m.text.hasPrefix("Not run") && m.text != "Stopped."
            }
            if failed { _ = try? db.run("DELETE FROM knowhow WHERE key = ?", [.text(used.key)]); return .dropped }
        }
        // "Tell me …" asks for something; only telling someone else is a message. (Sending is excluded by the tool anyway.)
        let forMe = words.range(of: #"^\W*((hey )?\#(Called.regex)\W+)?((please|can you|could you) )?tell me\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        guard learningOn, completed, !asked, !isShortcut(turn: turn), forMe || !Learner.isMessage(words), MemoryFilter.refusal(words) == nil,
              case let habit = Habits.words(words), habit.count >= 2, let recipe = KnowHow.recipe(from: messages, words: words),
              !isForgottenHow(habit) else { return nil }
        let now = Date().timeIntervalSince1970
        _ = try? db.run("DELETE FROM knowhow WHERE at < ?", [.double(now - 30 * 86400)])
        let said = String(words.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        let before = (try? knowHow().count) ?? 0
        if let row = alikeNote(habit) {
            _ = try? db.run("UPDATE knowhow SET n = n + 1, recipe = ?, at = ?, ready = CASE WHEN ready = 0 AND n + 1 >= \(Self.repeats) THEN ? ELSE ready END WHERE key = ?",
                            [.text(recipe), .double(now), .double(now), .text(row.key)])
        } else {
            _ = try? db.run("INSERT OR REPLACE INTO knowhow(key, said, recipe, n, at, ready) VALUES (?, ?, ?, 1, ?, 0)",
                            [.text(habit.sorted().joined(separator: " ")), .text(said), .text(recipe), .double(now)])
        }
        let ready = ((try? knowHow().count) ?? 0) > before
        _ = try? db.run("DELETE FROM knowhow WHERE key NOT IN (SELECT key FROM knowhow ORDER BY at DESC LIMIT \(Self.maxNotes))")
        return ready ? .ready : nil
    }

    /// For the `<state>` block of this turn only: at most one, and never beside a taught shortcut.
    public func knowHowLines(turn: Int) -> [String] {
        guard learningOn, !isShortcut(turn: turn), let note = alikeNote(Habits.words(said[turn] ?? ""), readyOnly: true) else { return [] }
        hinted[turn] = note
        return ["know-how (how a request like this worked before; a guide only, check each step): \(note.recipe)"]
    }

    private func alikeNote(_ words: Set<String>, readyOnly: Bool = false) -> HowNote? {
        notes(readyOnly ? "WHERE ready > 0" : "", []).first { Habits.alike(words, Set($0.key.split(separator: " ").map(String.init))) }
    }

    private func notes(_ filter: String, _ args: [SQLiteDB.Value]) -> [HowNote] {
        ((try? db.run("SELECT key, said, recipe FROM knowhow \(filter) ORDER BY at DESC", args)) ?? []).map { HowNote(key: $0[0], said: $0[1], recipe: $0[2]) }
    }

    /// The notes she actually uses (seen often enough), newest first.
    public func knowHow(since: Date? = nil) throws -> [HowNote] {
        notes("WHERE ready > 0 AND ready >= ?", [.double(since?.timeIntervalSince1970 ?? 0)])
    }

    private func isForgottenHow(_ words: Set<String>) -> Bool {
        ((try? db.run("SELECT topic FROM forgotten WHERE topic LIKE 'how: %'")) ?? [])
            .contains { Habits.alike(words, Set($0[0].dropFirst(5).split(separator: " ").map(String.init))) }
    }

    /// Removes the one note these words name; it is not picked up again.
    public func forgetKnowHow(_ words: String) throws -> [HowNote] {
        let want = Habits.words(words).subtracting(["how", "open", "do", "forget"])
        let all = Habits.words(words).subtracting(["how", "forget"])
        guard !all.isEmpty else { return [] }
        let hits = notes("", []).filter { n in
            let have = Set(n.key.split(separator: " ").map(String.init)).union(Habits.words(n.said))
            return (want.isEmpty ? all : want).isSubset(of: have)
        }
        if hits.count == 1 {
            try db.run("INSERT OR IGNORE INTO forgotten(topic) VALUES (?)", [.text("how: " + hits[0].key)])
            try db.run("DELETE FROM knowhow WHERE key = ?", [.text(hits[0].key)])
        }
        return hits
    }
}
