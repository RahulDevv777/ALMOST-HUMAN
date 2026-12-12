import Foundation
import Testing
@testable import AlmostHumanCore

@Test func onlyLinesNeverSeenBeforeCountAsNew() {
    var seen = AppLines()
    #expect(seen.fresh(["Alex", "Hi, 1:17 AM", "Sam", "See you, 9 December"]) == nil)   // first look: just remembered
    #expect(seen.fresh(["Alex", "Hi, 1:17 AM", "Sam"]) == [])                           // a line cut off is not news
    #expect(seen.fresh(["Alex", "Hi hello, 2:01 AM", "Hi, 1:17 AM", "Sam", "See you, 9 December"]) == ["Hi hello, 2:01 AM"])
    #expect(seen.fresh(["Alex", "Hi hello, 2:01 AM"]) == [])
}

@Test func blankAndRepeatedLinesAreIgnored() {
    var seen = AppLines()
    _ = seen.fresh(["a"])
    #expect(seen.fresh(["  ", "b", "b", "a"]) == ["b"])
}
