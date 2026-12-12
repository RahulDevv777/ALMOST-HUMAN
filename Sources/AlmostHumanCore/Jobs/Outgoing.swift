import Foundation

/// A message the owner approved, to be sent unchanged at a time. What is stored here is what was read back.
public struct OutgoingPlan: Sendable, Equatable {
    public var channel, name, handle, subject, text, time, days: String
    public var minutes: Int?
    public var date: String?
    public init(channel: String, name: String, handle: String, subject: String, text: String, time: String, days: String, minutes: Int?, date: String?) {
        self.channel = channel; self.name = name; self.handle = handle; self.subject = subject; self.text = text
        self.time = time; self.days = days; self.minutes = minutes; self.date = date
    }

    /// "once", or the repeating days.
    public var kind: String { minutes != nil || date?.isEmpty == false || days.isEmpty ? "once" : days.lowercased() }

    public func next(after now: Date, calendar: Calendar) -> Date? {
        if let minutes { return (1...1440).contains(minutes) ? now.addingTimeInterval(Double(minutes) * 60) : nil }
        if let date, !date.isEmpty { return DateArg.parse("\(date)T\(time)", timeZone: calendar.timeZone).flatMap { $0 > now ? $0 : nil } }
        return JobTime.next(time: time, days: kind, after: now, calendar: calendar)
    }
}

public struct Outgoing: Sendable, Equatable {
    public let id: Int64
    public let channel, name, handle, subject, text, time, days: String
    public let next: Date
    public init(id: Int64, channel: String, name: String, handle: String, subject: String, text: String, time: String, days: String, next: Date) {
        self.id = id; self.channel = channel; self.name = name; self.handle = handle; self.subject = subject
        self.text = text; self.time = time; self.days = days; self.next = next
    }
}

extension MemoryStore {
    static let maxOutgoing = 5
    static let sendLateLimit: TimeInterval = 600

    /// What the owner said in this request and the two before it.
    public func ownerSaid(_ turn: Int, only: Bool = false) -> String { (only ? [turn] : [turn - 2, turn - 1, turn]).compactMap { said[$0] }.joined(separator: " ") }

