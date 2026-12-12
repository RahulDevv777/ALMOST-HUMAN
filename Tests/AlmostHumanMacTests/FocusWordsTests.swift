import Foundation
import Testing
import AlmostHumanCore
@testable import AlmostHumanMac

// Focus words must never be taken for a stop word (the locked coordinator would swallow them) or start a take over.
@Test func focusWordsTripNothingElse() {
    for words in ["focus for 25 minutes", "start focus mode", "stop focus", "end focus mode", "add videos to my distractions",
                  "add videos as a distraction", "add videos as my distraction in distraction list",
                  "then what is on my distraction list",
                  "remove videos from my distractions", "what are my distractions"] {
        #expect(FocusRequest.read(words) != nil, "\(words)")
        #expect(ControlWord.detect(words, awaitingAnswer: false) == nil, "\(words)")
        #expect(HelperRequest.read(words, installed: ["Safari"], now: Date(), calendar: .current) == nil, "\(words)")
    }
}
