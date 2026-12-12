import Foundation
import Testing
@testable import AlmostHumanCore

private let says = ["Java is a way to talk to a computer.", "You write words. A helper turns them into computer talk.", "Then the computer does what you said."]

@Test func theSentenceBeingSaidIsFoundInTheClip() {
    let clip = says[0] + " " + says[1]
    #expect(BoardSync.sentence(in: clip, at: 0.05) == says[0])
    #expect(BoardSync.sentence(in: clip, at: 0.5) == "You write words.")
    #expect(BoardSync.sentence(in: clip, at: 0.99) == "A helper turns them into computer talk.")
}

@Test func whatSheSaysIsMatchedToItsPart() {
    #expect(BoardSync.part(for: "A helper turns them into computer talk.", says: says) == 1)
    #expect(BoardSync.part(for: "Then the computer does what you said.", says: says) == 2)
    #expect(BoardSync.part(for: "Ready for the next one?", says: says) == nil)
    // Never goes back to an earlier part.
    #expect(BoardSync.part(for: "Java is a way to talk to a computer.", says: says, from: 1) == nil)
}
