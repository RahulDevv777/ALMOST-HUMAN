import CoreGraphics
import Foundation
import AlmostHumanCore

/// `scheduled_message`: a message approved now, word for word, and sent unchanged later by code.
public enum ScheduledSend {
    static func spoken(_ channel: String) -> String { ["imessage": "iMessage", "sms": "SMS", "whatsapp": "WhatsApp", "mail": "email"][channel] ?? channel }

    static func clock(_ time: String) -> String {
        let p = time.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2 else { return time }
        return "\(p[0] % 12 == 0 ? 12 : p[0] % 12):\(String(format: "%02d", p[1])) \(p[0] < 12 ? "AM" : "PM")"
    }

    static func when(_ time: String, _ kind: String, minutes: Int?, date: String?) -> String {
        if let minutes { return "once, in \(minutes) minutes" }
        if let date, !date.isEmpty { return "once, on \(date) at \(clock(time))" }
        switch kind {
        case "once": return "once, at \(clock(time))"
        case "daily": return "every day at \(clock(time))"
        case "weekdays": return "every weekday at \(clock(time))"
        default: return "every \(kind) at \(clock(time))"
        }
    }

    /// The call as an exact plan, or nil while the person isn't one exact number or address, or the time isn't clear.
    static func plan(_ a: JSONValue, region: String, now: Date, calendar: Calendar) -> OutgoingPlan? {
        guard let channel = SendTools.channel(.object(["channel": a["channel"] ?? .string(""), "to": a["recipient"] ?? .string("")])), channel != .slack,
              let raw = a["recipient"]?.stringValue?.trimmingCharacters(in: .whitespaces), let text = a["text"]?.stringValue, !text.isEmpty else { return nil }
        let handle: String
        if raw.contains("@") { handle = raw }
        else if channel != .mail, raw.filter(\.isNumber).count >= 6, raw.allSatisfy({ $0.isNumber || " +-().".contains($0) }), let full = SendTools.e164(raw, region: region) { handle = full }
        else { return nil }
        let name = a["recipient_name"]?.stringValue?.trimmingCharacters(in: .whitespaces) ?? ""
        let p = OutgoingPlan(channel: channel.rawValue, name: name.isEmpty ? handle : name, handle: handle,
                             subject: channel == .mail ? a["subject"]?.stringValue ?? "" : "", text: text,
                             time: a["time"]?.stringValue ?? "", days: a["days"]?.stringValue ?? "", minutes: a["minutes"]?.intValue, date: a["date"]?.stringValue)
        return p.next(after: now, calendar: calendar) == nil ? nil : p
    }

    static let questionStart = "Shall I schedule this "
    public static func isQuestion(_ q: String) -> Bool { q.hasPrefix(questionStart) }

    /// The card shows the number as it is; aloud it is read digit by digit in short groups, so a wrong digit can be heard.
    public static func aloud(_ q: String) -> String {
        var lines = q.components(separatedBy: "\n")
        guard var first = lines.first else { return q }
        func digits(_ s: Substring) -> String {
            var rest = Array(s.filter(\.isNumber)), groups: [String] = []
            while !rest.isEmpty { groups.insert(rest.suffix(5).map(String.init).joined(separator: " "), at: 0); rest.removeLast(min(5, rest.count)) }
            return (s.contains("+") ? "plus " : "") + groups.joined(separator: ", ")
        }
        if let m = first.firstMatch(of: /\ \(\+?\d{6,}\)/) { first.replaceSubrange(m.range, with: ", number \(digits(m.output))") }
        else if let m = first.firstMatch(of: /\+?\d{6,}/) { first.replaceSubrange(m.range, with: "the number \(digits(m.output))") }
        lines[0] = first
        return lines.joined(separator: "\n")
    }

    /// The spoken answer to that question: asked once more if unclear, then a short wait for the card, then no.
    /// Nil when it was answered some other way meanwhile.
    @MainActor
    public static func answer(_ q: String, wait: Duration = .seconds(30), ask: (String) async -> Bool?) async -> Bool? {
        if let yes = await ask(aloud(q)) { return yes }
        if Task.isCancelled { return nil }
        if let yes = await ask("Sorry, I missed that. Shall I schedule it? A yes or a no is plenty.") { return yes }
        try? await Task.sleep(for: wait)
        return Task.isCancelled ? nil : false
    }

    static func question(_ p: OutgoingPlan) -> String {
        let who = p.name == p.handle ? p.handle : "\(p.name) (\(p.handle))"
        return "\(questionStart)\(spoken(p.channel)) message to \(SendTools.shown(who)), \(when(p.time, p.kind, minutes: p.minutes, date: p.date))"
            + (p.subject.isEmpty ? "" : ", subject \"\(SendTools.shown(p.subject))\"") + ":\n\"\(SendTools.shown(p.text))\"\nYes or no?"
    }

