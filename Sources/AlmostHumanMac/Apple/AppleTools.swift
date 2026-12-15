import Foundation
import AlmostHumanCore

/// `calendar`, `reminders` and `contacts`. Dates are parsed in code (`DateArg`); existing events are
/// never edited or deleted. Deleting a reminder asks first.
public enum AppleTools {
    public static func make(calendar: CalendarStore, contacts: ContactBook, timeZone: TimeZone = .current,
                            now: @escaping @Sendable () -> Date = { Date() }) -> [ToolSpec] {
        @Sendable func date(_ v: JSONValue?) -> Date? { v?.stringValue.flatMap { DateArg.parse($0, timeZone: timeZone) } }
        @Sendable func show(_ d: Date, allDay: Bool = false) -> String { DateArg.show(d, timeZone: timeZone, allDay: allDay) }

        let cal = ToolSpec(
            declaration: ToolDeclaration(
                name: "calendar",
                description: "The owner's calendar. list: events between from and to. add: a new event (end defaults to an hour after start). Dates as 2026-12-03T15:00; work out 'tomorrow' etc. from the current time in <state>.",
                parameters: .object([
                    "action": .string("list or add", oneOf: ["list", "add"]),
                    "from": .string("list: start, e.g. 2026-12-03"), "to": .string("list: end, e.g. 2026-12-04"),
                    "title": .string("add: what it is"), "start": .string("add: e.g. 2026-12-03T15:00"), "end": .string("add: optional end"),
                    "all_day": .boolean("add: a whole-day event"), "location": .string("add: optional place"), "notes": .string("add: optional notes"),
                ], required: ["action"])),
            classify: { a in a["action"]?.stringValue == "add" ? .act : .observe },
            run: { a, _ in
                switch a["action"]?.stringValue {
                case "add":
                    guard let title = a["title"]?.stringValue, !title.isEmpty else { return .failed("What's the event called?") }
                    guard let start = date(a["start"]) else { return .failed("I need the start. \(DateArg.hint)") }
                    let allDay = a["all_day"]?.boolValue == true
                    var end = start.addingTimeInterval(allDay ? 86_400 : 3_600)
                    if let e = a["end"], !(e.stringValue ?? "").isEmpty { guard let d = date(e), d > start else { return .failed("The end must be after the start. \(DateArg.hint)") }; end = d }
                    // Already on the calendar at that time: not added twice (it may be a repeat of an earlier ask).
                    if let twin = try? await calendar.events(from: start.addingTimeInterval(-60), to: start.addingTimeInterval(60))
                        .first(where: { abs($0.start.timeIntervalSince(start)) < 60 && SameThing.same($0.title, title, timed: true) }) {
                        return .ok("Already on the calendar, so not added again: \"\(twin.title)\", \(show(twin.start, allDay: twin.allDay)).")
                    }
                    _ = try await calendar.addEvent(NewEvent(title: title, start: start, end: end, location: a["location"]?.stringValue,
                                                            notes: a["notes"]?.stringValue, allDay: allDay))
                    return .ok("Added \"\(title)\": " + (allDay ? show(start, allDay: true) + ", all day." : "\(show(start)) until \(show(end))."))
                default:
                    // A date-only end means the whole of that day ("from 6 Dec to 6 Dec" is all of 6 Dec).
                    // A date-only end on (or before) the start day means the whole of the start day (review I7).
                    let toRaw = a["to"]?.stringValue ?? ""
                    let from0 = date(a["from"] ?? .string(""))
                    var cal = Calendar(identifier: .gregorian); cal.timeZone = timeZone
                    let toDate = date(.string(toRaw)).map { t -> Date in
                        guard !(toRaw.contains("T") || toRaw.contains(" ")), let f = from0, t <= f else { return t }
                        return cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: f)) ?? t
                    }
                    guard let from = from0, let to = toDate, to > from else {
                        return .failed("Give from and to. \(DateArg.hint)")
                    }
                    let list = try await calendar.events(from: from, to: to).sorted { $0.start < $1.start }
                    if list.isEmpty { return .ok("Nothing on the calendar then.") }
                    return .ok(list.prefix(50).map { e in
                        "\(e.allDay ? show(e.start, allDay: true) + " (all day)" : show(e.start) + "–" + DateArg.show(e.end, timeZone: timeZone).suffix(5)): \(e.title)"
                            + (e.location.map { " @ \($0)" } ?? "") + " [\(e.calendar)]"
                    }.joined(separator: "\n"))
                }
            })

        let rem = ToolSpec(
            declaration: ToolDeclaration(
                name: "reminders",
                description: "The owner's Reminders and lists (shopping, to-do and so on). list: open reminders with ids; give list for one list, today for what is due today or overdue. add: one item per call, optional list (made if new) and due time (alerts then). complete: tick one off. snooze: move one later, by minutes from now or to a new due. move: put one on another list (give title and the list it goes to); never delete and add again to move. delete: remove one for good (asks the owner; give its exact title, and the id if several share it). complete and snooze take an id, or title words when only one matches. Not for the daily reminder about pending notes: that is notebook, action evening, alone. Something to be DONE at a time (a briefing, a check) is schedule, and a message to be SENT at a time is scheduled_message, not a reminder.",
                parameters: .object([
                    "action": .string("What to do", oneOf: ["list", "add", "complete", "snooze", "move", "delete"]),
                    "title": .string("add: the thing to do or be reminded of (a fact about the owner, like their name or what they like, is not a reminder: that goes to memory). complete, snooze, delete: which one"),
                    "list": .string("The list's name, e.g. Shopping"), "today": .boolean("list: only due today or overdue"),
                    "due": .string("add, snooze: e.g. 2026-12-02T18:00"), "minutes": .number("snooze: this many minutes from now"),
                    "notes": .string("add: optional"), "id": .string("The reminder's id from list"),
                ], required: ["action"])),
            classify: { a in
                switch a["action"]?.stringValue {
                case "list": return .observe
                case "delete":
                    guard let t = a["title"]?.stringValue, !t.isEmpty else { return .blocked("Say which reminder by its title.") }
                    return .outward(.delete, summary: "Shall I delete your reminder \"\(t)\"? Once it's gone, it's gone.")
                default: return .act
                }
            },
            run: { a, _ in
                let title = (a["title"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let id = a["id"]?.stringValue ?? ""
                let wanted = Reminders.listName(a["list"]?.stringValue ?? "")
                var due: Date?
                if let d = a["due"], !(d.stringValue ?? "").isEmpty { guard let p = date(d) else { return .failed(DateArg.hint) }; due = p }
                /// The list as the owner's Reminders spells it, if they have it.
                func existing() async throws -> (String?, [String]) {
                    let all = try await calendar.reminderLists()
                    return (all.first { Reminders.listName($0).caseInsensitiveCompare(wanted) == .orderedSame }, all)
                }
                func line(_ r: ReminderInfo) -> String { "- \(r.title)" + (r.due.map { " (due \(show($0)))" } ?? "") + " [\(r.list)] id:\(r.id)" }

                switch a["action"]?.stringValue {
                case "add":
                    guard !title.isEmpty else { return .failed("What should the reminder say?") }
                    // BUG-26: held in code, so one request can't ring twice.
                    // Something the owner says about themselves ("my name is…", "I'm allergic to…") is remembered, not a to-do.
                    if due == nil, Reminders.isFactAboutOwner(title) {
                        return .failed("No reminder made: \"\(title)\" is something about the owner, not a thing to do. Keep it with memory (remember) instead, and tell them you'll remember it.")
                    }
                    if Reminders.isAboutPendingNotes(title) {
                        return .failed("No Apple reminder made: a reminder about pending notes is Almost Human's own notebook evening setting. If they asked for something else, give that as the title.")
                    }
                    var list: String?
                    if !wanted.isEmpty { list = try await existing().0 ?? wanted.prefix(1).uppercased() + wanted.dropFirst() }
                    // Already there, open, for the same time (or both without one) on the same list: not added twice.
                    if let open = try? await calendar.reminders(includeDone: false),
                       let twin = open.first(where: { r in
                           let sameTime = (r.due == nil && due == nil) || (r.due != nil && due != nil && abs(r.due!.timeIntervalSince(due!)) < 60)
                           let sameList = list == nil || Reminders.listName(r.list).caseInsensitiveCompare(Reminders.listName(list!)) == .orderedSame
                           return sameTime && sameList && SameThing.same(r.title, title, timed: due != nil)
                       }) {
                        return .ok("Already there, so not added again: \"\(twin.title)\"" + (twin.due.map { ", \(show($0))." } ?? "."))
                    }
                    _ = try await calendar.addReminder(title: title, due: due, notes: a["notes"]?.stringValue, list: list)
                    return .ok("Added \"\(title)\"" + (list.map { " to the \($0) list" } ?? " to Reminders") + (due.map { ", \(show($0))." } ?? "."))
                case "complete", "snooze", "move", "delete":
                    let open = try await calendar.reminders(includeDone: false)
                    // For a move, `list` is where it goes, not where it is.
                    let hits = Reminders.matches(open, id: id, title: title, list: a["action"]?.stringValue == "move" ? "" : wanted)
                    // An id given for ticking off goes straight to Reminders, which knows if it exists.
                    if hits.isEmpty, !id.isEmpty, a["action"]?.stringValue == "complete" {
                        try await calendar.completeReminder(id: id)
                        return .ok("Marked done.")
                    }
                    guard let r = hits.first else { return .failed("I can't find that reminder among the open ones.") }
                    if hits.count > 1 { return .failed("Nothing changed: several match. Ask which:\n" + hits.prefix(8).map(line).joined(separator: "\n")) }
                    switch a["action"]?.stringValue {
                    case "complete":
                        try await calendar.completeReminder(id: r.id)
                        return .ok("Ticked off \"\(r.title)\".")
                    case "move":
                        guard !wanted.isEmpty else { return .failed("Say which list to move it to.") }
                        let to = try await existing().0 ?? wanted.prefix(1).uppercased() + wanted.dropFirst()
                        try await calendar.moveReminder(id: r.id, list: to)
                        return .ok("Moved \"\(r.title)\" to the \(to) list.")
                    case "snooze":
                        if r.repeats { return .failed("\"\(r.title)\" repeats, so moving it would move the whole series. I left it; they can change it in Reminders.") }
                        let minutes = a["minutes"]?.doubleValue ?? 0
                        guard let to = due ?? (minutes > 0 ? now().addingTimeInterval(minutes * 60) : nil), to > now() else {
                            return .failed("Say how long (minutes) or a new time that hasn't passed. \(DateArg.hint)")
                        }
                        try await calendar.moveReminder(id: r.id, due: to)
                        return .ok("Snoozed \"\(r.title)\" to \(show(to)).")
                    default:
                        // The owner said yes to a question naming this title: nothing else may go.
                        guard r.title.caseInsensitiveCompare(title) == .orderedSame else {
                            return .failed("Nothing deleted: the reminder found is \"\(r.title)\", not \"\(title)\". Use its exact title.")
                        }
                        try await calendar.deleteReminder(id: r.id)
                        return .ok("Deleted \"\(r.title)\".")
                    }
                default:
                    var list = try await calendar.reminders(includeDone: false)
                    var scope = ""
                    if !wanted.isEmpty {
                        let (found, all) = try await existing()
                        guard let found else { return .failed("There's no list called \(wanted). Their lists: \(all.joined(separator: ", ")).") }
                        list = list.filter { $0.list == found }; scope = " on the \(found) list"
                    }
                    if a["today"]?.boolValue == true {
                        var cal = Calendar(identifier: .gregorian); cal.timeZone = timeZone
                        let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now()))!
                        list = list.filter { ($0.due ?? .distantFuture) < end }; scope += " due today or overdue"
                    }
                    if list.isEmpty { return .ok("No open reminders\(scope).") }
                    return .ok(list.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }.prefix(60).map(line).joined(separator: "\n"))
                }
            })

        let people = ToolSpec(
            declaration: ToolDeclaration(
                name: "contacts",
                description: "Look someone up in the owner's Contacts by name: phone numbers and email addresses.",
                parameters: .object(["name": .string("Their name or part of it")], required: ["name"])),
            classify: { _ in .observe },
            run: { a, _ in
                let name = a["name"]?.stringValue ?? ""
                let found = try await contacts.find(name)
                if found.isEmpty { return .ok("No one called \(name) in Contacts.") }
                return .ok(found.prefix(10).map { c in
                    ([c.name] + c.phones.map { "phone \($0)" } + c.emails.map { "email \($0)" }).joined(separator: ", ")
                }.joined(separator: "\n"))
            })

        return [cal, rem, people]
    }
}

