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

// 2026-12-15: noise words from the owner's log (shapes kept, words made up) were taken as requests.
@Test(arguments: ["- Loud.", "- Round. - Round.", "- What's that?", "–  I'm gonna go.", "Sunny day. He is a sunny day. He is a sunny day.",
                  "Thanks for watching!", "Please subscribe to the channel", ""])
func noiseWordsAreDropped(_ heard: String) {
    #expect(Overheard.isNoise(heard))
}

@Test(arguments: ["Set a reminder for 6 pm.", "Okay okay close the tab", "No, no, no. Open Safari.", "Open Notes and type hello",
                  "What is 18 percent of 2350?", "Send it.", "x-ray the photo", "Delete it. Delete it now.", "Go back. Go back."])
func realRequestsAreKept(_ heard: String) {
    #expect(!Overheard.isNoise(heard))
}

@Test func gotItPlaysOnlyForRealWords() {
    #expect(GotIt.should(heard: "Open Notes"))
    #expect(!GotIt.should(heard: ""))
    #expect(!GotIt.should(heard: "- Loud."))
}
