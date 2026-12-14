import Foundation
import Testing
import AlmostHumanCore
@testable import AlmostHumanMac

private func utc() -> Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(secondsFromGMT: 0)!; return c }
private func at(_ s: String) -> Date { DateArg.parse(s, timeZone: TimeZone(secondsFromGMT: 0)!)! }
private let now = at("2026-12-04T15:00")
private let apps = ["Safari", "TextEdit", "Notes"]
private func read(_ w: String) -> HelperRequest? { HelperRequest.read(w, installed: apps, now: now, calendar: utc()) }
private func store() throws -> MemoryStore {
    try MemoryStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("almost-human-timed-\(UUID().uuidString)/memory.sqlite"))
}

@Test func aTimeAtTheHeadSchedules() {
    for (w, date) in [("At 6 pm, take over and in Safari scroll down", "2026-12-04T18:00"),
                      ("At 6 p.m. take over and, in Safari, scroll down", "2026-12-04T18:00"),
                      ("Take over at 6 pm and in Safari scroll down", "2026-12-04T18:00"),
                      ("In 3 minutes, take over and in Safari scroll down", "2026-12-04T15:03"),
                      ("Take over in 3 minutes and in Safari scroll down", "2026-12-04T15:03"),
                      ("After half an hour take over and in Safari scroll down", "2026-12-04T15:30"),
                      ("All right. At 4:30 take over and in Safari scroll down", "2026-12-04T16:30"),
                      ("Tomorrow at 9, take over and in Safari scroll down", "2026-12-05T09:00"),
                      ("At six in the evening take over and in Safari scroll down", "2026-12-04T18:00"),
                      ("Every weekday at 9 take over and in Safari scroll down", "2026-12-07T09:00")] {
        guard case .at(let p, let t)? = read(w) else { Issue.record("\(w) should schedule, got \(String(describing: read(w)))"); continue }
        #expect(p.apps == ["Safari"] && t.date == at(date), "\(w) → \(t.date)")
    }
    guard case .at(_, let t)? = read("Every weekday at 9, take over and in Safari scroll down") else { Issue.record("repeating"); return }
    #expect(t.days == "weekdays" && t.time == "09:00")
}

@Test func aTakeOverWithATimeNeverStartsNow() {
    for w in ["Take over and in Safari scroll down at 6 pm", "Take over and in Safari scroll down in 5 minutes", "Take over and later scroll in Safari",
              "At 6 pm take over", "At 99 take over and in Safari scroll", "Tomorrow take over and in Safari scroll", "Every morning take over and in Safari scroll"] {
        switch read(w) {
        case .now?, nil: Issue.record("\(w) → \(String(describing: read(w)))")
        default: break
        }
    }
    guard case .now(let p)? = read("Take over and in Safari scroll down, waiting five seconds between") else { Issue.record("plain take over"); return }
    #expect(p.apps == ["Safari"])
    #expect(read("what time is it") == nil)
}

