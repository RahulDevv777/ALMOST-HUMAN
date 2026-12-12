import Foundation
import Testing
@testable import AlmostHumanCore

@Test func parsesAndReencodesSorted() throws {
    let v = try JSONValue(parsing: #"{"b":[1,2.5,true,null],"a":"x"}"#)
    #expect(v["a"]?.stringValue == "x")
    #expect(v.encoded() == #"{"a":"x","b":[1,2.5,true,null]}"#)
}

@Test func intValueOnlyForWholeNumbers() {
    #expect(JSONValue.number(3).intValue == 3)
    #expect(JSONValue.number(3.2).intValue == nil)
}

@Test func badJSONThrows() {
    #expect(throws: (any Error).self) { try JSONValue(parsing: "{oops") }
}
