import Foundation
import Testing
@testable import AlmostHumanCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func store() throws -> MemoryStore {
    try MemoryStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("almost-human-ladder-\(UUID().uuidString)/memory.sqlite"))
}
private func bus(_ m: MemoryStore, tell: WatchTell = .call, mode: WatchMode = .when) async throws -> Watch {
    await m.heard("check my bus on the bus site and call me when it is near my hometown", turn: 1)
    return try await m.addWatch(kind: .screen, what: "check my bus and call me when it is near my hometown", target: "https://example.com/track",
                                question: "is the bus near the hometown?", followUp: "", repeats: false, mode: mode, tell: tell, turn: 1, now: t0)
}

@Test func theLadderRemindsThenCallsThenPauses() {
    #expect(SignInLadder.next(step: .asked, since: t0, now: t0.addingTimeInterval(59)) == .wait)
    #expect(SignInLadder.next(step: .asked, since: t0, now: t0.addingTimeInterval(60)) == .remind)
    #expect(SignInLadder.next(step: .reminded, since: t0, now: t0.addingTimeInterval(59)) == .wait)
    #expect(SignInLadder.next(step: .reminded, since: t0, now: t0.addingTimeInterval(60)) == .call)
    #expect(SignInLadder.next(step: .called, since: t0, now: t0.addingTimeInterval(9999)) == .wait)   // the call's result decides
    #expect(SignInLadder.next(step: .paused, since: t0, now: t0.addingTimeInterval(9999)) == .wait)
}

@Test func aReplyStopsTheLadder() {
    #expect(SignInLadder.next(step: .replied, since: t0, now: t0.addingTimeInterval(9999)) == .wait)
}

@Test func theLadderStartsOnce() async throws {
    let m = try store()
    let w = try await bus(m)
    #expect(try await m.signIn(w.id, step: .asked, at: t0))
    #expect(try await m.signIn(w.id, step: .reminded, at: t0.addingTimeInterval(60)))
    #expect(try await m.signIn(w.id, step: .asked, at: t0.addingTimeInterval(300)) == false)   // already running: not restarted
    let now = try await m.watches()[0]
    #expect(now.signIn?.step == .reminded && now.signIn?.since == t0.addingTimeInterval(60))
}

@Test func signingInClearsThePause() async throws {
    let m = try store()
    let w = try await bus(m)
    _ = try await m.signIn(w.id, step: .asked, at: t0)
    _ = try await m.signIn(w.id, step: .paused, at: t0.addingTimeInterval(200))
    #expect(try await m.watches()[0].paused)
    #expect(try await m.dueWatches(now: t0.addingTimeInterval(9999)).isEmpty)
    #expect(try await m.signedIn(nil)?.id == w.id)
    let after = try await m.watches()[0]
    #expect(!after.paused && after.signIn == nil)
}

@Test func aReportIsCountedAndAOnceWatchEnds() async throws {
    let m = try store()
    let w = try await bus(m, mode: .every)
    try await m.reported(w.id, armed: true, ends: false, now: t0)
    try await m.reported(w.id, armed: false, ends: false, now: t0)
    let r = try await m.watches()[0]
    #expect(r.reports == 2 && !r.armed && r.lastCall == t0)
    try await m.reported(w.id, armed: true, ends: true, now: t0)
    #expect(try await m.watches().isEmpty)
}

@Test func anAnswerOnTheMacGoesToTheWatchBeingAsked() async throws {
    let m = try store()
    let a = try await bus(m, mode: .every)
    await m.heard("watch the gold price every 5 minutes", turn: 2)
    let b = try await m.addWatch(kind: .web, what: "watch the gold price every 5 minutes", target: "https://example.com/gold", question: "gold price",
                                 followUp: "", repeats: false, mode: .every, turn: 2, now: t0)
    try await m.asked(a.id, at: t0)
    try await m.asked(b.id, at: t0.addingTimeInterval(10))
    #expect(try await m.answer(nil, keep: false)?.id == b.id)          // the one asked last
    #expect(try await m.watches().map(\.id) == [a.id])
    #expect(try await m.answer(nil, keep: true)?.id == a.id)
    #expect(try await m.watches()[0].asking == nil)
    #expect(try await m.answer(nil, keep: true) == nil)                // nothing is being asked
}

@Test func noAnswerInTenMinutesTakesTheDefault() async throws {
    let m = try store()
    let every = try await bus(m, mode: .every)
    await m.heard("call me when bitcoin is below 46,000", turn: 2)
    let when = try await m.addWatch(kind: .web, what: "call me when bitcoin is below 46,000", target: "https://example.com/btc", question: "below 46,000?",
                                    followUp: "", repeats: false, mode: .when, turn: 2, now: t0)
    try await m.asked(every.id, at: t0)
    try await m.asked(when.id, at: t0)
    #expect(try await m.expireAnswers(now: t0.addingTimeInterval(599)).isEmpty)
    let done = try await m.expireAnswers(now: t0.addingTimeInterval(600))
    #expect(Set(done.map(\.answer)) == [.keep, .stop])
    #expect(try await m.watches().map(\.id) == [every.id])             // the "when" watch stopped, the "every" one goes on
    #expect(try await m.watches()[0].asking == nil)
}

@Test func threeMissedCallsPauseTheWatch() async throws {
    let m = try store()
    let w = try await bus(m, mode: .every)
    #expect(try await m.callResult(w.id, pickedUp: false) == false)
    #expect(try await m.callResult(w.id, pickedUp: false) == false)
    #expect(try await m.callResult(w.id, pickedUp: false))
    let p = try await m.watches()[0]
    #expect(p.paused && p.why == "missed" && p.missed == 3)
    #expect(try await m.resume("", id: w.id).count == 1)
    let r = try await m.watches()[0]
    #expect(!r.paused && r.why.isEmpty && r.missed == 0)
}

@Test func aPickedUpCallResetsTheMissedCount() async throws {
    let m = try store()
    let w = try await bus(m, mode: .every)
    _ = try await m.callResult(w.id, pickedUp: false)
    _ = try await m.callResult(w.id, pickedUp: false)
    _ = try await m.callResult(w.id, pickedUp: true)
    #expect(try await m.callResult(w.id, pickedUp: false) == false)
    #expect(try await m.watches()[0].missed == 1)
}

@Test func callsNeverPlacedAreNotCountedAsMissed() {
    #expect(!WatchRoute.countsAsMissed(.notPlaced) && WatchRoute.countsAsMissed(.missed))
}
