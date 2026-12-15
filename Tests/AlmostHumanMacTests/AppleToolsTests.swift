import Foundation
import AlmostHumanCore
import Testing
@testable import AlmostHumanMac

final class FakeCalendar: CalendarStore, @unchecked Sendable {
    var events: [EventInfo] = []
    var added: [NewEvent] = []
    var reminderList: [ReminderInfo] = []
    var addedReminders: [(String, Date?)] = []
    var completed: [String] = []
    var lists = ["Reminders"]
    var addedTo: [String?] = []
    var moved: [(String, Date)] = []
    var deleted: [String] = []
    func events(from: Date, to: Date) async throws -> [EventInfo] { events.filter { $0.start < to && $0.end > from } }
    func addEvent(_ e: NewEvent) async throws -> String { added.append(e); return "E1" }
    func reminders(includeDone: Bool) async throws -> [ReminderInfo] { reminderList }
    func reminderLists() async throws -> [String] { lists }
    func addReminder(title: String, due: Date?, notes: String?, list: String?) async throws -> String {
        addedReminders.append((title, due)); addedTo.append(list)
        if let list, !lists.contains(list) { lists.append(list) }
        return "R1"
    }
    func moveReminder(id: String, due: Date) async throws { moved.append((id, due)) }
    var relisted: [(String, String)] = []
    func moveReminder(id: String, list: String) async throws { relisted.append((id, list)) }
    func deleteReminder(id: String) async throws { deleted.append(id) }
    func completeReminder(id: String) async throws { completed.append(id) }
}

final class FakeContacts: ContactBook, @unchecked Sendable {
    let people: [ContactInfo]
    init(_ p: [ContactInfo]) { people = p }
    func find(_ name: String) async throws -> [ContactInfo] { people.filter { $0.name.localizedCaseInsensitiveContains(name) } }
}

private let ist = TimeZone(identifier: "Asia/Kolkata")!
private let ctx = ToolContext(turn: 1, callID: "c")
private func tools(_ cal: FakeCalendar = FakeCalendar(), _ people: [ContactInfo] = []) -> [ToolSpec] {
    AppleTools.make(calendar: cal, contacts: FakeContacts(people), timeZone: ist)
}
private func tool(_ list: [ToolSpec], _ n: String) -> ToolSpec { list.first { $0.name == n }! }

@Test func addEventUsesParsedDates() async throws {
    let cal = FakeCalendar()
    let t = tool(tools(cal), "calendar")
    let a: JSONValue = .object(["action": .string("add"), "title": .string("Dentist"), "start": .string("2026-12-03T15:00"), "end": .string("2026-12-03T16:00")])
    #expect(t.classify(a) == .act)
    let r = try await t.run(a, ctx)
    #expect(r.status == .ok)
    #expect(cal.added.first?.start == DateArg.parse("2026-12-03T15:00", timeZone: ist))
    #expect(cal.added.first?.end == DateArg.parse("2026-12-03T16:00", timeZone: ist))
    let bad = try await t.run(.object(["action": .string("add"), "title": .string("x"), "start": .string("tomorrow 3pm")]), ctx)
    #expect(bad.status == .failed && bad.text.contains("2026-12-03T15:00") && cal.added.count == 1)
}

@Test func addEventWithoutEndLastsAnHour() async throws {
    let cal = FakeCalendar()
    _ = try await tool(tools(cal), "calendar").run(.object(["action": .string("add"), "title": .string("Call"), "start": .string("2026-12-03T15:00")]), ctx)
    #expect(cal.added.first.map { $0.end.timeIntervalSince($0.start) } == 3600)
}

