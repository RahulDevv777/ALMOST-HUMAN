import Testing
import AlmostHumanCore
@testable import AlmostHumanMac

@Test func everyVoiceTheOwnerCanPickIsOneTheEngineHas() {
    #expect((VoiceChoice.feminine + VoiceChoice.masculine).allSatisfy { KokoroSynthesizer.voices.contains($0) })
}
