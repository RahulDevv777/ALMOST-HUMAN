import Foundation

/// What a watch looks at: a mail in Apple Mail, a public web page, or anything on the Mac or behind a sign-in.
public enum WatchKind: String, Sendable, CaseIterable { case mail, web, screen, app }

/// What kind of request it is: report once after a delay, report at every look, report when a condition becomes true,
/// or report only what is new or changed.
public enum WatchMode: String, Sendable, CaseIterable { case once, every, when, new }

/// Where a report goes: a call, the Mac, or both. Only what the owner asked for.
public struct WatchTell: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let call = WatchTell(rawValue: 1)
    public static let mac = WatchTell(rawValue: 2)

    public var text: String { self == [.call, .mac] ? "both" : contains(.call) ? "call" : "mac" }
    public init(text: String) {
        switch text { case "both": self = [.call, .mac]; case "call": self = .call; default: self = .mac }
    }
}

/// Something the owner told Almost Human to keep an eye on until it happens.
public struct Watch: Sendable, Equatable {
    public let id: Int64
    public let kind: WatchKind
    /// In the owner's words.
    public let what: String
    /// Mail: the sender (a name or an address). Web and screen: the page's address.
    public let target: String
    /// Web and screen: the yes/no question that says it has happened.
    public let question: String
    /// What to do once it happens, in the owner's words; empty means call and tell.
    public let followUp: String
    /// Mail only: fire on every matching mail, not just the first.
    public let repeats: Bool
    public let made: Date
    public let expires: Date
    public let nextCheck: Date
    public let lastCall: Date?
    /// Mail: messages received up to here were already there or already told.
    public let seenUpTo: Date
    /// Waiting for the owner, after the page asked them to sign in.
    public let paused: Bool
    /// Web and screen: ring only when something appears that wasn't there last time.
    public let onlyNew: Bool
    /// What the page showed last time, in a line: the things that bear on the question.
    public let lastSeen: String

    /// Seconds between checks: mail is cheap, a page is looked at rarely so no site locks the owner out.
    /// How often, in seconds, if the owner asked (0: the usual for its kind).
    public let every: TimeInterval
    public static let fastest: TimeInterval = 5
    /// How often an app watch glances at the app when they gave no time.
    public static let glance: TimeInterval = 10
    public var mode: WatchMode = .when
    public var tell: WatchTell = .call
    /// Once: how long after it was made to look.
    public var after: TimeInterval = 0
    /// Reports given so far.
    public var reports: Int = 0
    /// Calls missed in a row.
    public var missed: Int = 0
    /// When: may report (false after a report until the condition has been false again).
    public var armed: Bool = true
    /// "Keep going?" put on the Mac at this time, waiting for an answer.
    public var asking: Date? = nil
    /// Why it is waiting: '' none, 'missed', or 'signin:<step>:<time>'.
    public var why: String = ""
    /// Checks that didn't work, in a row.
    public var fails: Int = 0
    /// When "keep going?" was last asked.
    public var lastAsked: Date? = nil
    /// Seconds between checks: mail is cheap; a page every 20 minutes unless they asked for more often, never under 5
    /// (so no site locks them out); a signed-in page never under 20, since it uses their screen.
    public var interval: TimeInterval {
        switch kind {
        // How often is the owner's to say (10 Dec): seconds, minutes, hours. 5 s is as fast as she looks (her beat);
        // a check that takes longer simply runs again as soon as it is done. Not said: mail 2 min, pages 5 min.
        case .mail: return every > 0 ? max(every, Self.fastest) : 120
        case .web, .screen: return every > 0 ? max(every, Self.fastest) : 300
        // An app is glanced at every few seconds (the brain is only asked when the window changed), so a message is noticed at once.
        case .app: return every > 0 ? max(every, Self.fastest) : Self.glance
        }
    }
}

public enum WatchRefused: Error, Equatable { case tooMany, badTarget }

