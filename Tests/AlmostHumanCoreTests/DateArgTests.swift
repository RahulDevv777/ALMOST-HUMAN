import Foundation
import Testing
@testable import AlmostHumanCore

private let ist = TimeZone(identifier: "Asia/Kolkata")!
private func utc(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

@Test func parsesIsoDatesInOwnersZone() {
    #expect(DateArg.parse("2026-12-03T15:00", timeZone: ist) == utc("2026-12-03T09:30:00Z"))
    #expect(DateArg.parse("2026-12-03T15:00:30", timeZone: ist) == utc("2026-12-03T09:30:30Z"))
    #expect(DateArg.parse("2026-12-03 15:00", timeZone: ist) == utc("2026-12-03T09:30:00Z"))
    #expect(DateArg.parse("2026-12-03T15:00+01:00", timeZone: ist) == utc("2026-12-03T14:00:00Z"))
    #expect(DateArg.parse("2026-12-03T15:00:00Z", timeZone: ist) == utc("2026-12-03T15:00:00Z"))
    #expect(DateArg.parse("2026-12-03", timeZone: ist) == utc("2026-12-02T18:30:00Z"))
}

@Test func rejectsVagueDates() {
    for s in ["tomorrow", "next friday at 3", "3pm", "", "2026-13-40T99:00", "03/12/2026"] {
        #expect(DateArg.parse(s, timeZone: ist) == nil, "\(s)")
    }
}
