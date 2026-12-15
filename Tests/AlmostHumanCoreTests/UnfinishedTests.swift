import Testing
@testable import AlmostHumanCore

// 2026-12-15: she acted on half a request ("set a reminder", "add a reminder saying that") before the owner finished.
@Test(arguments: ["Add a reminder saying that.", "Open Safari and", "Set a reminder to", "Send a message to Alex saying",
                  "So I wanted to, um,", "Remind me about the", "Make a note called", "Search the web for…", "Open my"])
func halfRequestsWaitForTheRest(_ heard: String) {
    #expect(Unfinished.looks(heard))
}

@Test(arguments: ["Open Notes.", "What's the time?", "Set a reminder for 6 pm.", "Turn it on.", "What's it about?",
                  "Delete that.", "Close the tab", "Send it.", "Do it like that.", "Play some music", "Go back.", "Is that it?",
                  "What do you mean by inflation?", "Okay, go back to the top"])
func finishedRequestsGoAtOnce(_ heard: String) {
    #expect(!Unfinished.looks(heard))
}

@Test func sameThingWordedDifferently() {
    #expect(SameThing.same("Wake me up", "I have to wake up at 6 pm"))
    #expect(SameThing.same("Buy milk", "milk"))
    #expect(SameThing.same("Dentist appointment", "Dentist"))
    #expect(!SameThing.same("Call mom", "Call dad"))
    #expect(!SameThing.same("Pay rent", "Pay electricity bill"))
}
