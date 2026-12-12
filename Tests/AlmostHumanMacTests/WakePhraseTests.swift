import Testing
import AlmostHumanCore
@testable import AlmostHumanMac

@Test func theWakeNameIsWhateverTheOwnerChose() {
    #expect(WakePhrase.matches("Hey Kai, what's up", name: "Kai"))
    #expect(WakePhrase.matches("Okay Kai open safari", name: "kai"))
    #expect(!WakePhrase.matches("Hey Almost Human, what's up", name: "Kai"))
}

@Test func aNameOfSeveralWordsWorks() {
    #expect(WakePhrase.matches("hey almost human what time is it"))
    #expect(WakePhrase.matches("Hey Mr. Wick", name: "Mr Wick"))
    #expect(!WakePhrase.matches("hey mister", name: "Mr Wick"))
}

@Test func nameAloneDoesNotMatch() {
    #expect(!WakePhrase.matches("Kai Havertz scored", name: "Kai"))
    #expect(!WakePhrase.matches("they said kai", name: "Kai"))
}

@Test func greetingsWithoutTheNameDoNotMatch() {
    #expect(!WakePhrase.matches("hey there"))
    #expect(!WakePhrase.matches("hey", name: "Kai"))
}
