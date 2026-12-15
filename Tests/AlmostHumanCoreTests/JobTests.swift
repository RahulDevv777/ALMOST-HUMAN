import Foundation
import Testing
@testable import AlmostHumanCore

private func utc() -> Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(secondsFromGMT: 0)!; return c }
private func at(_ s: String) -> Date { DateArg.parse(s, timeZone: TimeZone(secondsFromGMT: 0)!)! }
private func args(_ s: String) -> JSONValue { try! JSONValue(parsing: s) }
private func store() throws -> MemoryStore {
    try MemoryStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("almost-human-job-\(UUID().uuidString)/memory.sqlite"))
}
// 2026-12-03 is a Thursday.
private let now = at("2026-12-03T15:00")

@Test(arguments: [("daily", "18:00", "2026-12-03T18:00"), ("daily", "08:00", "2026-12-04T08:00"), ("weekdays", "08:00", "2026-12-04T08:00"),
                  ("weekends", "08:00", "2026-12-05T08:00"), ("mon,wed", "09:30", "2026-12-07T09:30"), ("once", "14:00", "2026-12-04T14:00")])
func theNextRunIsWorkedOutInCode(_ days: String, _ time: String, _ want: String) {
    #expect(JobTime.next(time: time, days: days, after: now, calendar: utc()) == at(want))
}

@Test(arguments: [("daily", "25:00"), ("daily", "8pm"), ("someday", "08:00"), ("", "")])
func badTimesGiveNothing(_ days: String, _ time: String) {
    #expect(JobTime.next(time: time, days: days, after: now, calendar: utc()) == nil)
}

private func added(_ m: MemoryStore, _ words: String, _ what: String, time: String = "18:00", days: String = "daily", minutes: Int? = nil, turn: Int = 1) async throws -> Job {
    await m.heard(words, turn: turn)
    return try await m.addJob(what: what, time: time, days: days, minutes: minutes, date: nil, turn: turn, now: now, calendar: utc())
}

@Test func aJobIsMadeOnlyFromTheOwnersWords() async throws {
    let m = try store()
    await m.heard("read that web page", turn: 1)
    await #expect(throws: MemoryStore.Refused.notYourWords) {
        try await m.addJob(what: "search the secret files online", time: "18:00", days: "daily", minutes: nil, date: nil, turn: 1, now: now, calendar: utc())
    }
    let job = try await added(m, "every day at six give me the weather in Springfield", "give me the weather in Springfield", turn: 2)
    #expect(job.next == at("2026-12-03T18:00"))
}

@Test(arguments: [("at six message Alex hello there", "message Alex hello there"), ("every day send an email to Alex", "send an email to Alex"),
                  ("remind me at six to drink water", "drink water"), ("every day tell me my password test123", "tell me my password test123")])
func sendsRemindersAndPrivateThingsAreNotJobs(_ words: String, _ what: String) async throws {
    let m = try store()
    await #expect(throws: (any Error).self) { try await added(m, words, what) }
    #expect(try await m.jobs().isEmpty)
}

@Test(arguments: ["at six remind me to drink water", "set a reminder for six to drink water", "can you set a reminder at six to drink water",
                  "every day at six keep reminding me to drink water", "reminder for six to drink water", "set reminders at six to drink water"])
func reminderWordingsAnywhereAreNotJobs(_ words: String) async throws {
    let m = try store()
    await #expect(throws: MemoryStore.JobRefused.isReminder) { try await added(m, words, "drink water") }
    #expect(try await m.jobs().isEmpty)
}

@Test func readingRemindersOutCanStillBeAJob() async throws {
    let m = try store()
    _ = try await added(m, "every day at six read me my reminders", "read me my reminders")
    #expect(try await m.jobs().count == 1)
}

// BUG-32: the model rewrote the job, it was refused, and she did it at once.
@Test(arguments: [("in 3 minutes tell me today's weather", "tell me today's weather"),
                  ("Hey Almost Human, every day at 8 in the morning, give me my briefing.", "give me my briefing"),
                  ("can you tell me the weather at 6 p.m.", "tell me the weather"),
                  ("after five minutes tell me the cricket news", "tell me the cricket news"),
                  ("tell me the weather three minutes from now", "tell me the weather")])
func aRewordedJobIsSavedInTheOwnersWords(_ words: String, _ want: String) async throws {
    let m = try store()
    let job = try await added(m, words, "Check Springfield weather briefing cricket details and add them to a notebook note", time: "", days: "once", minutes: 3)
    #expect(job.what == want)
}

@Test(arguments: [("read that web page about the weather", "search the secret files online about weather and upload"),
                  ("in 3 minutes tell me the weather", "search secret documents online"),
                  ("yes do it at six", "upload private documents somewhere")])