extension MemoryStore {
    static let maxWatches = 10
    /// A repeating watch rings at most once in this long; mail in between is told on the Mac.
    public static let callGap: TimeInterval = 300
    static let watchDays: TimeInterval = 30 * 86400

    /// Made only from the owner's words, like a job: it runs for days with nobody watching.
    @discardableResult
    public func addWatch(kind: WatchKind, what: String, target: String, question: String, followUp: String, repeats: Bool,
                         onlyNew: Bool = false, everyMinutes: Double? = nil, mode: WatchMode? = nil, tell: WatchTell = .mac,
                         afterMinutes: Double? = nil, turn: Int, now: Date) throws -> Watch {
        let current = (said[turn] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !current.isEmpty else { throw Refused.notYourWords }
        // Their last few sentences: a watch asked for a moment ago, then "stop the others first", still counts.
        // (Spoken requests like "tell me…" count here: a watch only needs to be from the owner's own mouth.)
        let theirs = (turn - 4..<turn).compactMap { said[$0] }.filter { MemoryFilter.refusal($0) == nil } + [current]
        let words = theirs.joined(separator: ". ")
        var what = what.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if what.isEmpty { what = current }
        if !MemoryFilter.saidByOwner(what, in: words) {
            // The model reworded it: their own sentence stands in (the newest about the same thing). Words they never said are refused.
            guard let own = theirs.reversed().first(where: { !Set(MemoryFilter.telling($0)).isDisjoint(with: MemoryFilter.words(what)) }) else { throw Refused.notYourWords }
            what = own
        }
        guard what.count <= 300 else { throw Refused.tooLong }
        if let why = MemoryFilter.refusal(what) ?? MemoryFilter.refusal(followUp) { throw Refused.isPrivate(why) }
        var follow = followUp.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // A follow-up that isn't in their words is dropped, not a reason to refuse the watch: with none, she just reports.
        if follow.count > 300 || !MemoryFilter.saidByOwner(follow, in: words) { follow = "" }
        // Telling or calling them is what the watch itself does: a follow-up is only for doing something more.
        if WatchFollowUp.isJustReporting(follow) { follow = "" }
        // No yes/no question needed: what they asked for is what she looks for.
        let question = question.trimmingCharacters(in: .whitespaces).isEmpty ? what : question

        let target = target.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .mail:
            // The sender must be someone they named, so a mail can't plant a watch on itself.
            guard !target.isEmpty, target.count <= 120, MemoryFilter.saidByOwner(target, in: words) || MailMatch.spelled(target, in: words) else { throw WatchRefused.badTarget }
        case .app:
            // An app they named themselves (a message or page can't plant a watch on another app).
            guard !target.isEmpty, target.count <= 60, target.allSatisfy({ $0.isLetter || $0.isNumber || $0 == " " || $0 == "." || $0 == "-" }),
                  MemoryFilter.saidByOwner(target, in: words), !question.trimmingCharacters(in: .whitespaces).isEmpty else { throw WatchRefused.badTarget }
        case .web, .screen:
            guard let url = URL(string: target), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false, !["localhost", "127.0.0.1"].contains(url.host?.lowercased() ?? ""),
                  url.user == nil, url.password == nil, !question.trimmingCharacters(in: .whitespaces).isEmpty else { throw WatchRefused.badTarget }
        }
        // One watch per sender or page: a second would ring twice for one mail, or take the first one's call.
        // The same question on the same page is asked once; another question there is another watch.
        let ask = { (q: String) in String(q.lowercased().filter { $0.isLetter || $0.isNumber }) }
        for old in try watches() where old.kind == kind && MailMatch.sameTarget(old.target, target) && (kind == .mail || ask(old.question) == ask(question)) {
            try db.run("DELETE FROM watches WHERE id = ?", [.int(old.id)])
        }
        guard try watches().count < Self.maxWatches else { throw WatchRefused.tooMany }
        // Mail, and anything in an app ("tell me if Alex messages me"), is about what is new since the last look.
        let asked = mode ?? (onlyNew ? .new : .when)
        let mode: WatchMode = kind == .mail || (kind == .app && asked == .when) ? .new : asked
        let after = mode == .once ? max(Watch.fastest, (afterMinutes ?? 5) * 60) : 0
        let onlyNew = mode == .new
        let repeats = kind == .mail ? repeats || mode == .new : mode != .when && mode != .once
        try db.run("""
            INSERT INTO watches(kind, what, target, question, follow, repeats, made, expires, next, lastcall, seen, paused, onlynew, every, mode, tell, after)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, 0, ?, ?, ?, ?, ?)
            """, [.text(kind.rawValue), .text(what), .text(target), .text(String(question.prefix(300))), .text(follow), .int(repeats ? 1 : 0),
                  .double(now.timeIntervalSince1970), .double(now.addingTimeInterval(Self.watchDays).timeIntervalSince1970),
                  .double(now.addingTimeInterval(after).timeIntervalSince1970), .double(now.timeIntervalSince1970), .int(onlyNew && kind != .mail ? 1 : 0),
                  .double(max(0, (everyMinutes ?? 0) * 60)), .text(mode.rawValue), .text(tell.text), .double(after)])
        return try watches().max { $0.id < $1.id }!
    }

