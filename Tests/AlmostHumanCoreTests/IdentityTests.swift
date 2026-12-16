import Foundation
import Testing
@testable import AlmostHumanCore

@Test func theOwnerNamesTheAssistantAndPicksHeSheOrThey() {
    var s = PersonaSettings(); s.name = "Kai"; s.pronoun = .he
    let p = Persona.systemPrompt(s, ownerName: "Sam", platform: "", voice: true)
    #expect(p.contains("You are Kai") && p.contains("he/him") && p.contains("\"Hey Kai\""))
    s.pronoun = .she
    #expect(Persona.systemPrompt(s, ownerName: "Sam", platform: "", voice: true).contains("she/her"))
    s.pronoun = .they
    #expect(Persona.systemPrompt(s, ownerName: "Sam", platform: "", voice: true).contains("they/them"))
}

@Test func untilNamedItIsCalledAlmostHuman() {
    let s = PersonaSettings()
    #expect(s.displayName == "Almost Human" && s.name.isEmpty && !s.introduced && s.pronoun == .they)
    #expect(Persona.systemPrompt(s, ownerName: "Sam", platform: "", voice: true).contains("You are Almost Human"))
}

@Test func aNameFromBeforeTheIntroductionIsClearedSoTheOwnerChoosesOne() throws {
    let old = try JSONDecoder().decode(PersonaSettings.self, from: Data(#"{"name":"Old","addressAs":"boss"}"#.utf8))
    #expect(old.name.isEmpty && !old.introduced && old.addressAs == "boss")
    let chosen = try JSONDecoder().decode(PersonaSettings.self, from: Data(#"{"name":"Kai","introduced":true,"pronoun":"he"}"#.utf8))
    #expect(chosen.name == "Kai" && chosen.pronoun == .he)
}

@Test func butlerAndCommanderAreGoneButAnOldFileStillLoads() throws {
    let v = try JSONDecoder().decode(VoiceSettings.self, from: Data(#"{"voice":"bm_george","speed":0.95,"look":"butler"}"#.utf8))
    #expect(v.voice == "bm_george" && v.speed == 0.95)
}

@Test func voicesAreGroupedByHowTheySound() {
    #expect(VoiceChoice.feminine.allSatisfy { !VoiceChoice.isMasculine($0) } && VoiceChoice.masculine.allSatisfy(VoiceChoice.isMasculine))
    #expect(VoiceChoice.title("bm_george") == "George (UK)" && VoiceChoice.title("af_heart") == "Heart (US)")
}

@Test func wordsInANameDropPunctuation() {
    #expect(Called.words("Mr. Wick") == ["mr", "wick"] && Called.words("  Kai!! ").elementsEqual(["kai"]))
}

/// A web search task is researched quickly first and then shown, not clicked through a site step by step (2026-12-16:
/// "find the cheapest laptop" took 13 steps).
@Test func webFindingIsResearchedFirstThenShown() {
    let p = Persona.systemPrompt(PersonaSettings(), ownerName: "Sam", platform: "", voice: true)
    #expect(p.contains("not by clicking through a site one step at a time"))
    #expect(p.contains("open the best result in Safari"))
}

/// Speech-to-text mishears; a spoken request is read for what it sounds like and fits (2026-12-16: "1 TB" came as
/// "one TV" and she searched for TVs).
@Test func aMisheardWordIsReadForWhatFits() {
    let spoken = Persona.systemPrompt(PersonaSettings(), ownerName: "Sam", platform: "", voice: true)
    #expect(spoken.contains("sometimes mishears a word"))
    #expect(spoken.contains("1 TB SSD"))
    #expect(!Persona.systemPrompt(PersonaSettings(), ownerName: "Sam", platform: "", voice: false).contains("mishears"))
}