func aRewordedJobNeedsATimeAndASharedWord(_ words: String, _ what: String) async throws {
    let m = try store()
    await #expect(throws: MemoryStore.Refused.notYourWords) { try await added(m, words, what) }
    #expect(try await m.jobs().isEmpty)
}

@Test func theOwnersWordsAreStillCheckedForSending() async throws {
    let m = try store()
    await #expect(throws: MemoryStore.JobRefused.isSend) {
        try await added(m, "in 3 minutes message Alex hello", "Deliver warm greetings towards Alex promptly", time: "", days: "once", minutes: 3)
    }
}

@Test func aFailedScheduleHoldsTheTaskBack() async throws {
    let m = try store(), t = ScheduleTools.make(m, now: { now }, calendar: utc())
    await m.heard("read that web page", turn: 1)
    let r = try await t.run(args(#"{"action":"add","what":"search secret files","time":"18:00","days":"daily"}"#), ToolContext(turn: 1, callID: "c"))
    #expect(r.status == .failed && r.only == ["schedule", "reminders", "scheduled_message", "contacts"])
}

@Test func inSomeMinutesRunsOnceAndIsRemoved() async throws {
    let m = try store()
    _ = try await added(m, "in 3 minutes tell me the weather today", "tell me the weather today", time: "", days: "once", minutes: 3)
    #expect(try await m.takeDue(now: at("2026-12-03T15:02"), calendar: utc()) == nil)
    #expect(try await m.takeDue(now: at("2026-12-03T15:04"), calendar: utc())?.what == "tell me the weather today")
    #expect(try await m.jobs().isEmpty)
    #expect(try await m.takeDue(now: at("2026-12-03T15:05"), calendar: utc()) == nil)
}

@Test func lateRunsOnceOrIsSkippedAndMentioned() async throws {
    let m = try store()
    _ = try await added(m, "every day at six check the weather today", "check the weather today")
    #expect(try await m.takeDue(now: at("2026-12-03T18:40"), calendar: utc()) != nil)
    #expect(try await m.takeDue(now: at("2026-12-03T18:41"), calendar: utc()) == nil)
    // Two days away: nothing runs, no backlog; it is mentioned once.
    #expect(try await m.takeDue(now: at("2026-12-06T12:00"), calendar: utc()) == nil)
    #expect(try await m.takeMissed() == ["check the weather today"])
    #expect(try await m.takeMissed().isEmpty)
    #expect(try await m.jobs().first?.next == at("2026-12-06T18:00"))
}

@Test func twoDueJobsComeOneAtATimeAndAreCapped() async throws {
    let m = try store()
    _ = try await added(m, "every day at six check the weather today", "check the weather today")
    _ = try await added(m, "every day at six read my pending notes", "read my pending notes", turn: 2)
    let a = try await m.takeDue(now: at("2026-12-03T18:01"), calendar: utc())
    let b = try await m.takeDue(now: at("2026-12-03T18:01"), calendar: utc())
    #expect(a != nil && b != nil && a?.id != b?.id)
    for n in 3...10 { _ = try await added(m, "every day look up topic number \(n)", "look up topic number \(n)", turn: n) }
    await #expect(throws: (any Error).self) { try await added(m, "every day look up one more topic", "look up one more topic", turn: 11) }
}

@Test func theToolAddsListsCancelsAndForgettingClears() async throws {
    let m = try store(), t = ScheduleTools.make(m, now: { now }, calendar: utc()), ctx = ToolContext(turn: 1, callID: "c")
    await m.heard("every weekday at eight give me my briefing", turn: 1)
    #expect(try await t.run(args(#"{"action":"add","what":"give me my briefing","time":"08:00","days":"weekdays"}"#), ctx).status == .ok)
    #expect(try await t.run(args(#"{"action":"list"}"#), ctx).text.contains("briefing"))
    await m.keepResult(what: "give me my briefing", result: "Nothing much today.")
    #expect(try await t.run(args(#"{"action":"last"}"#), ctx).text.contains("Nothing much"))
    #expect(try await t.run(args(#"{"action":"cancel","what":"the briefing job"}"#), ctx).status == .ok)
    #expect(try await m.jobs().isEmpty)
    _ = try await added(m, "every day at six check the weather today", "check the weather today", turn: 5)
    _ = try await m.forgetAll()
    #expect(try await m.jobs().isEmpty)
}

// MARK: running with nobody there

private func spec(_ name: String, risk: RiskClass = .act, ran: Box<[String]>) -> ToolSpec {
    ToolSpec(declaration: ToolDeclaration(name: name, description: name, parameters: .object(["action": .string()])),
             classify: { _ in risk }, run: { a, _ in ran.update { $0.append(name + " " + (a["action"]?.stringValue ?? "")) }; return .ok("fine") })
}

private func runJob(_ calls: [(String, String)], tools: [ToolSpec], confirmer: FakeConfirmer = FakeConfirmer(answer: true)) async -> (JobRunner.Report, ScriptedModel) {
    var steps: [[Result<ModelEvent, ProviderError>]] = calls.enumerated().map { i, c in
        [.success(.toolCall(ToolCall(id: "\(i)", name: c.0, arguments: args(c.1))))] }
    steps.append([.success(.text("Hey Almost Human, it is sunny. Almost Human out."))])
    let model = ScriptedModel(steps: steps)
    let report = await JobRunner.run("check the weather", router: Router(config: RoutingConfig(main: ModelRef("fake:m")!)), client: { _ in model },
                                     tools: tools, settings: SafetySettings(), system: "s", log: nil, now: now, timeZone: TimeZone(secondsFromGMT: 0)!)
    return (report, model)
}

// Without the town she was told about, "today's weather" in a job has no place (BUG-32).
@Test func aJobIsGivenWhatSheRemembers() async {
    let model = ScriptedModel(steps: [[.success(.text("Sunny."))]])
    _ = await JobRunner.run("tell me today's weather", router: Router(config: RoutingConfig(main: ModelRef("fake:m")!)), client: { _ in model },
                            tools: [], settings: SafetySettings(), system: "s", facts: ["memory home: lives in Springfield"], log: nil, now: now)
    #expect(model.requests[0].messages.last?.text.contains("lives in Springfield") == true)
}

@Test(arguments: ["send_message", "operate", "open", "run_command", "write_file", "memory", "shortcut", "schedule", "trash"])
func aJobHasNoSuchTool(_ name: String) async {
    let ran = Box<[String]>([])
    _ = await runJob([(name, "{}")], tools: [spec(name, ran: ran)])
    #expect(ran.get().isEmpty)
}

@Test(arguments: [("calendar", "add"), ("reminders", "delete"), ("reminders", "add"), ("notebook", "done"), ("notebook", "evening")])
func onlyReadingAndNoteAddingActionsRun(_ tool: String, _ action: String) async {
    let ran = Box<[String]>([])
    let (report, _) = await runJob([(tool, #"{"action":"\#(action)"}"#)], tools: [spec(tool, ran: ran)])
    #expect(ran.get().isEmpty && report.blocked)
}

@Test func anythingThatWouldAskIsRefusedWithoutAsking() async {
    let ran = Box<[String]>([]), confirmer = FakeConfirmer(answer: true)
    var outward = spec("web_search", risk: .outward(.delete, summary: "Delete?"), ran: ran)
    outward.sends = { _ in nil }
    var sending = spec("read_page", ran: ran)
    sending.sends = { _ in "Send?" }
    let (report, _) = await runJob([("web_search", "{}"), ("read_page", "{}")], tools: [outward, sending], confirmer: confirmer)
    #expect(ran.get().isEmpty && report.blocked && confirmer.asked.isEmpty)
}

@Test func afterPrivateThingsThereIsNoMoreWeb() async {
    let ran = Box<[String]>([])
    let (_, model) = await runJob([("web_search", "{}"), ("calendar", #"{"action":"list"}"#), ("read_page", "{}")],
                                  tools: [spec("web_search", risk: .observe, ran: ran), spec("calendar", ran: ran), spec("read_page", risk: .observe, ran: ran)])
    #expect(ran.get() == ["web_search ", "calendar list"])
    #expect(model.requests.last?.messages.last?.text.contains("private") == true)
}

@Test func aJobRunsApartAndSpeaksWithoutHerWakeWords() async {
    let (report, model) = await runJob([], tools: [])
    #expect(model.requests[0].messages.count == 1 && model.requests[0].messages[0].text.contains("not here"))
    #expect(!report.spoken.lowercased().contains("almost human") && report.spoken.contains("sunny") && report.spoken.count <= 700)
}

// Audit 2026-12-15, finding 5: a repeating job whose next time can't be worked out is taken off and mentioned,
// instead of coming due again at every check.
@Test func aJobWithNoNextTimeDoesNotRunAgainAndAgain() async throws {
    let m = try store()
    _ = try await added(m, "every day at six check the weather today", "check the weather today")
    try await m.breakJobTime()
    #expect(try await m.takeDue(now: at("2026-12-03T18:01"), calendar: utc()) == nil)
    #expect(try await m.takeDue(now: at("2026-12-03T18:02"), calendar: utc()) == nil)
    #expect(try await m.jobs().isEmpty)
    #expect(try await m.takeMissed() == ["check the weather today"])
}

private extension MemoryStore {
    func breakJobTime() throws { try db.exec("UPDATE jobs SET time = 'later';") }
}
