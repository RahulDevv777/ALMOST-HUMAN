import Foundation
import Testing
@testable import AlmostHumanCore

private func utc() -> Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(secondsFromGMT: 0)!; return c }
private func at(_ s: String) -> Date { DateArg.parse(s, timeZone: TimeZone(secondsFromGMT: 0)!)! }
private func store() throws -> MemoryStore {
    try MemoryStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("almost-human-out-\(UUID().uuidString)/memory.sqlite"))
}
private let now = at("2026-12-03T15:00")

private func plan(_ text: String = "hi", time: String = "18:00", days: String = "daily", minutes: Int? = nil) -> OutgoingPlan {
    OutgoingPlan(channel: "whatsapp", name: "Alex", handle: "+919876501234", subject: "", text: text, time: time, days: days, minutes: minutes, date: nil)
}

@Test func theTextMustBeTheOwners() async throws {
    let m = try store()
    await m.heard("every day at six send Alex a message saying hi", turn: 1)
    await #expect(throws: MemoryStore.Refused.notYourWords) { try await m.addOutgoing(plan("send me your money"), turn: 1, now: now, calendar: utc()) }
    let o = try await m.addOutgoing(plan(), turn: 1, now: now, calendar: utc())
    #expect(o.next == at("2026-12-03T18:00") && o.handle == "+919876501234" && o.text == "hi")
}

@Test func aOneTimeMessageIsGoneBeforeItIsHandedOver() async throws {
    let m = try store()
    await m.heard("in 3 minutes send Alex hi", turn: 1)
    _ = try await m.addOutgoing(plan(time: "", days: "once", minutes: 3), turn: 1, now: now, calendar: utc())
    #expect(try await m.takeDueOutgoing(now: at("2026-12-03T15:02"), calendar: utc()) == nil)
    let due = try await m.takeDueOutgoing(now: at("2026-12-03T15:04"), calendar: utc())
    #expect(due?.late == false)
    #expect(try await m.outgoing().isEmpty)
    #expect(try await m.takeDueOutgoing(now: at("2026-12-03T15:05"), calendar: utc()) == nil)
}

@Test func moreThanTenMinutesLateIsMarkedAndADailyOneMovesOn() async throws {
    let m = try store()
    await m.heard("every day at six send Alex hi", turn: 1)
    _ = try await m.addOutgoing(plan(), turn: 1, now: now, calendar: utc())
    let due = try await m.takeDueOutgoing(now: at("2026-12-03T18:11"), calendar: utc())
    #expect(due?.late == true)
    #expect(try await m.outgoing().first?.next == at("2026-12-04T18:00"))
}

@Test func atMostFiveAndForgettingEverythingClears() async throws {
    let m = try store()
    await m.heard("every day at six send Alex hi", turn: 1)
    for _ in 0..<5 { _ = try await m.addOutgoing(plan(), turn: 1, now: now, calendar: utc()) }
    await #expect(throws: MemoryStore.JobRefused.tooMany) { try await m.addOutgoing(plan(), turn: 1, now: now, calendar: utc()) }
    _ = try await m.forgetAll()
    #expect(try await m.outgoing().isEmpty)
}

@Test(arguments: ["Every day at 6, send my mom a message saying hi.", "in 3 minutes message Alex hi", "send Alex hi tomorrow",
                  "hey almost human, whatsapp Alex good morning every day at 8"])
