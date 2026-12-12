import Foundation
import Testing
@testable import AlmostHumanCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func store() throws -> MemoryStore {
    try MemoryStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("almost-human-trouble-\(UUID().uuidString)/memory.sqlite"))
}

@Test func aFailedCheckTriesAnotherWaySoonThenSafariThenTellsOnce() {
    #expect(WatchTrouble.next(fails: 1, kind: .web) == .retrySoon)
    #expect(WatchTrouble.next(fails: 2, kind: .web) == .moveToSafari)
    #expect(WatchTrouble.next(fails: 2, kind: .screen) == .retrySoon)
    #expect(WatchTrouble.next(fails: 2, kind: .mail) == .retrySoon)
    #expect(WatchTrouble.next(fails: 3, kind: .web) == .tellOnce)
    #expect(WatchTrouble.next(fails: 4, kind: .web) == .keepTrying)
    #expect(WatchTrouble.next(fails: 9, kind: .mail) == .keepTrying)
}

@Test func failuresAreCountedAndAGoodReadClearsThem() async throws {
    let m = try store()
    await m.heard("after one minute call me with the gold price", turn: 1)
    let w = try await m.addWatch(kind: .web, what: "after one minute call me with the gold price", target: "https://example.com/gold", question: "",
                                 followUp: "", repeats: false, mode: .once, tell: .call, afterMinutes: 1, turn: 1, now: t0)
    #expect(try await m.checkFailed(w.id, now: t0) == 1)
    #expect(try await m.watches()[0].nextCheck == t0.addingTimeInterval(WatchTrouble.soon))
    #expect(try await m.checkFailed(w.id, now: t0) == 2)
    try await m.checkWorked(w.id)
    #expect(try await m.watches()[0].fails == 0)
}

@Test func theQuestionIsAskedAtMostEveryTenMinutes() {
    #expect(WatchRoute.asks(mode: .every, reportNumber: 2, lastAsked: nil, now: t0))
    #expect(!WatchRoute.asks(mode: .every, reportNumber: 3, lastAsked: t0, now: t0.addingTimeInterval(30)))
    #expect(WatchRoute.asks(mode: .every, reportNumber: 9, lastAsked: t0, now: t0.addingTimeInterval(600)))
    #expect(!WatchRoute.asks(mode: .every, reportNumber: 1, lastAsked: nil, now: t0))
}

@Test func askingIsRemembered() async throws {
    let m = try store()
    await m.heard("every 30 seconds tell me the bitcoin price", turn: 1)
    let w = try await m.addWatch(kind: .web, what: "every 30 seconds tell me the bitcoin price", target: "https://example.com/btc", question: "",
                                 followUp: "", repeats: false, everyMinutes: 0.5, mode: .every, turn: 1, now: t0)
    try await m.askedNow(w.id, at: t0)
    #expect(try await m.watches()[0].lastAsked == t0)
}
