import Foundation
import Testing
@testable import AlmostHumanCore

private func newHome() throws -> String {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("almost-human-lessons-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u.path
}
private let ctx = ToolContext(turn: 1, callID: "c")
private func args(_ json: String) -> JSONValue { try! JSONValue(parsing: json) }
private func read(_ p: String) -> String { (try? String(contentsOfFile: p, encoding: .utf8)) ?? "" }

@Test func aSavedLessonIsADetailedNoteInTheLessonsFolder() async throws {
    let home = try newHome(), lessons = Lessons(home: home), t = lessons.tool()
    #expect(t.name == "save_lesson" && t.classify(args(#"{"topic":"x","note":"y"}"#)) == .act)
    let r = try await t.run(args(###"{"topic":"Python classes","note":"## What it is\nA class is a recipe.\n\n```python\nclass Dog: pass\n```"}"###), ctx)
    #expect(r.status == .ok)
    let text = read(lessons.folder + "/Python classes.md")
    #expect(text.hasPrefix("# Python classes\n"))
    #expect(text.contains("A class is a recipe.") && text.contains("class Dog: pass"))
}

@Test func aFollowUpOnTheSameTopicJoinsTheSameNote() async throws {
    let home = try newHome(), lessons = Lessons(home: home), t = lessons.tool()
    _ = try await t.run(args(#"{"topic":"Python classes","note":"part one"}"#), ctx)
    _ = try await t.run(args(#"{"topic":"python classes","note":"part two"}"#), ctx)
    let all = lessons.list()
    #expect(all.count == 1)
    let text = read(all[0].path)
    #expect(text.contains("part one") && text.contains("part two"))
    #expect(text.components(separatedBy: "# Python classes\n").count == 2)
}

@Test func theListIsNewestFirst() async throws {
    let home = try newHome(), lessons = Lessons(home: home), t = lessons.tool()
    _ = try await t.run(args(#"{"topic":"Old","note":"a"}"#), ctx)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: lessons.folder + "/Old.md")
    _ = try await t.run(args(#"{"topic":"New","note":"b"}"#), ctx)
    #expect(lessons.list().map(\.title) == ["New", "Old"])
}

@Test(arguments: ["../../escape", "/etc/hosts", ".hidden", ""])
func aTopicCannotLeaveTheFolderOrBeEmpty(_ topic: String) async throws {
    let home = try newHome(), lessons = Lessons(home: home)
    _ = try await lessons.tool().run(args(#"{"topic":"\#(topic)","note":"hello"}"#), ctx)
    for item in lessons.list() { #expect(item.path.hasPrefix(lessons.folder + "/")) }
    #expect(!FileManager.default.fileExists(atPath: home + "/escape.md"))
}

@Test func secretsAreNotSaved() async throws {
    let home = try newHome(), lessons = Lessons(home: home)
    let r = try await lessons.tool().run(args(#"{"topic":"Login","note":"password: hunter2 card 4111 1111 1111 1111"}"#), ctx)
    #expect(r.status != .ok)
    #expect(lessons.list().isEmpty)
}

// Changed by the owner 2026-12-15 ("no question backs"): she no longer offers to save; she saves when asked.
@Test func sheSavesWhenAskedAndNeverOffersAfterAnExplanation() {
    let rule = Lessons.rule("Sam")
    #expect(!rule.contains("Should I save this as a note?") && rule.contains("Don't offer to save"))
    #expect(rule.contains("save_lesson") && rule.contains("asks to save"))
    let prompt = Persona.systemPrompt(PersonaSettings(), ownerName: "Sam", platform: "", voice: true)
    #expect(!prompt.contains("Should I save this as a note?"))
}