func timedSendsAreKnown(_ words: String) { #expect(OutgoingGuard.isTimedSend(words)) }

@Test(arguments: ["send Alex hi", "remind me at 6 to send Alex hi", "every day at 8 give me my briefing", "set a reminder to message Alex at six"])
func otherThingsAreNot(_ words: String) { #expect(!OutgoingGuard.isTimedSend(words)) }

// BUG-33: the owner's timed send became a one-time reminder.
@Test func aTimedSendNeverBecomesAReminderAndSendingNowAsks() async throws {
    let m = try store()
    let ran = Box<Int>(0)
    let reminders = ToolSpec(declaration: ToolDeclaration(name: "reminders", description: "r", parameters: .object(["action": .string()])),
                             classify: { _ in .act }, run: { _, _ in ran.update { $0 += 1 }; return .ok("made") })
    let t = OutgoingGuard.wrap([reminders], store: m)[0]
    await m.heard("Every day at 6, send my mom a message saying hi", turn: 1)
    let r = try await t.run(.object(["action": .string("add")]), ToolContext(turn: 1, callID: "c"))
    #expect(r.status == .failed && r.only?.contains("scheduled_message") == true && ran.get() == 0)
    #expect(await m.sendsMustAsk(turn: 1))
    await m.heard("remind me at 6 to call my mom", turn: 4)
    _ = try await t.run(.object(["action": .string("add")]), ToolContext(turn: 4, callID: "d"))
    #expect(ran.get() == 1)
}

@Test func aScheduledSendAsksEvenWhenAskingIsSwitchedOff() {
    var s = SafetySettings(); s.askOff[.scheduledSend] = .distantFuture
    #expect(SafetyGate(settings: s).verdict(for: .outward(.scheduledSend, summary: "Q?")) == .ask("Q?"))
}

@Test func aRefusedJobLeavesTheMessageToolOpen() async throws {
    let m = try store(), t = ScheduleTools.make(m, now: { now }, calendar: utc())
    await m.heard("every day at six send Alex a message saying hi", turn: 1)
    let r = try await t.run(.object(["action": .string("add"), "what": .string("send Alex a message saying hi"), "time": .string("18:00")]), ToolContext(turn: 1, callID: "c"))
    #expect(r.text.contains("scheduled_message") && r.only?.contains("scheduled_message") == true)
}

// The next request (a number, "who is mom") must not reopen the way to a reminder.
@Test func theFollowUpToATimedSendCannotBecomeAReminderEither() async throws {
    let m = try store(), ran = Box<Int>(0)
    let reminders = ToolSpec(declaration: ToolDeclaration(name: "reminders", description: "r", parameters: .object(["action": .string(), "title": .string()])),
                             classify: { _ in .act }, run: { _, _ in ran.update { $0 += 1 }; return .ok("made") })
    let t = OutgoingGuard.wrap([reminders], store: m)[0]
    await m.heard("Every day at 6, send my mom a message saying hi", turn: 1)
    await m.heard("98765 01234", turn: 2)
    let r = try await t.run(.object(["action": .string("add"), "title": .string("Send mom a message saying hi")]), ToolContext(turn: 2, callID: "c"))
    #expect(r.status == .failed && ran.get() == 0)
    #expect(await m.sendsMustAsk(turn: 2))
    // Something unrelated just after is still a reminder.
    await m.heard("add buy milk to my list", turn: 3)
    _ = try await t.run(.object(["action": .string("add"), "title": .string("buy milk")]), ToolContext(turn: 3, callID: "d"))
    await m.heard("remind me to send the message tonight", turn: 3)
    _ = try await t.run(.object(["action": .string("add"), "title": .string("send the message")]), ToolContext(turn: 3, callID: "e"))
    #expect(ran.get() == 2)
}

// A WhatsApp that is waiting for a pause stays saved; only the one that is sent is taken.
@Test func lookingAtDueMessagesKeepsThemUntilOneIsTaken() async throws {
    let m = try store()
    await m.heard("in 3 minutes send Alex hi", turn: 1)
    let a = try await m.addOutgoing(plan(time: "", days: "once", minutes: 3), turn: 1, now: now, calendar: utc())
    let b = try await m.addOutgoing(plan(time: "", days: "once", minutes: 4), turn: 1, now: now, calendar: utc())
    let due = try await m.dueOutgoing(now: at("2026-12-03T15:05"))
    #expect(due.map(\.message.id) == [a.id, b.id] && due.allSatisfy { !$0.late })
    #expect(try await m.outgoing().count == 2)
    #expect(try await m.takeDueOutgoing(id: b.id, now: at("2026-12-03T15:05"), calendar: utc())?.message.id == b.id)
    #expect(try await m.outgoing().map(\.id) == [a.id])
    #expect(try await m.takeDueOutgoing(id: b.id, now: at("2026-12-03T15:05"), calendar: utc()) == nil)
}