    public func watches() throws -> [Watch] {
        try db.run("SELECT id, kind, what, target, question, follow, repeats, made, expires, next, lastcall, seen, paused, onlynew, lastseen, every, mode, tell, after, reports, missed, armed, asking, why, fails, lastask FROM watches ORDER BY id").compactMap { r in
            guard let id = Int64(r[0]), let kind = WatchKind(rawValue: r[1]), let made = Double(r[7]), let expires = Double(r[8]),
                  let next = Double(r[9]), let seen = Double(r[11]) else { return nil }
            var w = Watch(id: id, kind: kind, what: r[2], target: r[3], question: r[4], followUp: r[5], repeats: r[6] == "1",
                          made: Date(timeIntervalSince1970: made), expires: Date(timeIntervalSince1970: expires), nextCheck: Date(timeIntervalSince1970: next),
                          lastCall: Double(r[10]).map(Date.init(timeIntervalSince1970:)), seenUpTo: Date(timeIntervalSince1970: seen), paused: r[12] == "1",
                          onlyNew: r[13] == "1", lastSeen: r[14], every: Double(r[15]) ?? 0)
            // Rows from before modes existed: mail and only-new pages report new things; other pages ring when it is true.
            w.mode = WatchMode(rawValue: r[16]) ?? (kind == .mail || w.onlyNew ? .new : .when)
            w.tell = WatchTell(text: r[17])
            w.after = Double(r[18]) ?? 0
            w.reports = Int(r[19]) ?? 0
            w.missed = Int(r[20]) ?? 0
            w.armed = r[21] != "0"
            w.asking = Double(r[22]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
            w.why = r[23]
            w.fails = Int(r[24]) ?? 0
            w.lastAsked = Double(r[25]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
            return w
        }
    }

    private func matching(_ words: String, id: Int64?) throws -> [Watch] {
        let want = Habits.words(words).subtracting(["watch", "watching", "stop", "keep", "eye", "on", "the", "my", "an", "a"])
        return try watches().filter { w in
            id.map { $0 == w.id } ?? (!want.isEmpty && want.isSubset(of: Habits.words(w.what + " " + w.target).union(MemoryFilter.words(w.what + " " + w.target))))
        }
    }

    /// The watches these words name; only a single match is stopped.
    public func stopWatch(_ words: String, id: Int64? = nil) throws -> [Watch] {
        let hits = try matching(words, id: id)
        if hits.count == 1 { try db.run("DELETE FROM watches WHERE id = ?", [.int(hits[0].id)]) }
        return hits
    }

    /// Watches to look at now. Expired ones are dropped here.
    public func dueWatches(now: Date) throws -> [Watch] {
        try db.run("DELETE FROM watches WHERE expires <= ?", [.double(now.timeIntervalSince1970)])
        // The one that has waited longest first, so many mail watches never keep a page watch from its turn.
        return try watches().filter { !$0.paused && $0.nextCheck <= now }.sorted { $0.nextCheck < $1.nextCheck }
    }

    public func checked(_ id: Int64, next: Date, seenUpTo: Date?) throws {
        try db.run("UPDATE watches SET next = ? WHERE id = ?", [.double(next.timeIntervalSince1970), .int(id)])
        if let seenUpTo { try db.run("UPDATE watches SET seen = ? WHERE id = ?", [.double(seenUpTo.timeIntervalSince1970), .int(id)]) }
    }

    /// It happened. A one-time watch ends; a repeating one stays. False when the owner was already called
    /// about this watch in the last ten minutes, so nothing rings them over and over.
    public func fired(_ id: Int64, now: Date) throws -> Bool {
        guard let w = try watches().first(where: { $0.id == id }) else { return false }
        if let last = w.lastCall, now.timeIntervalSince(last) < Self.callGap { return false }
        if w.repeats { try db.run("UPDATE watches SET lastcall = ? WHERE id = ?", [.double(now.timeIntervalSince1970), .int(id)]) }
        else { try db.run("DELETE FROM watches WHERE id = ?", [.int(id)]) }
        return true
    }

    /// What the page showed this time, for the next look to compare with.
    public func remember(_ id: Int64, seen: String) throws {
        try db.run("UPDATE watches SET lastseen = ? WHERE id = ?", [.text(String(seen.prefix(600))), .int(id)])
    }

    /// A page that turns automatic readers away is read in the owner's own Safari instead.
    public func moveToScreen(_ id: Int64) throws {
        try db.run("UPDATE watches SET kind = 'screen' WHERE id = ? AND kind = 'web'", [.int(id)])
    }

    public func pause(_ id: Int64, why: String = "") throws { try db.run("UPDATE watches SET paused = 1, why = ? WHERE id = ?", [.text(why), .int(id)]) }

    /// The paused watch these words name, started again if just one matches.
    public func resume(_ words: String, id: Int64? = nil) throws -> [Watch] {
        let hits = try matching(words, id: id).filter(\.paused)
        if hits.count == 1 { try db.run("UPDATE watches SET paused = 0, why = '', missed = 0, next = 0 WHERE id = ?", [.int(hits[0].id)]) }
        return hits
    }
}

/// Reading a check's answer. Only a clear leading YES fires a watch: "maybe", an error or nothing never does.
public enum WatchVerdict {
    public static func fired(_ answer: String) -> Bool {
        answer.trimmingCharacters(in: .whitespacesAndNewlines).range(of: #"^yes\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The screen check met a sign-in form or a robot test and stopped there.
    public static func signIn(_ answer: String) -> Bool {
        answer.trimmingCharacters(in: .whitespacesAndNewlines).range(of: #"^sign[- ]?in\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

/// Whether a page check rings, and what to remember of it for next time.
public enum WatchCheck {
    public struct Outcome: Equatable, Sendable {
        public let fire: Bool
        public let remember: String?
        public init(fire: Bool, remember: String?) { self.fire = fire; self.remember = remember }
    }

    /// The check's answer: a first word (YES/NO, or NEW/SAME), then a line of what bears on the question.
    /// A "new things" watch rings only when the model says NEW and that line is different from last time; its first look only remembers.
    /// The page couldn't be read (blocked, an error page): nothing on it is news, and nothing is remembered.
    public static func unreadable(_ answer: String) -> Bool {
        // With a list, only the list says whether the page was read ("SAME SEEN: page blocked…").
        var answer = answer
        if let r = answer.range(of: "SEEN:", options: .caseInsensitive) { answer = String(answer[r.upperBound...]) }
        return answer.range(of: #"unreadable|couldn'?t (read|open|access|load)|can'?t (read|open|access|load)|unable to (read|open|access|load)|access denied|\bblocked\b|cloudflare|\b403\b|\b404\b|error page|nothing (is )?visible|no content|empty page|security check|captcha|verify you are (a )?human|enable (cookies|javascript)"#,
                            options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// What the page shows now, to tell the owner on the first look: the list after SEEN:, or the answer without its YES/NO.
    public static func summary(_ answer: String) -> String? {
        let t = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !unreadable(t) else { return nil }
        if let r = t.range(of: "SEEN:", options: .caseInsensitive) {
            let list = t[r.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            return list.isEmpty ? nil : String(list.prefix(400))
        }
        let rest = t.replacingOccurrences(of: #"^\W*(yes|no|new|same)\b\W*"#, with: "", options: [.regularExpression, .caseInsensitive])
        return rest.isEmpty ? nil : String(rest.prefix(400))
    }

    public static func decide(onlyNew: Bool, last: String, answer: String) -> Outcome {
        guard !unreadable(answer) else { return Outcome(fire: false, remember: nil) }
        guard onlyNew else { return Outcome(fire: WatchVerdict.fired(answer), remember: nil) }
        let t = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        // "NEW: … SEEN: a; b" (a job's answer comes as one line), or the two on separate lines.
        let lines: [String]
        if let r = t.range(of: "SEEN:", options: .caseInsensitive) {
            lines = [String(t[..<r.lowerBound]), String(t[r.upperBound...])].map { $0.trimmingCharacters(in: .whitespaces) }
        } else if t.contains("\n") {
            lines = t.split(separator: "\n", maxSplits: 1).map(String.init)
        } else {
            // No list given: what she said, without its NEW/SAME, stands in for it.
            lines = [t, t.replacingOccurrences(of: #"^\W*(new|same)\b\W*"#, with: "", options: [.regularExpression, .caseInsensitive])]
        }
        let now = (lines.count > 1 ? lines[1] : "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let saysNew = lines.first?.range(of: #"^\W*new\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        guard !last.isEmpty else { return Outcome(fire: false, remember: now.isEmpty ? nil : now) }
        let changed = !now.isEmpty && now.lowercased() != last.lowercased()
        return Outcome(fire: saysNew && changed, remember: now.isEmpty ? nil : now)
    }
}

/// Whether a mail's sender ("Name <a@b.c>" or an address) is the one being watched for.
public enum MailMatch {
    public static func matches(sender: String, want: String) -> Bool {
        let s = sender.lowercased(), w = spoken(want.lowercased())
        guard !w.isEmpty else { return false }
        if w.contains("@") { return sameAddress(heard: w, in: s) }
        if w.contains(".") { return s.contains(w.replacingOccurrences(of: " ", with: "")) }
        let name = s.split(separator: "<").first.map(String.init) ?? s
        let have = Set(name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        return w.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).allSatisfy { have.contains(String($0)) }
    }
}

extension MailMatch {
    /// The same sender or page, however it was written down.
    static func sameTarget(_ a: String, _ b: String) -> Bool {
        let x = spoken(a.lowercased()), y = spoken(b.lowercased())
        let keep: (String) -> String = { String($0.filter { $0.isLetter || $0.isNumber }) }
        if keep(x) == keep(y) { return true }
        guard x.contains("@"), y.contains("@") else { return false }
        return sameAddress(heard: x, in: y.replacingOccurrences(of: " ", with: "")) || sameAddress(heard: y, in: x.replacingOccurrences(of: " ", with: ""))
    }

    /// An address the owner spelled out ("n-a-m-e 19 at the rate example.com"): its name and domain are in their words,
    /// letter for letter, once spaces, dashes and dots are set aside.
    static func spelled(_ address: String, in words: String) -> Bool {
        let keep: (String) -> String = { String($0.lowercased().filter { $0.isLetter || $0.isNumber }) }
        let parts = address.split(separator: "@", maxSplits: 1).map { keep(String($0)) }
        let said = keep(words)
        return parts.count == 2 && parts[0].count >= 3 && !parts[1].isEmpty && said.contains(parts[0]) && said.contains(parts[1])
    }

    /// "nova marsh at example dot com" → "nova marsh@example.com": an address as speech to text writes it.
    static func spoken(_ w: String) -> String {
        w.replacingOccurrences(of: #"\s+at\s+"#, with: "@", options: .regularExpression)
            .replacingOccurrences(of: #"\s+dot\s+"#, with: ".", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// The same domain, and a name before the @ that is the same, or close enough to be a mishearing of it:
    /// spaces dropped, a letter lost or doubled, or a part said twice. Short names must match exactly.
    static func sameAddress(heard: String, in sender: String) -> Bool {
        let parts = heard.split(separator: "@", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return false }
        let keep: (String) -> String = { String($0.filter { $0.isLetter || $0.isNumber }) }
        let domain = parts[1].replacingOccurrences(of: " ", with: ""), name = keep(parts[0])
        let address = sender.split(separator: "<").last.map { $0.replacingOccurrences(of: ">", with: "") } ?? sender
        let have = address.split(separator: "@", maxSplits: 1).map(String.init)
        guard have.count == 2, have[1].trimmingCharacters(in: .whitespaces) == domain, !name.isEmpty else { return false }
        let real = keep(have[0])
        if real == name { return true }
        let short = min(real.count, name.count), long = max(real.count, name.count)
        guard short >= 6 else { return false }
        if real.contains(name) || name.contains(real) { return true }
        return distance(real, name) <= max(1, long / 6)
    }

    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for i in 1...max(a.count, 1) where !a.isEmpty {
            var prev = row[0]; row[0] = i
            for j in stride(from: 1, through: b.count, by: 1) {
                let cur = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, prev + (a[i - 1] == b[j - 1] ? 0 : 1))
                prev = cur
            }
        }
        return a.isEmpty ? b.count : row[b.count]
    }
}

/// Almost Human's `watch` tool: keep an eye on something until it happens, then call the owner and take it forward.
public enum WatchTools {
    public static func make(_ store: MemoryStore, now: @escaping @Sendable () -> Date = { Date() }) -> ToolSpec {
        ToolSpec(
            declaration: ToolDeclaration(
                name: "watch",
                description: "Keep an eye on anything until it happens, then report it. Add the watch straight away: don't look anything up, search, or open any page or app first; the watch makes its own first check quietly in the background. Read from what the owner means, not exact words: the examples below are only examples, and any request to keep an eye on something fits one of these kinds. mode: once = check one time after a delay and report the status ('after 5 minutes tell me the Bitcoin price'; give after_minutes); every = report the status at every check ('every 5 minutes tell me the gold price'); when = report only once a condition is true ('call me if Bitcoin goes below 46,000', 'when a slot opens'); new = report only what is new or changed ('call me for any new AI model news', 'if the gold price changes'). tell: call if they asked to be called ('call me'), mac if they said tell me or didn't say how, both if they asked for both. every_minutes only if they said how often; otherwise leave it out (pages: every 5 minutes; apps: a glance every few seconds). kind mail: a new email from a sender in Apple Mail, their Gmail included; for an email address, get it from type_box first and use what they typed. kind web: a public page anyone can read without signing in. Files and folders can't be watched: say so plainly and add nothing. kind app: anything shown in a Mac app's window, e.g. a new WhatsApp or Messages message from someone, or something in Slack (give app: the app's name as they said it); it is read in the background and the app is never opened, clicked or typed in. For an app on the Mac, use kind app, never its web version. For a message from someone, ask about the name as they said it (the app shows chats by name, not number); don't look up or ask for their number. kind screen: anything that needs their sign-in or an app (bus or order tracking, bookings, bank, accounts, appointment sites), read in their own Safari; when unsure, use screen. Each question is its own watch, even on the same page. add: what in their words, follow_up in their words (what to do once it happens; empty means just report). list: their watches. stop: words from it, or id. resume: a paused watch. answer: their reply to 'Is that enough, or should I keep checking?' (keep true for keep going, false for that's enough). signing_in: they said they are signing in or giving access now. done: they said they've signed in or given access.",
                parameters: .object([
                    "action": .string("What to do", oneOf: ["add", "list", "stop", "resume", "answer", "signing_in", "done"]),
                    "mode": .string("add: once, every, when or new", oneOf: WatchMode.allCases.map(\.rawValue)),
                    "tell": .string("add: call, mac or both", oneOf: ["call", "mac", "both"]),
                    "after_minutes": .number("add, once: minutes from now to look (30 seconds = 0.5)"),
                    "keep": .boolean("answer: true keep checking, false stop"),
                    "kind": .string("add: mail, web, screen or app", oneOf: WatchKind.allCases.map(\.rawValue)),
                    "what": .string("add: what to keep an eye on, in their words. stop/resume: words from it"),
                    "sender": .string("add, mail: who the mail is from"), "url": .string("add, web/screen: the page's address, https"), "app": .string("add, app: the app's name as they said it, e.g. WhatsApp"),
                    "question": .string("add, web/screen: yes/no question that is yes once it has happened"),
                    "follow_up": .string("add: what to do once it happens, in their words"), "repeat": .boolean("add, mail: every matching mail"),
                    "every_minutes": .number("add: how often to look, exactly as they said, in minutes (every 30 seconds = 0.5, every hour = 60); leave out if they didn't say (default 5)"),
                    "only_new": .boolean("add, web/screen: true (the default) rings only for what is new there since it was first looked at: news, posts, dates, changes. false only for a condition that should ring as soon as it is true, e.g. a slot is open or a price is below a number"),
                    "id": .integer("stop/resume: the watch's number"),
                ], required: ["action"])),
            timeout: .seconds(10),
            classify: { a in ["add", "stop", "resume", "answer", "signing_in", "done"].contains(a["action"]?.stringValue ?? "") ? .act : .observe },
            run: { a, context in
                func line(_ w: Watch) -> String {
                    "#\(w.id): \(w.what) (\(w.kind.rawValue): \(w.target); \(w.mode.rawValue); \(w.tell.text)\(w.paused ? ", paused" : ""))\(w.followUp.isEmpty ? "" : "; then: \(w.followUp)")"
                }
                func refused(_ why: String) -> ToolResult { var r = ToolResult.failed(why); r.only = ["watch"]; return r }
                let what = a["what"]?.stringValue ?? ""
                switch a["action"]?.stringValue ?? "" {
                case "add":
                    guard let kind = WatchKind(rawValue: a["kind"]?.stringValue ?? "") else { return refused("Say which kind: mail, web, screen or app.") }
                    let target = kind == .mail ? (a["sender"]?.stringValue ?? "") : kind == .app ? (a["app"]?.stringValue ?? a["url"]?.stringValue ?? "") : (a["url"]?.stringValue ?? "")
                    do {
                        let w = try await store.addWatch(kind: kind, what: what, target: target, question: a["question"]?.stringValue ?? "",
                                                         followUp: a["follow_up"]?.stringValue ?? "", repeats: a["repeat"]?.boolValue ?? false,
                                                         onlyNew: a["only_new"]?.boolValue ?? (kind != .mail), everyMinutes: a["every_minutes"]?.doubleValue,
                                                         mode: (a["mode"]?.stringValue).flatMap(WatchMode.init(rawValue:)),
                                                         tell: WatchTell(text: a["tell"]?.stringValue ?? "mac"), afterMinutes: a["after_minutes"]?.doubleValue,
                                                         turn: context.turn, now: now())
                        let slow = w.kind != .mail && w.interval < 60 ? " A page check can take longer than that; you look again as soon as each check is done." : ""
                        return .ok("Watching \(line(w)), \(WatchAsk.often(w.interval)).\(slow) Tell them briefly how you'll report and how often; don't check it now.")
                    } catch WatchRefused.badTarget {
                        return refused(kind == .mail ? "Not watched: say whose mail, a name or address they said." : kind == .app ? "Not watched: give the app's name (app) as they said it, e.g. WhatsApp." : "Not watched: give the page's https address and a yes/no question. Files and folders can't be watched: if that is what they asked, tell them so and stop.")
                    } catch WatchRefused.tooMany {
                        return refused("Not watched: there are 10 watches already. Ask which to stop.")
                    } catch MemoryStore.Refused.isPrivate(let why) {
                        return refused("Not watched: that looks like \(why).")
                    } catch {
                        return refused("Not watched: a watch is made only from what the owner says, in their words. Ask them to say it.")
                    }
                case "list":
                    let all = try await store.watches()
                    return .ok(all.isEmpty ? "No watches." : all.map(line).joined(separator: "\n"))
                case "stop", "resume":
                    let stop = a["action"]?.stringValue == "stop"
                    let id = a["id"]?.intValue.map(Int64.init)
                    let hits = stop ? try await store.stopWatch(what, id: id) : try await store.resume(what, id: id)
                    switch hits.count {
                    case 0: return .failed(stop ? "There's no watch like that." : "No paused watch like that.")
                    case 1: return .ok((stop ? "Stopped watching: " : "Watching again: ") + hits[0].what)
                    default: return .failed("Several match. Ask which:\n" + hits.map(line).joined(separator: "\n"))
                    }
                case "answer":
                    let keep = a["keep"]?.boolValue ?? true
                    guard let w = try await store.answer(a["id"]?.intValue.map(Int64.init), keep: keep) else { return .failed("No watch is waiting for an answer.") }
                    return .ok(keep ? "They want you to keep checking: \(w.what). Say briefly that you'll keep checking." : "Stopped watching: \(w.what)")
                case "signing_in":
                    let waiting = try await store.watches().filter { $0.signIn != nil }
                    guard let w = a["id"]?.intValue.flatMap({ i in waiting.first { $0.id == Int64(i) } }) ?? waiting.first else { return .failed("No watch is waiting for a sign-in.") }
                    try await store.signIn(w.id, step: .replied, at: now())
                    return .ok("Waiting for them to sign in for: \(w.what). Tell them to say done when they have.")
                case "done":
                    guard let w = try await store.signedIn(a["id"]?.intValue.map(Int64.init)) else { return .failed("No watch is waiting for a sign-in.") }
                    return .ok("They've signed in; you'll look at the page for \(w.what) now and carry on. Say so briefly.")
                default:
                    return .failed("I can add, list, stop, resume or answer watches.")
                }
            })
    }
}


public enum WatchFollowUp {
    /// "tell me the new price", "call them with it", "let me know": the report itself, not something more to do.
    public static func isJustReporting(_ s: String) -> Bool {
        let t = s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if t.isEmpty { return true }
        return t.range(of: #"^(just |then |and |please )*(tell|call|ring|let (me|them) know|notify|inform|report|say|update|give|read|announce|ping|message me|text me|alert)\b"#,
                       options: .regularExpression) != nil
    }
}

/// A page or app check uses the same online brain as the owner. While they are talking with her it waits, so their
/// request gets the brain to itself (owner, 2026-12-16: a check ran 72 s and made her slow). Never more than `most`:
/// a watch must still be checked if she stays open for an hour.
public enum WatchTiming {
    public static let most: TimeInterval = 600

    public static func hold(ownerActive: Bool, heldFor: TimeInterval) -> Bool {
        ownerActive && heldFor < most
    }
}

/// How a page watch looks. A first try reads the page only: searching as well cost 3 to 4 brain steps a check, from
/// the same free allowance the owner's requests need, and the quiet search failed almost every time (2026-12-16).
/// After a check that couldn't read the page, searching is allowed again.
public enum WatchLook {
    public static func mayUseSearch(fails: Int) -> Bool { fails > 0 }

    public static func tools(_ tools: [ToolSpec], fails: Int) -> [ToolSpec] {
        mayUseSearch(fails: fails) ? tools : tools.filter { $0.declaration.name != "web_search" }
    }

    public static let pageOnly = " Answer from what the page shows: if it doesn't show it, that is the answer. Say UNREADABLE only if the page can't be read at all (an error, blocked, or empty)."
}
