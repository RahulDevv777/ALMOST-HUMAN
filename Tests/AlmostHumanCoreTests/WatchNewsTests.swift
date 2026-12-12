import Foundation
import Testing
@testable import AlmostHumanCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

@Test func onlyTheNewestReportOfAWatchWaits() {
    var n = WatchNews()
    for p in 1...5 { n.add(23, "Bitcoin, $48,10\(p).") }
    #expect(n.next(existing: [23])?.line == "Bitcoin, $48,105.")
    #expect(n.next(existing: [23]) == nil)
}

@Test func aStoppedWatchsReportIsNeverSaid() {
    var n = WatchNews()
    n.add(23, "Bitcoin, $48,105.")
    n.add(26, "Gold, ₹12,626 a gram.")
    #expect(n.next(existing: [26])?.id == 26)
    #expect(n.next(existing: [26]) == nil)
    #expect(n.isEmpty)
}

@Test func reportsWaitInTheOrderTheyCame() {
    var n = WatchNews()
    n.add(1, "a"); n.add(2, "b"); n.add(1, "c")
    #expect(n.next(existing: [1, 2])?.line == "b")
    #expect(n.next(existing: [1, 2])?.line == "c")
}

@Test func aMacReportIsOneShortSentence() {
    #expect(WatchReport.short("Bitcoin is at $48,185.96, up 3.8 percent. The 24-hour range is $47,511 to $50,990.") == "Bitcoin is at $48,185.96, up 3.8 percent.")
    #expect(WatchReport.short("24K Gold at ₹12,626/gram") == "24K Gold at ₹12,626/gram.")
    #expect(WatchReport.short(String(repeating: "word ", count: 80)).count <= 161)
}

@Test func aWaitingStatusUpdateGoesStaleQuickly() {
    var n = WatchNews()
    n.add(33, "Gold's at 12,626 rupees a gram.", at: t0, keep: false)
    #expect(n.next(existing: [33], now: t0.addingTimeInterval(WatchNews.fresh + 1)) == nil)
}

@Test func aWaitingAlertIsKept() {
    var n = WatchNews()
    n.add(7, "Bitcoin just went below 46,000 dollars.", at: t0, keep: true)
    #expect(n.next(existing: [7], now: t0.addingTimeInterval(3600))?.id == 7)
}

@Test func closingAssistantDropsWaitingStatusUpdates() {
    var n = WatchNews()
    n.add(33, "gold", at: t0, keep: false); n.add(7, "alert", at: t0, keep: true)
    n.dropStatus()
    #expect(n.next(existing: [33, 7], now: t0)?.id == 7)
    #expect(n.isEmpty)
}
