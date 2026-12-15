import Foundation
import Testing
@testable import AlmostHumanCore

@Test(arguments: ["So add a reminder saying that", "Add a reminder saying", "remind me to", "Set a reminder for…"])
func aReminderThatBrokeOffIsAskedAbout(_ words: String) {
    #expect(BrokenOff.question(words) != nil)
}

@Test(arguments: ["Add a reminder saying call Alex", "Remind me about that", "remind me to drink water",
                  "What should I set a reminder for?", "What was I saying", "Move that reminder to Friday"])
func aWholeRequestIsNotStopped(_ words: String) {
    #expect(BrokenOff.question(words) == nil)
}

@Test func onlyATimerRingsWithoutAModel() {
    #expect(JobRunner.timerLine("Tell me the one-minute timer is up") != nil)
    #expect(JobRunner.timerLine("Check the weather") == nil)
}

// 2026-12-15: asked to watch for a file, a made-up https://localhost page was saved as the watch.
@Test func aMadeUpLocalPageIsNotWatched() async throws {
    let m = try MemoryStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("watch-\(UUID().uuidString).sqlite"))
    await m.heard("watch my screen and tell me when a file appears", turn: 1)
    await #expect(throws: WatchRefused.badTarget) {
        try await m.addWatch(kind: .screen, what: "a file appears", target: "https://localhost", question: "Has a file appeared?",
                             followUp: "", repeats: false, onlyNew: true, everyMinutes: nil, mode: .when, tell: WatchTell(text: "mac"),
                             afterMinutes: nil, turn: 1, now: Date())
    }
}