@Test func listShowsEventsInOrder() async throws {
    let cal = FakeCalendar()
    let d = { DateArg.parse($0, timeZone: ist)! }
    cal.events = [EventInfo(id: "2", title: "Lunch", start: d("2026-12-03T13:00"), end: d("2026-12-03T14:00"), location: nil, calendar: "Home", allDay: false),
                  EventInfo(id: "1", title: "Standup", start: d("2026-12-03T09:00"), end: d("2026-12-03T09:15"), location: "Zoom", calendar: "Work", allDay: false)]
    let t = tool(tools(cal), "calendar")
    let a: JSONValue = .object(["action": .string("list"), "from": .string("2026-12-03"), "to": .string("2026-12-04")])
    #expect(t.classify(a) == .observe)
    let r = try await t.run(a, ctx).text
    let s = try #require(r.range(of: "Standup")), l = try #require(r.range(of: "Lunch"))
    #expect(s.lowerBound < l.lowerBound && r.contains("Zoom"))
}

@Test func remindersAddAndComplete() async throws {
    let cal = FakeCalendar()
    let t = tool(tools(cal), "reminders")
    _ = try await t.run(.object(["action": .string("add"), "title": .string("Call mom"), "due": .string("2026-12-02T18:00")]), ctx)
    #expect(cal.addedReminders.first?.0 == "Call mom" && cal.addedReminders.first?.1 == DateArg.parse("2026-12-02T18:00", timeZone: ist))
    _ = try await t.run(.object(["action": .string("complete"), "id": .string("R9")]), ctx)
    #expect(cal.completed == ["R9"])
}

@Test func contactsFindByName() async throws {
    let t = tool(tools(FakeCalendar(), [ContactInfo(name: "Priya Shah", phones: ["+91 98765 43210"], emails: ["priya@example.com"])]), "contacts")
    #expect(t.classify(.object(["name": .string("Priya")])) == .observe)
    let r = try await t.run(.object(["name": .string("priya")]), ctx).text
    #expect(r.contains("Priya Shah") && r.contains("+91 98765 43210") && r.contains("priya@example.com"))
}

@Test func emptyEndIsIgnored() async throws {
    let cal = FakeCalendar()
    let r = try await tool(tools(cal), "calendar").run(.object(["action": .string("add"), "title": .string("Call"), "start": .string("2026-12-03T15:00"), "end": .string("")]), ctx)
    #expect(r.status == .ok && cal.added.count == 1)
}

// Owner report (BUGS #24): "list from 2026-12-06 to 2026-12-06" failed; a date-only end means the whole day.
@Test func oneDayRangeWorks() async throws {
    let cal = FakeCalendar()
    let d = { DateArg.parse($0, timeZone: ist)! }
    cal.events = [EventInfo(id: "1", title: "Dentist", start: d("2026-12-06T10:00"), end: d("2026-12-06T11:00"), location: nil, calendar: "Home", allDay: false)]
    let r = try await tool(tools(cal), "calendar").run(.object(["action": .string("list"), "from": .string("2026-12-06"), "to": .string("2026-12-06")]), ctx)
    #expect(r.status == .ok && r.text.contains("Dentist"))
}

// Review I7: "from the 3rd to the 4th" means the 3rd only; only a same-day range is widened.
@Test func nextDayEndIsNotWidened() async throws {
    let cal = FakeCalendar()
    let d = { DateArg.parse($0, timeZone: ist)! }
    cal.events = [EventInfo(id: "1", title: "Today thing", start: d("2026-12-03T10:00"), end: d("2026-12-03T11:00"), location: nil, calendar: "Home", allDay: false),
                  EventInfo(id: "2", title: "Tomorrow thing", start: d("2026-12-04T10:00"), end: d("2026-12-04T11:00"), location: nil, calendar: "Home", allDay: false)]
    let r = try await tool(tools(cal), "calendar").run(.object(["action": .string("list"), "from": .string("2026-12-03"), "to": .string("2026-12-04")]), ctx)
    #expect(r.text.contains("Today thing") && !r.text.contains("Tomorrow thing"))
}

