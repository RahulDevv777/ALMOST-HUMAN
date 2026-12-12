import Foundation
import Testing
@testable import AlmostHumanCore

private final class Said: @unchecked Sendable {
    var text = ""
    func take(_ e: TurnEvent) { if case .text(let t) = e { text += t } }
}

@Test func talkNotMeantForHerIsNeverSaid() {
    let s = Said()
    let g = Overheard(s.take)
    for c in ["[not", " for", " me]"] { g.pass(.text(c)) }
    g.finish()
    #expect(s.text.isEmpty)
    #expect(g.swallowed)
}

@Test func anOrdinaryReplyIsSaidWhole() {
    let s = Said()
    let g = Overheard(s.take)
    for c in ["Gold's", " at 12,626", " rupees."] { g.pass(.text(c)) }
    g.finish()
    #expect(s.text == "Gold's at 12,626 rupees.")
    #expect(!g.swallowed)
}

@Test func aReplyStartingWithABracketIsStillSaid() {
    let s = Said()
    let g = Overheard(s.take)
    g.pass(.text("[")); g.pass(.text("1] done"))
    g.finish()
    #expect(s.text == "[1] done")
}

@Test func herInstructionsCarryTheRule() {
    #expect(Persona.systemPrompt(PersonaSettings(), ownerName: "Sam", platform: "", voice: true).contains(Overheard.marker))
}
