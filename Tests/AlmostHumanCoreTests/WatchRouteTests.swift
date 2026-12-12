import Testing
@testable import AlmostHumanCore

@Test func aOnceWatchReportsAndEnds() {
    let r = WatchRoute.report(mode: .once, armed: true, verdictYes: false, isNew: false)
    #expect(r.report && r.ends)
}

@Test func anEveryWatchReportsEachTime() {
    for _ in 0..<3 { let r = WatchRoute.report(mode: .every, armed: true, verdictYes: false, isNew: false); #expect(r.report && !r.ends) }
}

@Test func aWhenWatchRingsAgainOnlyAfterItWasFalse() {
    var armed = true, out: [Bool] = []
    for yes in [true, true, false, true] {
        let r = WatchRoute.report(mode: .when, armed: armed, verdictYes: yes, isNew: false)
        out.append(r.report); armed = r.armed
        #expect(!r.ends)
    }
    #expect(out == [true, false, false, true])
}

@Test func aNewWatchReportsOnlyNewThings() {
    #expect(WatchRoute.report(mode: .new, armed: true, verdictYes: false, isNew: true).report)
    #expect(!WatchRoute.report(mode: .new, armed: true, verdictYes: true, isNew: false).report)
}

@Test func theQuestionComesFromTheSecondReport() {
    #expect(!WatchRoute.asks(mode: .every, reportNumber: 1) && WatchRoute.asks(mode: .every, reportNumber: 2))
    #expect(!WatchRoute.asks(mode: .new, reportNumber: 1) && WatchRoute.asks(mode: .new, reportNumber: 3))
    #expect(WatchRoute.asks(mode: .when, reportNumber: 1))
    #expect(!WatchRoute.asks(mode: .once, reportNumber: 1) && !WatchRoute.asks(mode: .once, reportNumber: 2))
}

@Test func aCallOnlyWatchIsNeverToldOnTheMac() {
    for mode in WatchMode.allCases { for first in [true, false] {
        #expect(!WatchRoute.channels(.call, firstLook: first, mode: mode).contains(.mac))
    } }
    #expect(WatchRoute.channels(.mac, firstLook: false, mode: .new) == .mac)
    #expect(WatchRoute.channels([.call, .mac], firstLook: false, mode: .when) == [.call, .mac])
}

@Test func aFirstLookWithNothingYetDoesNotRing() {
    #expect(WatchRoute.channels(.call, firstLook: true, mode: .when).isEmpty)
    #expect(WatchRoute.channels(.call, firstLook: true, mode: .new).isEmpty)
    #expect(WatchRoute.channels(.call, firstLook: true, mode: .every) == .call)
    #expect(WatchRoute.channels(.mac, firstLook: true, mode: .new) == .mac)
}

@Test func threeMissedCallsPause() {
    #expect(!WatchRoute.afterMissedCall(missed: 2) && WatchRoute.afterMissedCall(missed: 3))
}