    /// Saved only after the owner's yes (the tool asks first); the text must still be made of their own words.
    @discardableResult
    public func addOutgoing(_ p: OutgoingPlan, turn: Int, now: Date, calendar: Calendar) throws -> Outgoing {
        let next = try checkOutgoing(p, turn: turn, now: now, calendar: calendar)
        try db.run("INSERT INTO outgoing(channel, name, handle, subject, text, time, days, next) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                   [.text(p.channel), .text(p.name), .text(p.handle), .text(p.subject), .text(p.text), .text(p.time), .text(p.kind), .double(next.timeIntervalSince1970)])
        return try outgoing().max { $0.id < $1.id }!
    }

    /// Everything that could stop it being saved, so it can all be looked at before the owner is asked. Returns when it would first go.
    @discardableResult
    public func checkOutgoing(_ p: OutgoingPlan, turn: Int, now: Date, calendar: Calendar) throws -> Date {
        let words = MemoryFilter.words(p.text), heard = Set(MemoryFilter.words(ownerSaid(turn)))
        guard !words.isEmpty else { throw Refused.empty }
        guard p.text.count <= 500 else { throw Refused.tooLong }
        guard words.allSatisfy(heard.contains) else { throw Refused.notYourWords }
        if let why = MemoryFilter.refusal(p.text) ?? MemoryFilter.refusal(p.subject) { throw Refused.isPrivate(why) }
        guard let next = p.next(after: now, calendar: calendar) else { throw JobRefused.badTime }
        guard try outgoing().count < Self.maxOutgoing else { throw JobRefused.tooMany }
        return next
    }

    public func outgoing() throws -> [Outgoing] {
        try db.run("SELECT id, channel, name, handle, subject, text, time, days, next FROM outgoing ORDER BY next").compactMap { r in
            guard let id = Int64(r[0]), let t = Double(r[8]) else { return nil }
            return Outgoing(id: id, channel: r[1], name: r[2], handle: r[3], subject: r[4], text: r[5], time: r[6], days: r[7], next: Date(timeIntervalSince1970: t))
        }
    }

    /// The ones these words name; only a single match is cancelled.
    public func cancelOutgoing(_ words: String, id: Int64? = nil) throws -> [Outgoing] {
        let want = Set(MemoryFilter.words(words)).subtracting(["the", "message", "to", "cancel", "scheduled", "my", "whatsapp", "email"])
        let hits = try outgoing().filter { o in id.map { $0 == o.id } ?? (!want.isEmpty && want.isSubset(of: Set(MemoryFilter.words(o.name + " " + o.text)))) }
        if hits.count == 1 { try db.run("DELETE FROM outgoing WHERE id = ?", [.int(hits[0].id)]) }
        return hits
    }

    /// What is due, left where it is: a WhatsApp may still have to wait for a pause.
    public func dueOutgoing(now: Date) throws -> [(message: Outgoing, late: Bool)] {
        try outgoing().filter { $0.next <= now }.map { ($0, now.timeIntervalSince($0.next) > Self.sendLateLimit) }
    }

    /// The one message due now. It is removed (or moved to its next day) before it is handed over, so it can
    /// never go twice. `late` means it must not be sent any more.
    public func takeDueOutgoing(id: Int64? = nil, now: Date, calendar: Calendar) throws -> (message: Outgoing, late: Bool)? {
        guard let o = try outgoing().first(where: { $0.next <= now && (id == nil || $0.id == id) }) else { return nil }
        if o.days != "once", let next = JobTime.next(time: o.time, days: o.days, after: now, calendar: calendar) {
            try db.run("UPDATE outgoing SET next = ? WHERE id = ?", [.double(next.timeIntervalSince1970), .int(o.id)])
        } else {
            try db.run("DELETE FROM outgoing WHERE id = ?", [.int(o.id)])
        }
        return (o, now.timeIntervalSince(o.next) > Self.sendLateLimit)
    }
}

public enum OutgoingGuard {
    /// Tools that stay open after a timed send was refused or handled: never "send it now instead".
    public static let only = ["scheduled_message", "contacts"]

    /// Whether the owner asked for a message to go at a later time.
    public static func isTimedSend(_ words: String) -> Bool {
        if asksReminder(words) { return false }
        let (rest, timed) = JobWords.strip(words, extra: [#"\b(tomorrow|tonight|later)\b"#])
        return timed && rest.range(of: #"^(send|message|text|whatsapp|email|mail|sms|imessage)\b|\bsend\b.*\b(message|text|mail|email|whatsapp|sms)\b"#,
                                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func asksReminder(_ words: String) -> Bool {
        words.range(of: #"\bremind(ing)?\b|\breminders?\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Such a request once became a one-time reminder (BUG-33): reminders are closed to it, in code.
    /// This request asks for a timed send; or one just before did, and the reminder's title is that send.
    static func meantAsSend(_ title: String, turn: Int, store: MemoryStore) async -> Bool {
        let now = await store.ownerSaid(turn, only: true)
        if asksReminder(now) { return false }
        if isTimedSend(now) { return true }
        guard title.range(of: #"\b(send|message|text|whatsapp|email|sms)\b"#, options: [.regularExpression, .caseInsensitive]) != nil else { return false }
        for before in [turn - 2, turn - 1] where isTimedSend(await store.ownerSaid(before, only: true)) { return true }
        return false
    }

    public static func wrap(_ tools: [ToolSpec], store: MemoryStore) -> [ToolSpec] {
        tools.map { tool in
            guard tool.name == "reminders" else { return tool }
            var guarded = ToolSpec(declaration: tool.declaration, timeout: tool.timeout, classify: tool.classify, run: { a, context in
                if a["action"]?.stringValue == "add", await meantAsSend(a["title"]?.stringValue ?? "", turn: context.turn, store: store) {
                    var r = ToolResult.failed("Not a reminder: they asked for a message to be sent at a time. Use scheduled_message.")
                    r.only = only
                    return r
                }
                return try await tool.run(a, context)
            })
            guarded.unavailableReason = tool.unavailableReason
            return guarded
        }
    }
}
