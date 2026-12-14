import CryptoKit
import Foundation

/// What a request that names a skill leads to.
public enum SkillUse: Sendable, Equatable {
    case ready(name: String, steps: String)
    /// New, or changed by something other than the owner's voice: ask before the first use.
    case needsYes(name: String, steps: String)
    case unusable(String)
}

extension MemoryStore {
    static let maxSkillName = 60

    public enum SkillRefused: Error, Equatable { case badName, exists, missing, tooMany }

    /// Two words or more, so an everyday word can't set one off, and never a word that stops or answers her.
    static func isSkillName(_ name: String) -> Bool {
        name.split(separator: " ").count >= 2 && name.count <= maxSkillName && ControlWord.detect(name, awaitingAnswer: true) == nil
    }

    static func isSkillTalk(_ words: String) -> Bool {
        words.range(of: #"\bskills?\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func mark(_ steps: String) -> String {
        SHA256.hash(data: Data(steps.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func isApproved(_ name: String, _ steps: String) -> Bool {
        (try? db.run("SELECT 1 FROM skills_ok WHERE name = ? AND hash = ?", [.text(name), .text(Self.mark(steps))]).isEmpty) == false
    }

    private func approve(_ name: String, _ steps: String) {
        _ = try? db.run("INSERT INTO skills_ok(name, hash) VALUES (?, ?) ON CONFLICT(name) DO UPDATE SET hash = excluded.hash",
                        [.text(name), .text(Self.mark(steps))])
    }

    /// The owner said yes to these exact steps.
    public func approveSkill(_ name: String, _ steps: String, turn: Int) { approve(name, steps) }

    /// The skill this turn's whole request asks for: "do …", "run the … skill", or just its name. nil: none.
    public func skillAsked(turn: Int, in folder: SkillFolder) -> SkillUse? {
        guard fired(turn) == nil else { return nil }
        var request = Self.spoken(said[turn] ?? "")
        while let lead = ["so ", "then ", "and "].first(where: { request.hasPrefix($0) }) { request = Self.spoken(String(request.dropFirst(lead.count))) }
        guard let name = folder.names().first(where: { name in
            let pattern = "^(?:(?:do|run|start|use) (?:(?:the|my) )?(?:skill )?)?" + NSRegularExpression.escapedPattern(for: name) + "(?: skill)?$"
            return request.range(of: pattern, options: .regularExpression) != nil
        }) else { return nil }
        skillTurns.insert(turn)
        guard let steps = folder.text(name), !steps.isEmpty else { return .unusable("I can't read any steps in the skill \(name).") }
        guard steps.count <= SkillFolder.maxLength else { return .unusable("The skill \(name) is too long for me. Keep it under \(SkillFolder.maxLength) characters.") }
        if let why = MemoryFilter.refusal(steps) { return .unusable("I won't use the skill \(name): it looks like it holds \(why).") }
        if Self.isSending(steps) { askSends(turn: turn, steps: steps) }
        return isApproved(name, steps) ? .ready(name: name, steps: steps) : .needsYes(name: name, steps: steps)
    }

    /// The owner's own words must hold the name and the steps, and put it as teaching, so a page, email, chat or
    /// file can't plant one.
    private func skillWords(turn: Int, name: String, asking: String, also: (String) -> Bool) -> String? {
        func theirs(_ words: String) -> Bool {
            words.range(of: asking, options: [.regularExpression, .caseInsensitive]) != nil
                && (" " + Self.spoken(words) + " ").contains(" \(name) ") && also(words)
        }
        return [said[turn] ?? "", recentWords(turn)].first(where: theirs)
    }

    /// A new skill, or with `adding` more steps at the end of one. Adding never approves what someone else wrote there.
    public func saveSkill(name: String, steps: String, adding: Bool, turn: Int, in folder: SkillFolder) throws {
        let name = Self.spoken(name)
        let steps = steps.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isSkillName(name) else { throw SkillRefused.badName }
        guard !steps.isEmpty else { throw Refused.empty }
        if let why = MemoryFilter.refusal(steps) ?? MemoryFilter.refusal(name) ?? MemoryFilter.refusal(said[turn] ?? "") { throw Refused.isPrivate(why) }
        guard skillWords(turn: turn, name: name, asking: adding ? #"\b(add|skill)\b"# : #"\bskill\b"#,
                         also: { MemoryFilter.saidByOwner(steps, in: $0) }) != nil else { throw Refused.notYourWords }
        skillTurns.insert(turn)
        let old = folder.text(name)
        if adding {
            guard let old else { throw SkillRefused.missing }
            let new = old + "\n" + steps
            guard new.count <= SkillFolder.maxLength else { throw Refused.tooLong }
            let trusted = isApproved(name, old)
            try folder.write(name, new)
            if trusted { approve(name, new) }
        } else {
            guard !folder.taken(name) else { throw SkillRefused.exists }
            guard folder.names().count < SkillFolder.maxSkills else { throw SkillRefused.tooMany }
            guard steps.count <= SkillFolder.maxLength else { throw Refused.tooLong }
            try folder.write(name, steps)
            approve(name, steps)
        }
    }

    public func forgetSkill(name: String, turn: Int, in folder: SkillFolder) throws -> Bool {
        let name = Self.spoken(name)
        guard skillWords(turn: turn, name: name, asking: #"\b(forget|delete|remove)\b"#, also: { _ in true }) != nil else { throw Refused.notYourWords }
        guard try folder.trash(name) else { return false }
        try db.run("DELETE FROM skills_ok WHERE name = ?", [.text(name)])
        return true
    }

    func skillList(in folder: SkillFolder) -> [String] {
        folder.names().map { name in
            isApproved(name, folder.text(name) ?? "") ? name : "\(name) (new or changed: I'll ask before using it)"
        }
    }
}

/// Almost Human's `skill` tool: teach, add to, list and forget skills. It never hands out a skill's steps: those reach the
/// model only when the owner asks for that skill.
public enum SkillTools {
    public static func make(_ store: MemoryStore, _ folder: SkillFolder) -> ToolSpec {
        var tool = ToolSpec(
            declaration: ToolDeclaration(
                name: "skill",
                description: "Skills: longer ways of doing things, kept as text files the owner can edit. Use when they say the word skill, or \"add to <skill name>: …\". save: a new one, only from them teaching it (\"learn a skill called …: …\"); name is their words, two or more; text is what to do, in their own words. add: more steps at the end of one. list: their names. forget: move one to the Trash. Saving does not do the steps. To run one the owner just says \"do <name>\"; you then get its steps in a state line. For a short phrase taught with \"when I say …\", use shortcut instead.",
                parameters: .object([
                    "action": .string("What to do", oneOf: ["save", "add", "list", "forget"]),
                    "name": .string("save, add, forget: the skill's name, e.g. morning check"), // Called "text" so the activity log keeps only its length.
                    "text": .string("save, add: what to do, in their own words"),
                ], required: ["action"])),
            timeout: .seconds(10),
            classify: { a in
                switch a["action"]?.stringValue {
                case "list": return .observe
                case "forget": return .outward(.delete, summary: "Shall I put the \"\(a["name"]?.stringValue ?? "")\" routine you taught me in the Bin?")
                default: return .act
                }
            },
            run: { a, context in
                let name = a["name"]?.stringValue ?? "", action = a["action"]?.stringValue ?? ""
                do {
                    switch action {
                    case "save", "add":
                        try await store.saveSkill(name: name, steps: a["text"]?.stringValue ?? "", adding: action == "add", turn: context.turn, in: folder)
                        return .ok("Saved in the Almost Human Skills folder. They run it by saying \"do \(name)\". Don't do the steps now.")
                    case "list":
                        let all = await store.skillList(in: folder)
                        return .ok(all.isEmpty ? "No skills yet." : all.joined(separator: "\n"))
                    case "forget":
                        return try await store.forgetSkill(name: name, turn: context.turn, in: folder) ? .ok("Moved to the Trash.") : .failed("There's no skill with that name.")
                    default:
                        return .failed("I can save, add to, list or forget skills.")
                    }
                } catch MemoryStore.Refused.isPrivate(let why) {
                    return .failed("Not saved: that looks like \(why), and I don't keep those.")
                } catch MemoryStore.Refused.notYourWords {
                    return .failed("Not done: this must come from the owner saying it, with the skill's name, in their own words. Ask them to say it that way.")
                } catch MemoryStore.Refused.tooLong {
                    return .failed("Not saved: a skill can hold \(SkillFolder.maxLength) characters.")
                } catch MemoryStore.Refused.empty {
                    return .failed("Not saved: I need the steps.")
                } catch MemoryStore.SkillRefused.badName {
                    return .failed("Not saved: a skill's name needs two words or more, and can't be a stop or yes/no phrase.")
                } catch MemoryStore.SkillRefused.exists {
                    return .failed("There is already a skill with that name. They can say \"add to \(name): …\", or forget it first.")
                } catch MemoryStore.SkillRefused.missing {
                    return .failed("There's no skill with that name yet.")
                } catch MemoryStore.SkillRefused.tooMany {
                    return .failed("There are \(SkillFolder.maxSkills) skills already. Ask which to forget.")
                }
            })
        // Nothing to ask about if there is nothing to forget.
        tool.precheck = { a, _ in
            guard a["action"]?.stringValue == "forget" else { return nil }
            return folder.names().contains(MemoryStore.spoken(a["name"]?.stringValue ?? "")) ? nil : .failed("There's no skill with that name.")
        }
        return tool
    }
}