/// Matching what the owner calls a list or a reminder to what is really there.
enum Reminders {
    /// A fact about the owner said as one ("My name is Alex", "I like green tea"), with nothing to do in it.
    static func isFactAboutOwner(_ title: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let fact = #"(?i)^(that\s+)?(my\s+name\s+is|my\s+name's|call\s+me|i'?m\s+called|i\s+am\s+called|my\s+birthday\s+is|"#
            + #"my\s+favou?rite|i\s+(really\s+)?(like|love|prefer|hate|dislike)|i'?m\s+allergic|i\s+am\s+allergic|i\s+live\s+in|"#
            + #"i'?m\s+from|i\s+am\s+from|i\s+work\s+(at|as|in|for))\b"#
        return t.range(of: fact, options: .regularExpression) != nil
            && t.range(of: #"(?i)\b(remind|buy|call(?!\s+me\b)|book|pay|get|pick\s+up|send|email|text)\b"#, options: .regularExpression) == nil
    }

    static func isAboutPendingNotes(_ title: String) -> Bool {
        title.range(of: #"(?i)\bpending\s+notes?\b"#, options: .regularExpression) != nil
    }

    /// "my shopping list" is the Shopping list.
    static func listName(_ s: String) -> String {
        var words = s.split(separator: " ").map(String.init)
        if let f = words.first?.lowercased(), ["my", "the", "a"].contains(f) { words.removeFirst() }
        if words.count > 1, words.last?.lowercased() == "list" { words.removeLast() }
        return words.joined(separator: " ")
    }

    /// By id when given; otherwise by title words, an exact title winning over longer ones.
    static func matches(_ all: [ReminderInfo], id: String, title: String, list: String) -> [ReminderInfo] {
        if !id.isEmpty { return all.filter { $0.id == id } }
        func words(_ s: String) -> Set<String> {
            Set(s.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)).subtracting(["the", "my", "a", "reminder"])
        }
        let want = words(title)
        guard !want.isEmpty else { return [] }
        let pool = list.isEmpty ? all : all.filter { listName($0.list).caseInsensitiveCompare(list) == .orderedSame }
        let exact = pool.filter { words($0.title) == want }
        return exact.isEmpty ? pool.filter { want.isSubset(of: words($0.title)) } : exact
    }
}
