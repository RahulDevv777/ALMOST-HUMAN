import Foundation
import Testing
@testable import AlmostHumanCore

@Test func promptCarriesSettings() {
    var s = PersonaSettings(); s.addressAs = "boss"
    let p = Persona.systemPrompt(s, ownerName: "Alex", platform: "This is a Mac.", voice: true)
    #expect(p.contains("Almost Human") && p.contains("boss") && p.contains("This is a Mac."))
    #expect(p.lowercased().contains("markdown"))
    #expect(!Persona.systemPrompt(s, ownerName: "Alex", platform: "", voice: false).lowercased().contains("markdown"))
    #expect(Persona.systemPrompt(PersonaSettings(), ownerName: "Alex", platform: "", voice: false).contains("Alex"))
}

@Test func stateBlockFormat() {
    let d = ISO8601DateFormatter().date(from: "2026-12-02T08:35:00Z")!
    #expect(StateBlock.render(now: d, timeZone: TimeZone(identifier: "Asia/Kolkata")!, frontApp: "Safari", actionsEnabled: true)
        == "<state>\ntime: Wednesday 2 December 2026, 14:05 (Asia/Kolkata, UTC+05:30)\nfront app: Safari\nactions: on\n</state>")
    #expect(StateBlock.render(now: d, timeZone: TimeZone(identifier: "UTC")!, frontApp: nil, actionsEnabled: false, extra: ["memory: none"])
        == "<state>\ntime: Wednesday 2 December 2026, 08:35 (GMT, UTC+00:00)\nactions: off\nmemory: none\n</state>")
}

@Test func controlWordsOnlyWholeUtterance() {
    #expect(ControlWord.detect("Stop.", awaitingAnswer: false) == .stop)
    #expect(ControlWord.detect("Hey Almost Human, yes please", awaitingAnswer: true) == .yes)
    #expect(ControlWord.detect("yes", awaitingAnswer: false) == nil)
    #expect(ControlWord.detect("no, send it to Priya instead", awaitingAnswer: true) == nil)
    #expect(ControlWord.detect("cancel", awaitingAnswer: true) == .no)
    #expect(ControlWord.detect("cancel", awaitingAnswer: false) == .stop)
}

@Test func speechCleaningAndChunking() {
    #expect(SpeechText.clean("**Done.** See [the doc](https://x.y) or https://a.b/c") == "Done. See the doc or the link")
    #expect(SpeechText.clean("# Title\n- one\n2. two") == "Title one two")
    var c = SentenceChunker()
    #expect(c.push("Dr. Rao paid 3.5 lakh. Next") == ["Dr. Rao paid 3.5 lakh."])
    #expect(c.push(" one! And") == ["Next one!"])
    #expect(c.flush() == "And")
    #expect(c.flush() == nil)
}

@Test func sheChatsLikeAFriendAndStartsAgainWhenTheOwnerIsLost() {
    let p = Persona.systemPrompt(PersonaSettings(), ownerName: "Alex", platform: "", voice: true)
    #expect(p.contains("chat back like a friend"))
    #expect(p.contains("never repeat it in the same words"))
    #expect(TutorLevel.caveman.style.contains("knows nothing at all"))
}

@Test func spokenRepliesAreToldToSoundLikeTalking() {
    let spoken = Persona.systemPrompt(PersonaSettings(), ownerName: "Alex", platform: "", voice: true)
    #expect(spoken.contains("never report like a machine"))
    #expect(!Persona.systemPrompt(PersonaSettings(), ownerName: "Alex", platform: "", voice: false).contains("never report like a machine"))
}

// Owner, 2026-12-15: "it should talk like a real human, not like a coding bot. There should be an ending phrase."
@Test(arguments: [("Certainly!", ""), ("Sure, I can help with that.", ""), ("Task completed successfully.", "Done."),
                  ("Let me check that for you.", ""), ("As an AI, I don't have feelings.", "I don't have feelings."),
                  ("Done, it's in your calendar.", "Done, it's in your calendar."), ("Of course you can.", "Of course you can.")])
func machineLinesBecomeHuman(_ said: String, _ spoken: String) {
    #expect(SpeechText.clean(said) == spoken)
}

@Test func sheReportsBackLikeAnAssistantAndDoesNotAskTwice() {
    let p = Persona.systemPrompt(PersonaSettings(), ownerName: "Alex", platform: "", voice: true)
    #expect(p.contains("Anything else?"))
    #expect(p.contains("the app itself asks"))
    #expect(p.contains("Saying what?"))
    #expect(!p.contains("is a draft until"))
}

@Test func whenTwoThingsFitSheAsksWhichInsteadOfTryingKeys() {
    let p = Persona.systemPrompt(PersonaSettings(), ownerName: "Alex", platform: "", voice: true)
    #expect(p.contains("The web page, or your last note?"))
    #expect(p.contains("Never press shortcuts one after another"))
}