// M4.3: lists and reminders with snooze.
private let now = DateArg.parse("2026-12-03T10:00", timeZone: ist)!
private func at(_ s: String) -> Date { DateArg.parse(s, timeZone: ist)! }
private func item(_ id: String, _ title: String, list: String = "Reminders", due: String? = nil, repeats: Bool = false) -> ReminderInfo {
    ReminderInfo(id: id, title: title, due: due.map(at), done: false, list: list, repeats: repeats)
}
private func reminders(_ cal: FakeCalendar) -> ToolSpec { tool(AppleTools.make(calendar: cal, contacts: FakeContacts([]), timeZone: ist, now: { now }), "reminders") }
private func a(_ json: String) -> JSONValue { try! JSONValue(parsing: json) }

@Test(arguments: ["Shopping", "shopping", "shopping list", "my Shopping List"])
func addGoesToTheNamedListHoweverItIsSaid(_ said: String) async throws {
    let cal = FakeCalendar(); cal.lists = ["Reminders", "Shopping"]
    let r = try await reminders(cal).run(.object(["action": .string("add"), "title": .string("Milk"), "list": .string(said)]), ctx)
    #expect(r.status == .ok && cal.addedTo == ["Shopping"] && r.text.contains("Shopping"))
}

@Test func aNewListIsNamedWithoutTheWordList() async throws {
    let cal = FakeCalendar()
    _ = try await reminders(cal).run(a(#"{"action":"add","title":"Tent","list":"camping list"}"#), ctx)
    #expect(cal.addedTo == ["Camping"])
}

@Test func listingOneListShowsOnlyThatList() async throws {
    let cal = FakeCalendar(); cal.lists = ["Reminders", "Shopping"]
    cal.reminderList = [item("1", "Milk", list: "Shopping"), item("2", "Call the bank")]
    let r = try await reminders(cal).run(a(#"{"action":"list","list":"shopping list"}"#), ctx)
    #expect(r.text.contains("Milk") && !r.text.contains("Call the bank"))
    let none = try await reminders(cal).run(a(#"{"action":"list","list":"garden"}"#), ctx)
    #expect(none.status == .failed && none.text.contains("Shopping"))
}

@Test func todayShowsTodayAndOverdueOnly() async throws {
    let cal = FakeCalendar()
    cal.reminderList = [item("1", "Overdue", due: "2026-12-01T09:00"), item("2", "Tonight", due: "2026-12-03T23:00"),
                        item("3", "Tomorrow", due: "2026-12-04T09:00"), item("4", "Someday")]
    let r = try await reminders(cal).run(a(#"{"action":"list","today":true}"#), ctx).text
    #expect(r.contains("Overdue") && r.contains("Tonight") && !r.contains("Tomorrow") && !r.contains("Someday"))
}

@Test func tickOffByItsWords() async throws {
    let cal = FakeCalendar(); cal.reminderList = [item("1", "Milk", list: "Shopping"), item("2", "Call mom")]
    let t = reminders(cal)
    let call = a(#"{"action":"complete","title":"milk"}"#)
    #expect(t.classify(call) == .act)
    #expect(try await t.run(call, ctx).status == .ok && cal.completed == ["1"])
}

@Test func severalMatchesChangeNothing() async throws {
    let cal = FakeCalendar(); cal.reminderList = [item("1", "Call mom"), item("2", "Call the bank")]
    for action in ["complete", "snooze"] {
        let r = try await reminders(cal).run(.object(["action": .string(action), "title": .string("call"), "minutes": .number(30)]), ctx)
        #expect(r.status == .failed && r.text.contains("Call mom") && r.text.contains("Call the bank"))
    }
    #expect(cal.completed.isEmpty && cal.moved.isEmpty)
}

@Test func snoozeByMinutesOrToATime() async throws {
    let cal = FakeCalendar(); cal.reminderList = [item("1", "Call mom", due: "2026-12-03T09:00")]
    let t = reminders(cal)
    #expect(t.classify(a(#"{"action":"snooze","title":"call mom","minutes":30}"#)) == .act)
    _ = try await t.run(a(#"{"action":"snooze","title":"call mom","minutes":30}"#), ctx)
    _ = try await t.run(a(#"{"action":"snooze","id":"1","due":"2026-12-04T09:00"}"#), ctx)
    #expect(cal.moved.map(\.0) == ["1", "1"] && cal.moved.map(\.1) == [now.addingTimeInterval(1800), at("2026-12-04T09:00")])
}

@Test func snoozeNeedsATimeAheadAndLeavesRepeatsAlone() async throws {
    let cal = FakeCalendar(); cal.reminderList = [item("1", "Call mom"), item("2", "Water plants", repeats: true)]
    let t = reminders(cal)
    for bad in [#"{"action":"snooze","id":"1"}"#, #"{"action":"snooze","id":"1","minutes":-5}"#,
                #"{"action":"snooze","id":"1","due":"2026-12-02T09:00"}"#, #"{"action":"snooze","id":"2","minutes":30}"#] {
        #expect(try await t.run(a(bad), ctx).status == .failed)
    }
    #expect(cal.moved.isEmpty)
}

@Test func deleteAsksByNameAndRemovesOnlyThatOne() async throws {
    let cal = FakeCalendar(); cal.reminderList = [item("1", "Eggs", list: "Shopping"), item("2", "Rent")]
    let t = reminders(cal)
    #expect(t.classify(a(#"{"action":"delete","id":"1","title":"Eggs"}"#)) == .outward(.delete, summary: "Shall I delete your reminder \"Eggs\"? Once it's gone, it's gone."))
    #expect(t.classify(a(#"{"action":"delete","id":"1"}"#)).isBlocked)   // the question must be able to name it
    // The question named "Eggs"; an id belonging to something else is refused.
    #expect(try await t.run(a(#"{"action":"delete","id":"2","title":"Eggs"}"#), ctx).status == .failed)
    #expect(cal.deleted.isEmpty)
    #expect(try await t.run(a(#"{"action":"delete","id":"1","title":"eggs"}"#), ctx).status == .ok)
    #expect(cal.deleted == ["1"])
}

@Test func deleteByTheOwnersWordsNeedsExactlyOneSuchReminder() async throws {
    let cal = FakeCalendar(); cal.reminderList = [item("1", "Eggs", list: "Shopping"), item("2", "Buy egg cups")]
    let t = reminders(cal)
    let call = a(#"{"action":"delete","title":"eggs"}"#)
    #expect(t.classify(call) == .outward(.delete, summary: "Shall I delete your reminder \"eggs\"? Once it's gone, it's gone."))
    #expect(try await t.run(call, ctx).status == .ok && cal.deleted == ["1"])
    cal.deleted = []; cal.reminderList = [item("1", "Eggs", list: "Shopping"), item("3", "Eggs")]
    #expect(try await t.run(call, ctx).status == .failed && cal.deleted.isEmpty)
    // Words that only partly match are not what the owner was asked about.
    #expect(try await t.run(a(#"{"action":"delete","title":"cups"}"#), ctx).status == .failed && cal.deleted.isEmpty)
}


// BUG-26: the pending-notes reminder is Almost Human's own; it must not also become an Apple reminder.
@Test(arguments: ["Pending notes", "check pending note"])
func thePendingNotesReminderIsNotAnAppleReminder(_ title: String) async throws {
    let cal = FakeCalendar()
    let r = try await reminders(cal).run(.object(["action": .string("add"), "title": .string(title), "due": .string("2026-12-03T20:00")]), ctx)
    #expect(cal.addedReminders.isEmpty && r.status == .failed && r.text.contains("notebook"))
}

@Test(arguments: ["Send the pending invoice", "Buy notebooks", "Evening reminder"])
func ordinaryRemindersAreStillAdded(_ title: String) async throws {
    let cal = FakeCalendar()
    _ = try await reminders(cal).run(.object(["action": .string("add"), "title": .string(title), "notes": .string("take tablets")]), ctx)
    #expect(cal.addedReminders.count == 1)
}

// 2026-12-15: changing lists was done by deleting and adding again, so she asked about deleting.
@Test func movingAReminderToAnotherListDeletesNothingAndAsksNothing() async throws {
    let cal = FakeCalendar(); cal.reminderList = [item("1", "Apply", list: "Inbox")]
    let t = reminders(cal)
    let call = a(#"{"action":"move","title":"Apply","list":"Reminders"}"#)
    #expect(t.classify(call) == .act)
    #expect(try await t.run(call, ctx).status == .ok)
    #expect(cal.relisted.map(\.0) == ["1"] && cal.deleted.isEmpty)
}

// Owner, 2026-12-15 (things done twice): the same reminder was added twice in two requests, worded differently.
// Something already there for the same time is not added again; different things at the same time still are.
@Test func aReminderOrEventAlreadyThereIsNotAddedTwice() async throws {
    let cal = FakeCalendar()
    let d = { DateArg.parse($0, timeZone: ist)! }
    cal.reminderList = [ReminderInfo(id: "R1", title: "Water the plants", due: d("2026-12-03T17:00"), done: false, list: "Reminders"),
                        ReminderInfo(id: "R2", title: "Milk", due: nil, done: false, list: "Shopping")]
    let t = tool(tools(cal), "reminders")
    let again = try await t.run(.object(["action": .string("add"), "title": .string("I need to water the plants at 5 pm"), "due": .string("2026-12-03T17:00")]), ctx)
    #expect(again.status == .ok && again.text.contains("Already there") && cal.addedReminders.isEmpty)
    let milk = try await t.run(.object(["action": .string("add"), "title": .string("milk"), "list": .string("Shopping")]), ctx)
    #expect(milk.text.contains("Already there") && cal.addedReminders.isEmpty)
    // Something else at the same time, or the same words at another time, is a new reminder.
    _ = try await t.run(.object(["action": .string("add"), "title": .string("Call Alex"), "due": .string("2026-12-03T17:00")]), ctx)
    _ = try await t.run(.object(["action": .string("add"), "title": .string("Water the plants"), "due": .string("2026-12-04T07:00")]), ctx)
    #expect(cal.addedReminders.map(\.0) == ["Call Alex", "Water the plants"])

    cal.events = [EventInfo(id: "E1", title: "Dentist appointment", start: d("2026-12-03T15:00"), end: d("2026-12-03T16:00"), location: nil, calendar: "Home", allDay: false)]
    let c = tool(tools(cal), "calendar")
    let dup = try await c.run(.object(["action": .string("add"), "title": .string("Dentist"), "start": .string("2026-12-03T15:00")]), ctx)
    #expect(dup.text.contains("Already on the calendar") && cal.added.isEmpty)
    _ = try await c.run(.object(["action": .string("add"), "title": .string("Team lunch"), "start": .string("2026-12-03T15:00")]), ctx)
    #expect(cal.added.map(\.title) == ["Team lunch"])
}

@Test func aFactAboutTheOwnerIsRememberedNotAddedAsAReminder() async throws {
    let cal = FakeCalendar()
    let t = tool(tools(cal), "reminders")
    for fact in ["My name is Alex", "my name's Alex.", "Call me Alex", "I like green tea", "I'm allergic to peanuts", "I live in Springfield"] {
        let r = try await t.run(.object(["action": .string("add"), "title": .string(fact)]), ctx)
        #expect(r.status == .failed && r.text.contains("memory"), "\(fact)")
    }
    #expect(cal.addedReminders.isEmpty)
    // Things to do still go in, and so does a fact with a time on it.
    for todo in ["Buy green tea", "Call Alex about the name tag", "I like to call Mum on Sundays, remind me", "My name tag for the conference"] {
        _ = try await t.run(.object(["action": .string("add"), "title": .string(todo)]), ctx)
    }
    _ = try await t.run(.object(["action": .string("add"), "title": .string("My birthday is today"), "due": .string("2026-12-03T09:00")]), ctx)
    #expect(cal.addedReminders.count == 5)
}
