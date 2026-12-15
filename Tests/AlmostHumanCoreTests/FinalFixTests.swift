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

@Test(arguments: ["Set a reminder", "can you set a reminder for me", "Add a new reminder please.", "I want you to create a reminder"])
func aBareReminderRequestIsAskedWhatItShouldSay(_ s: String) { #expect(BrokenOff.question(s) == "Sure. What should the reminder say?") }

@Test(arguments: ["set a reminder to call Alex at 5", "what is a reminder?", "delete the reminder"])
func aWholeReminderRequestIsNotAskedAgain(_ s: String) { #expect(BrokenOff.question(s) == nil) }

@Test func aNameEndingInASpaceIsPointedOut() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sp-\(UUID().uuidString)").path
    try FileManager.default.createDirectory(atPath: dir + "/Shop App ", withIntermediateDirectories: true)
    let list = try #require(FileTools.make(home: dir).first { $0.name == "list_files" })
    let r = try await list.run(.object(["dir": .string(dir)]), ToolContext(turn: 1, callID: "c"))
    #expect(r.text.contains("Shop App / (its name ends with a space"))
}