@Test func listAndCancelAreRecognised() {
    for w in ["List my take overs", "What take overs are set?", "Do I have any take overs scheduled"] { #expect(read(w) == .list, "\(w)") }
    for w in ["Cancel the take over", "Hey Almost Human, cancel all take overs"] { #expect(read(w) == .cancel(w), "\(w)") }
}

@Test func onlyAYesSavesWhatWasReadBack() async throws {
    let m = try store()
    guard case .at(let p, let t)? = read("At 6 pm take over and in Safari scroll down") else { Issue.record("no plan"); return }
    let asked = Asked()
    #expect(await HelperRequest.schedule(p, t, store: m, now: now, calendar: utc()) { q in asked.add(q); return false } == "Okay, I didn't set it.")
    #expect(try await m.timedHelpers().isEmpty)
    #expect(asked.all.first?.hasPrefix("Shall I schedule this take over, once, today at 6:00 PM, in Safari:") == true)
    #expect(ScheduledSend.isQuestion(asked.all[0]))
    _ = await HelperRequest.schedule(p, t, store: m, now: now, calendar: utc()) { _ in true }
    let saved = try await m.timedHelpers()
    #expect(saved.map(\.apps) == [["Safari"]] && saved.first?.next == at("2026-12-04T18:00") && saved.first?.task == p.task)
}

@Test func fiveCanWaitAndCancellingTakesOnlyTheOneMeant() async throws {
    let m = try store()
    for i in 1...5 { try await m.addHelper(task: "task \(i)", apps: [i == 1 ? "Notes" : "Safari"], words: "w", time: "18:00", days: "daily", next: at("2026-12-04T18:00")) }
    await #expect(throws: MemoryStore.JobRefused.tooMany) { try await m.addHelper(task: "six", apps: ["Safari"], words: "w", time: "18:00", days: "daily", next: now) }
    #expect(await HelperRequest.cancel("cancel the take over", store: m, calendar: utc()).hasPrefix("I didn't cancel anything"))
    #expect(await HelperRequest.cancel("cancel the Notes take over", store: m, calendar: utc()) == "Cancelled that take over.")
    #expect(await HelperRequest.cancel("cancel all take overs", store: m, calendar: utc()) == "Cancelled all 4 take overs.")
    #expect(await HelperRequest.listLine(store: m, calendar: utc()) == "No take overs are waiting.")
}

private final class Asked: @unchecked Sendable {
    private let lock = NSLock(); private var items: [String] = []
    func add(_ s: String) { lock.withLock { items.append(s) } }
    var all: [String] { lock.withLock { items } }
}

@MainActor private final class Fake {
    var time = at("2026-12-04T18:00")
    var busy: String?
    var free = true, actions = true
    var said: [String] = [], told: [String] = [], started: [HelperPlan] = []
    var duringPause: () -> Void = {}
    func runner(_ m: MemoryStore) -> TimedHelperRunner {
        TimedHelperRunner(store: m, calendar: utc(), world: .init(
            now: { self.time }, busy: { self.busy }, free: { self.free }, warn: { self.said.append($0); return true },
            pause: { self.duringPause() }, installed: { apps }, actionsOn: { self.actions },
            start: { self.started.append($0) }, tell: { self.told.append($0) }, note: { _ in }))
    }
}

private func one(_ m: MemoryStore, days: String = "once", apps a: [String] = ["Safari"]) async throws {
    try await m.addHelper(task: "scroll", apps: a, words: "w", time: "18:00", days: days, next: at("2026-12-04T18:00"))
}

@Test @MainActor func itWarnsWaitsChecksAndRunsOnce() async throws {
    let m = try store(); try await one(m); let f = Fake(); let r = f.runner(m)
    f.time = at("2026-12-04T17:59"); await r.tick()
    #expect(f.said.isEmpty && f.started.isEmpty)
    f.time = at("2026-12-04T18:00"); await r.tick(); await r.tick()
    #expect(f.said == [TimedHelperRunner.heads] && f.started.map(\.task) == ["scroll"])
    #expect(try await m.timedHelpers().isEmpty)
}

@Test @MainActor func busyHandsWaitAndTenMinutesLaterItIsDropped() async throws {
    let m = try store(); try await one(m); let f = Fake(); let r = f.runner(m)
    f.busy = "you were typing"; await r.tick()
    #expect(f.said.isEmpty && f.started.isEmpty)
    // Hands go back on during the warning: it waits, and doesn't repeat the warning for a minute.
    f.busy = nil; f.duringPause = { f.busy = "you were typing" }; await r.tick()
    f.busy = nil; f.time = at("2026-12-04T18:00").addingTimeInterval(30); await r.tick()
    #expect(f.said.count == 1 && f.started.isEmpty)
    f.time = at("2026-12-04T18:11"); await r.tick(); await r.tick()
    #expect(f.started.isEmpty && f.told.count == 1)
    #expect(try await m.timedHelpers().isEmpty)
}

@Test @MainActor func rightShiftDuringTheWarningDropsItAndARepeatingOneMovesOn() async throws {
    let m = try store(); try await one(m, days: "daily"); let f = Fake(); let r = f.runner(m)
    #expect(!r.skip())
    f.duringPause = { _ = r.skip() }; await r.tick()
    #expect(f.started.isEmpty && f.told == ["Okay, I won't do that take over."])
    #expect(try await m.timedHelpers().map(\.next) == [at("2026-12-05T18:00")])
}

@Test @MainActor func aTalkingAssistantOffActionsAndTheDailyLimitHoldItBack() async throws {
    let m = try store(); try await one(m); let f = Fake(); let r = f.runner(m)
    f.free = false; await r.tick()
    #expect(f.started.isEmpty && f.told.isEmpty)
    f.free = true; f.actions = false; await r.tick()
    #expect(f.started.isEmpty && f.told.first?.contains("actions are off") == true)
    f.actions = true
    for _ in 1...10 { #expect(try await m.countHelperRun(now: f.time, calendar: utc())) }
    try await one(m); await r.tick()
    #expect(f.started.isEmpty && f.told.last?.contains("ten have run today") == true)
}

@Test func anyWordingThatSoundsTimedNeitherStartsNorReachesTheModel() {
    for w in ["Take over in about 5 minutes and in Safari scroll down", "Take over at half past six and in Safari scroll down",
              "At about 6 pm, take over and in Safari scroll down", "By 6 pm, take over and in Safari scroll down",
              "Quarter to seven take over and in Safari scroll down", "In a few minutes take over and in Safari scroll down",
              "Around 6 take over and in Safari scroll down", "Later. Take over and in Safari scroll down",
              "On Friday take over and in Safari scroll down", "Take over around noon and in Safari scroll down"] {
        switch read(w) {
        case .now?, nil: Issue.record("\(w) → \(String(describing: read(w)))")
        default: break
        }
    }
    for w in ["Take over and in Safari scroll down and up ten times, waiting five seconds between", "Take over and in TextEdit write hi good morning"] {
        guard case .now? = read(w) else { Issue.record("\(w) → \(String(describing: read(w)))"); continue }
    }
}

@Test func onlyTheWholeWordAllCancelsEverything() async throws {
    let m = try store()
    for t in ["first", "second"] { try await m.addHelper(task: t, apps: ["Safari"], words: "w", time: "18:00", days: "daily", next: at("2026-12-04T18:00")) }
    _ = await HelperRequest.cancel("Can you actually cancel the small take over", store: m, calendar: utc())
    #expect(try await m.timedHelpers().count == 2)
}

@Test func oneCommandStartsHoweverItIsWorded() {
    for w in ["Open Safari and take over and scroll down", "I think you should take over and in Safari scroll down",
              "Please open Safari then take over the scrolling", "How about you take over and in Safari scroll down",
              "When you can, take over and in Safari scroll down", "In Safari take over and scroll down", "I want you to take over in Safari and scroll down"] {
        guard case .now(let p)? = read(w) else { Issue.record("\(w) → \(String(describing: read(w)))"); continue }
        #expect(p.apps == ["Safari"], "\(w) → \(p.apps)")
    }
    for w in ["Open Safari and take over and scroll down at 6 pm", "Open Safari at 6 pm and take over and scroll down", "Take over and in Safari scroll down at 6 pm"] {
        guard case .at(let p, let t)? = read(w) else { Issue.record("\(w) → \(String(describing: read(w)))"); continue }
        #expect(p.apps == ["Safari"] && t.date == at("2026-12-04T18:00"), "\(w) → \(p.apps) \(t.date)")
    }
}

@Test func whatIsNotAnOrderDoesNotStart() {
    for w in ["Don't take over", "Do not take over and in Safari scroll"] { #expect(read(w) == .say(HelperRequest.refused), "\(w) → \(String(describing: read(w)))") }
    for w in ["Sam will take over the Notes project", "I like the takeover in Safari", "Is it okay to take over and in Safari scroll down"] {
        #expect(read(w) == .say(HelperRequest.notSure), "\(w) → \(String(describing: read(w)))")
    }
    guard case .say(let line)? = read("Could you maybe go and take over my Mac") else { Issue.record("no app"); return }
    #expect(line.hasPrefix("Which app"))
    for w in ["Send Alex a message saying I will take over the shift", "Remind me to take over the shift at 6 pm", "Remember that Priya will take over my project",
              "Who will take over the company", "What does take over mean", "Search for the latest company takeover", "Okay, tell Alex I can take over tomorrow",
              "Make a note that Sam will take over", "take the dog over to the park", "Text Alex at 6 pm, take over the shift",
              "Message Alex on WhatsApp that I'll take over"] {
        #expect(read(w) == nil, "\(w) → \(String(describing: read(w)))")
    }
}

/// A time inside the task schedules too. The read-back asks first, so it can be refused; it must never start now.
@Test func aTimeInsideTheTaskIsAskedAboutNeverStarted() {
    switch read("Take over and in TextEdit write call mom at ten") {
    case .at?: break
    default: Issue.record("\(String(describing: read("Take over and in TextEdit write call mom at ten")))")
    }
}
