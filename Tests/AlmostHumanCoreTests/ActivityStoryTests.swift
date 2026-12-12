import Foundation
import Testing
@testable import AlmostHumanCore

private func tool(_ id: Int64, _ turn: Int, _ name: String, _ r: HistoryRow.Result = .worked) -> HistoryRow {
    HistoryRow(id: id, at: Date(timeIntervalSince1970: Double(id)), title: "", result: r, turn: turn, tool: name, note: nil)
}
private func note(_ id: Int64, _ text: String) -> HistoryRow {
    HistoryRow(id: id, at: Date(timeIntervalSince1970: Double(id)), title: "", result: .note, turn: 0, tool: nil, note: text)
}

@Test func oneRequestIsOneLine() {
    // Newest first, as the log gives them.
    let m = ActivityStory.moments([tool(3, 10, "operate"), tool(2, 10, "operate"), tool(1, 10, "open")])
    #expect(m.count == 1)
    #expect(m[0].title == "Opened something, then worked in an app")
    #expect(m[0].steps == 3 && m[0].result == .worked)
    #expect(m[0].at == Date(timeIntervalSince1970: 1))
}

@Test func aFailedStepMarksTheRequestFailed() {
    let m = ActivityStory.moments([tool(2, 4, "web_search", .failed), tool(1, 4, "web_search")])
    #expect(m.map(\.result) == [.failed])
    #expect(m[0].title == "Searched the web")
}

@Test func backgroundNoiseIsHiddenAndWhatMattersStays() {
    let m = ActivityStory.moments([
        note(9, "watch checked in the app"), note(8, "helper timing listening"), note(7, "watch fired"),
        note(6, "evening reminder"), note(5, "phone: ringing you"), note(4, "agent tool"),
    ])
    #expect(m.map(\.title) == ["A watch saw what you asked for", "Told you what's still pending", "Called your phone"])
}

@Test func separateRequestsStaySeparateNewestFirst() {
    let m = ActivityStory.moments([tool(4, 2, "draw"), tool(3, 1, "connected_swiggy_search_menu"), tool(2, 1, "memory")])
    #expect(m.map(\.title) == ["Drew on the board", "Remembered something, then used a connected service"])
}

@Test func anUnknownActionStillReadsPlainly() {
    #expect(ActivityStory.moments([tool(1, 1, "brand_new_tool")]).map(\.title) == ["Used brand new tool"])
}

@Test func momentsAreNewestFirstByWhenTheyStarted() {
    let m = ActivityStory.moments([tool(9, 1, "draw"), tool(8, 1, "draw"), tool(7, 2, "memory"), tool(2, 1, "open")])
    // Request 1 started at 2 (its steps spread over time); request 2 started at 7.
    #expect(m.map(\.title) == ["Remembered something", "Opened something, then drew on the board"])
}
