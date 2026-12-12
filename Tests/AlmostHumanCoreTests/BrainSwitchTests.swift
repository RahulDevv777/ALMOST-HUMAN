import Foundation
import Testing
@testable import AlmostHumanCore

@Test func theOwnerCanSendHerToTheLocalBrainInManyWays() {
    for said in ["Switch to your local brain.", "Almost Human, switch to your offline brain", "Hey Almost Human switch to your local mode",
                 "switch to local model", "Please go offline", "So Almost Human, I want you to use your offline brain",
                 "I want you to switch to your local brain", "I wanted to switch to your local brain", "use your local brain", "Switch to offline mode.",
                 "so Almost Human, change to your local brain please", "could you switch to the local mode", "go local", "Switch to on-device mode"] {
        #expect(BrainSwitch.read(said) == .local, "\(said)")
    }
}

@Test func andBackOnline() {
    for said in ["Switch back to online", "Almost Human go back online", "switch to your online brain", "use Nemotron",
                 "switch to NVIDIA", "go online", "switch back to your normal brain", "back online",
                 "so i wanted to switch to your online brain main brain", "I want you to switch to your online brain",
                 "I want you to use your main brain", "I want you to switch back to the online branding.", "I wanted to switch back to your online brand.", "can you go back online", "let's switch to the online brain"] {
        #expect(BrainSwitch.read(said) == .online, "\(said)")
    }
}

@Test func questionsAndOtherRequestsAreNotSwitches() {
    for said in ["What is a local model?", "Which brain are you using?", "Can you explain what offline mode means",
                 "Open the local news", "Is the internet offline?", "Tell me about switching to Linux",
                 "Switch to my calendar", "I want you to open the local news", "So I want to know about your offline brain", "Go to the main page", "use the normal pasta recipe"] {
        #expect(BrainSwitch.read(said) == nil, "\(said)")
    }
}
