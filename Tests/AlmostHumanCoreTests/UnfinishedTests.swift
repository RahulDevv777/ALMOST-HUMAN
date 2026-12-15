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
    #expect(SameThing.same("Water the plants", "I need to water the plants at 5 pm", timed: true))
    #expect(SameThing.same("Dentist appointment", "Dentist", timed: true))
    #expect(SameThing.same("Milk", "milk", timed: false))
    #expect(!SameThing.same("Call mom", "Call dad", timed: true))
    #expect(!SameThing.same("Pay rent", "Pay electricity bill", timed: true))
    // Audit 2026-12-15, finding 2: without a time, a bigger ask is not swallowed by a smaller one already there.
    #expect(!SameThing.same("Buy milk", "buy milk and eggs", timed: false))
}