    static func held(_ r: ToolResult) -> ToolResult { var r = r; r.only = OutgoingGuard.only; return r }

    private static func refusal(_ error: Error) -> ToolResult {
        switch error {
        case MemoryStore.Refused.notYourWords: held(.failed("Not scheduled: the message must be in the owner's own words. Ask them to say it."))
        case MemoryStore.Refused.isPrivate(let why): held(.failed("Not scheduled: that looks like \(why), and I don't keep those."))
        case MemoryStore.JobRefused.tooMany: held(.failed("Not scheduled: there are 5 already. Ask which to cancel."))
        default: held(.failed("Not scheduled: check the message and the time."))
        }
    }

    /// Why this exact plan can't be saved, or nil. Looked at before the question and again when saving.
    static func problem(_ p: OutgoingPlan, turn: Int, store: MemoryStore, contacts: ContactBook, region: String, now: Date, calendar: Calendar) async -> ToolResult? {
        // The name read back must really belong to that number: a saved name must own it; someone not in
        // Contacts needs the number or address from the owner's own mouth.
        // A number with no name at all must have been said too.
        let found = p.name == p.handle ? [] : (try? await contacts.find(p.name)) ?? []
        let owns = found.contains { c in c.emails.contains(p.handle) || c.phones.contains { SendTools.e164($0, region: region) == p.handle } }
        if !owns {
            let saved = found.contains { $0.name.compare(p.name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
            let said = saved ? false : saidByOwner(p.handle, await store.ownerSaid(turn))
            guard said else { return held(.failed("Not scheduled: that number or address isn't saved under that name, and they didn't say it. Look the name up, or ask them to say it.")) }
        }
        do { try await store.checkOutgoing(p, turn: turn, now: now, calendar: calendar) } catch { return refusal(error) }
        return nil
    }

    public static func make(_ store: MemoryStore, contacts: ContactBook, region: String = Locale.current.region?.identifier ?? "",
                            now: @escaping @Sendable () -> Date = { Date() }, calendar: Calendar = .current) -> ToolSpec {
        var tool = ToolSpec(
            declaration: ToolDeclaration(
                name: "scheduled_message",
                description: "A message to be SENT at a later time (\"every day at 6 send … hi\", \"in 10 minutes message …\"). Never use reminders, schedule or send_message for that. add: recipient = the exact phone number or email address (give a name first and you are told the number), recipient_name, channel imessage, sms, whatsapp or mail, text = their exact words; time as 18:00 with days (once, daily, weekdays, weekends, or mon,wed), or minutes from now, or date 2026-12-05. The owner is asked yes or no. list; cancel: words from the name or text, or id.",
                parameters: .object([
                    "action": .string("What to do", oneOf: ["add", "list", "cancel"]),
                    "recipient": .string("add: exact number or address, or a name to look up"), "recipient_name": .string("add: the person's name in Contacts"),
                    "channel": .string("imessage, sms, whatsapp or mail", oneOf: ["imessage", "sms", "whatsapp", "mail"]),
                    "text": .string("add: the exact message. cancel: words from it or the name"), "subject": .string("mail: the subject"),
                    "time": .string("24-hour, e.g. 18:00"), "days": .string("once, daily, weekdays, weekends or mon,wed"),
                    "minutes": .integer("once, this many minutes from now"), "date": .string("one day, 2026-12-05"), "id": .integer("cancel: its number"),
                ], required: ["action"])),
            timeout: .seconds(20),
            classify: { a in
                switch a["action"]?.stringValue ?? "" {
                case "add": plan(a, region: region, now: now(), calendar: calendar).map { .outward(.scheduledSend, summary: question($0)) } ?? .act
                case "cancel": .act
                default: .observe
                }
            },
            run: { a, context in
                func line(_ o: Outgoing) -> String { "#\(o.id): \(spoken(o.channel)) to \(o.name), \(when(o.time, o.days, minutes: nil, date: nil)), next \(DateArg.show(o.next, timeZone: calendar.timeZone)): \"\(o.text)\"" }
                switch a["action"]?.stringValue ?? "" {
                case "list":
                    let all = try await store.outgoing()
                    return .ok(all.isEmpty ? "No scheduled messages." : all.map(line).joined(separator: "\n"))
                case "cancel":
                    let hits = try await store.cancelOutgoing(a["text"]?.stringValue ?? a["recipient_name"]?.stringValue ?? "", id: a["id"]?.intValue.map(Int64.init))
                    switch hits.count {
                    case 0: return .failed("There's no scheduled message like that.")
                    case 1: return .ok("Cancelled the message to \(hits[0].name).")
                    default: return .failed("Nothing cancelled: several match. Ask which:\n" + hits.map(line).joined(separator: "\n"))
                    }
                case "add": break
                default: return held(.failed("I can add, list or cancel scheduled messages."))
                }
                // Without an exact plan nothing was asked, so nothing may be saved.
                guard let p = plan(a, region: region, now: now(), calendar: calendar) else {
                    let to = a["recipient"]?.stringValue ?? ""
                    guard !to.isEmpty, !to.contains("@"), to.filter(\.isNumber).count < 6 else {
                        return held(.failed("Not scheduled: give a full number or address (not Slack), the exact text, and a time still to come."))
                    }
                    let channel = SendTools.channel(.object(["channel": a["channel"] ?? .string("")])) ?? .imessage
                    switch await SendTools.recipient(to, channel: channel, contacts: contacts) {
                    case .failure(let e): return held(.failed((e.errorDescription ?? "I couldn't work out who that is.").replacingOccurrences(of: "Nothing sent", with: "Not scheduled")))
                    case .success(let r):
                        let handle = r.handle.contains("@") ? r.handle : SendTools.e164(r.handle, region: region) ?? r.handle
                        // Not a failure, so the number never lands in the log.
                        return held(.ok("Not scheduled yet. \(r.name) is \(handle). Call scheduled_message add again with recipient \(handle) and recipient_name \(r.name)."))
                    }
                }
                if let no = await problem(p, turn: context.turn, store: store, contacts: contacts, region: region, now: now(), calendar: calendar) { return no }
                do {
                    let o = try await store.addOutgoing(p, turn: context.turn, now: now(), calendar: calendar)
                    return held(.ok("Scheduled \(line(o)). Don't send it now."))
                } catch { return refusal(error) }
            })
        tool.precheck = { a, context in
            guard a["action"]?.stringValue == "add", let p = plan(a, region: region, now: now(), calendar: calendar) else { return nil }
            return await problem(p, turn: context.turn, store: store, contacts: contacts, region: region, now: now(), calendar: calendar)
        }
        return tool
    }

    static func saidByOwner(_ handle: String, _ said: String) -> Bool {
        if handle.contains("@") { return MemoryFilter.saidByOwner(handle, in: said) }
        let digits = handle.filter(\.isNumber)
        return digits.count >= 6 && said.filter(\.isNumber).contains(digits.suffix(9))
    }

    static let pause: Double = 5
    public static let heads = "Sending your WhatsApp now. Hands off for about ten seconds, please."
    static let quiet: TimeInterval = 60

    /// What to say before sending, or nil to wait: after a warning that a key cut short, not again for a minute.
    public static func warning(lastSaid: Date?, now: Date) -> String? {
        guard let lastSaid else { return heads }
        return now.timeIntervalSince(lastSaid) < quiet ? nil : "Sending now."
    }

    /// Whether it can be dealt with now. Only a WhatsApp still in time waits; a late one is given up on at once.
    public static func ready(_ o: Outgoing, late: Bool, screen: () -> String?) -> Bool { late || o.channel != "whatsapp" || screen() == nil }

    static func busy(locked: Bool, idle: Double) -> String? {
        if locked { return "the screen was locked" }
        return idle < pause ? "you were using the keyboard or mouse" : nil
    }

    /// Why WhatsApp can't be driven just now, or nil. Typing into it while the owner types could go anywhere.
    public static func screenBusy() -> String? {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let idle = [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel].map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
        return busy(locked: (session?["CGSSessionScreenIsLocked"] as? Bool) == true, idle: idle)
    }

    /// Sends exactly what was approved, once, through `send_message`'s own code. No model takes part.
    public static func deliver(_ o: Outgoing, late: Bool, send: ToolSpec, screen: () -> String?) async -> (sent: Bool, say: String) {
        let what = "your \(spoken(o.channel)) message to \(o.name)"
        if late {
            let why = o.channel == "whatsapp" ? "I couldn't get a free moment within ten minutes of its time" : "its time had passed by more than ten minutes"
            return (false, "I didn't send \(what): \(why).")
        }
        if o.channel == "whatsapp", let busy = screen() { return (false, "I didn't send \(what), because \(busy).") }
        var a: [String: JSONValue] = ["to": .string(o.handle), "text": .string(o.text), "channel": .string(o.channel)]
        if !o.subject.isEmpty { a["subject"] = .string(o.subject) }
        do {
            let r = try await send.run(.object(a), ToolContext(turn: 0, callID: "scheduled-\(o.id)"))
            switch r.status {
            case .ok: return (true, "I sent \(what).")
            case .unverified: return (true, "I sent \(what), but couldn't confirm it. Please check.")
            case .failed: return (false, "I didn't send \(what). \(r.text)")
            }
        } catch { return (false, "I'm not sure \(what) went: \(error.localizedDescription) Please check. I won't try again.") }
    }
}
